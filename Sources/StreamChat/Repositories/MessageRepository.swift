//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import CoreData
import Foundation

enum MessageRepositoryError: Error {
    case messageDoesNotExist
    case messageNotPendingSend
    case messageDoesNotHaveValidChannel
    case failedToSendMessage(Error)
}

class MessageRepository: @unchecked Sendable {
    let database: DatabaseContainer
    let apiClient: APIClient
    var interceptor: SendMessageInterceptor?

    init(
        database: DatabaseContainer,
        apiClient: APIClient
    ) {
        self.database = database
        self.apiClient = apiClient
    }

    func setInterceptor(_ interceptor: SendMessageInterceptor?) {
        self.interceptor = interceptor
    }

    func sendMessage(
        with messageId: MessageId,
        completion: @escaping @Sendable (Result<ChatMessage, MessageRepositoryError>) -> Void
    ) {
        // Check the message with the given id is still in the DB.
        database.backgroundReadOnlyContext.perform { [weak self] in
            guard let dto = self?.database.backgroundReadOnlyContext.message(id: messageId) else {
                log.error("Trying to send a message with id \(messageId) but the message was deleted.")
                completion(.failure(.messageDoesNotExist))
                return
            }

            // Check the message still have `pendingSend` state.
            guard dto.localMessageState == .pendingSend else {
                log.info("Skipping sending message with id \(dto.id) because it doesn't have `pendingSend` local state.")
                completion(.failure(.messageNotPendingSend))
                return
            }

            guard let channelDTO = dto.channel, let cid = try? ChannelId(cid: channelDTO.cid) else {
                log.info("Skipping sending message with id \(dto.id) because it doesn't have a valid channel.")
                completion(.failure(.messageDoesNotHaveValidChannel))
                return
            }

            let requestBody = dto.asMessageRequest()
            let skipPush: Bool = dto.skipPush
            let skipEnrichUrl: Bool = dto.skipEnrichUrl

            // Change the message state to `.sending` and the proceed with the actual sending
            self?.database.write(converting: { session in
                let messageDTO = session.message(id: messageId)
                messageDTO?.localMessageState = .sending
                guard let message = try messageDTO?.asModel() else {
                    throw MessageRepositoryError.messageDoesNotExist
                }
                return message
            }, completion: { [weak self] result in
                switch result {
                case let .success(message):
                    if let interceptor = self?.interceptor {
                        let options = SendMessageOptions(
                            skipPush: skipPush,
                            skipEnrichUrl: skipEnrichUrl
                        )
                        interceptor.sendMessage(message, options: options) { result in
                            self?.handleInterceptedMessage(result, messageId: messageId, completion: completion)
                        }
                        return
                    }

                    let endpoint: Endpoint<SendMessageResponsePayload> = .sendMessage(
                        type: cid.type.rawValue,
                        id: cid.id,
                        sendMessageRequest: SendMessageRequest(
                            message: requestBody,
                            skipEnrichUrl: skipEnrichUrl,
                            skipPush: skipPush
                        )
                    )
                    self?.apiClient.request(endpoint: endpoint) { [weak self] result in
                        self?.handleSentMessage(result, messageId: messageId, completion: completion)
                    }
                case let .failure(error):
                    log.error("Error changing localMessageState message with id \(messageId) to `sending`: \(error)")
                    self?.markMessageAsFailedToSend(id: messageId) {
                        completion(.failure(.failedToSendMessage(error)))
                    }
                }
            })
        }
    }

    /// Marks the message's local status to failed and adds it to the offline retry which sends the message when connection comes back.
    func scheduleOfflineRetry(for messageId: MessageId, completion: @escaping @Sendable (Result<ChatMessage, MessageRepositoryError>) -> Void) {
        nonisolated(unsafe) var dataEndpoint: DataEndpoint!
        nonisolated(unsafe) var messageModel: ChatMessage!
        database.write { session in
            guard let dto = session.message(id: messageId) else {
                throw MessageRepositoryError.messageDoesNotExist
            }
            guard let channelDTO = dto.channel, let cid = try? ChannelId(cid: channelDTO.cid) else {
                throw MessageRepositoryError.messageDoesNotHaveValidChannel
            }

            // Send the message to offline handling
            let requestBody = dto.asMessageRequest()
            let endpoint: Endpoint<SendMessageResponsePayload> = .sendMessage(
                type: cid.type.rawValue,
                id: cid.id,
                sendMessageRequest: SendMessageRequest(
                    message: requestBody,
                    skipEnrichUrl: dto.skipEnrichUrl,
                    skipPush: dto.skipPush
                )
            )
            dataEndpoint = endpoint.withDataResponse

            // Mark it as failed
            dto.localMessageState = .sendingFailed
            messageModel = try dto.asModel()
        } completion: { [weak self] writeError in
            if let writeError {
                switch writeError {
                case let repositoryError as MessageRepositoryError:
                    completion(.failure(repositoryError))
                default:
                    completion(.failure(.failedToSendMessage(writeError)))
                }
                return
            }
            // Offline repository will send it when connection comes back on, until then we show the message as failed
            self?.apiClient.queueOfflineRequest?(dataEndpoint.withDataResponse)
            completion(.success(messageModel))
        }
    }

    func saveSuccessfullySentMessage(
        message: MessageResponse,
        completion: @escaping @Sendable (Result<ChatMessage, Error>) -> Void
    ) {
        nonisolated(unsafe) var messageModel: ChatMessage!
        database.write({ session in
            let messageDTO = try session.saveMessage(
                payload: message,
                syncOwnReactions: false,
                skipDraftUpdate: false,
                cache: nil
            )
            if messageDTO.localMessageState == .sending || messageDTO.localMessageState == .sendingFailed {
                messageDTO.markMessageAsSent()
            }
            Self.clearSoftUnread(for: messageDTO.cid ?? message.cid, userId: messageDTO.user.id, in: session)
            messageModel = try messageDTO.asModel()
        }, completion: {
            if let error = $0 {
                log.error("Error saving sent message with id \(message.id): \(error)", subsystems: .offlineSupport)
                completion(.failure(error))
            } else {
                completion(.success(messageModel))
            }
        })
    }

    /// Handles the result when sending the message to the server.
    private func handleSentMessage(
        _ result: Result<SendMessageResponsePayload, Error>,
        messageId: MessageId,
        completion: @escaping @Sendable (Result<ChatMessage, MessageRepositoryError>) -> Void
    ) {
        switch result {
        case let .success(payload):
            saveSuccessfullySentMessage(message: payload.message) { result in
                switch result {
                case let .success(message):
                    completion(.success(message))
                case let .failure(error):
                    completion(.failure(.failedToSendMessage(error)))
                }
            }
        case let .failure(error):
            handleSendingMessageError(
                error,
                messageId: messageId,
                completion: completion
            )
        }
    }

    /// Handles the result when the message is intercepted.
    private func handleInterceptedMessage(
        _ result: Result<SendMessageResponse, Error>,
        messageId: MessageId,
        completion: @escaping @Sendable (Result<ChatMessage, MessageRepositoryError>) -> Void
    ) {
        switch result {
        case let .success(response):
            let message = response.message
            database.write { session in
                guard let messageDTO = session.message(id: message.id) else { return }
                // The customer changes the local state to nil in the interceptor,
                // it means we should mark it as sent and not wait for message new event.
                if message.localState == nil {
                    messageDTO.markMessageAsSent()
                }
            }
            completion(.success(message))
        case let .failure(error):
            handleSendingMessageError(
                error,
                messageId: messageId,
                completion: completion
            )
        }
    }

    private func handleSendingMessageError(
        _ error: Error,
        messageId: MessageId,
        completion: @escaping @Sendable (Result<ChatMessage, MessageRepositoryError>) -> Void
    ) {
        log.error("Sending the message with id \(messageId) failed with error: \(error)")

        if let clientError = error as? ClientError, let errorPayload = clientError.apiError {
            // If the message already exists on the server we do not want to mark it as failed,
            // since this will cause an unrecoverable state, where the user will keep resending
            // the message and it will always fail. Right now, the only way to check this error is
            // by checking a combination of the error code and description, since there is no special
            // error code for duplicated messages.
            let isDuplicatedMessageError = errorPayload.code == 4 && errorPayload.message.contains("already exists")
            if isDuplicatedMessageError {
                database.write({
                    let messageDTO = $0.message(id: messageId)
                    messageDTO?.markMessageAsSent()
                }, completion: { _ in
                    completion(.failure(.failedToSendMessage(error)))
                })
                return
            }
        }

        markMessageAsFailedToSend(id: messageId) {
            completion(.failure(.failedToSendMessage(error)))
        }
    }

    private func markMessageAsFailedToSend(id: MessageId, completion: @escaping @Sendable () -> Void) {
        database.write({
            let dto = $0.message(id: id)
            if dto?.localMessageState == .sending {
                dto?.markMessageAsFailed()
            }
        }, completion: {
            if let error = $0 {
                log.error(
                    "Error changing localMessageState message with id \(id) to `sendingFailed`: \(error)",
                    subsystems: .offlineSupport
                )
            }
            completion()
        })
    }

    func saveSuccessfullyEditedMessage(for id: MessageId, completion: @escaping @Sendable () -> Void) {
        updateMessage(withID: id, localState: nil, completion: { _ in completion() })
    }

    func saveSuccessfullyDeletedMessage(message: MessageResponse, completion: (@Sendable (Error?) -> Void)? = nil) {
        database.write({ session in
            guard let messageDTO = session.message(id: message.id) else { return }
            let deletedMessage = try session.saveMessage(
                payload: message,
                syncOwnReactions: false,
                skipDraftUpdate: false,
                cache: nil
            )
            deletedMessage.localMessageState = nil

            if messageDTO.isHardDeleted {
                session.delete(message: deletedMessage)
                messageDTO.replies.forEach {
                    session.delete(message: $0)
                }
            }
        }, completion: {
            completion?($0)
        })
    }

    /// Fetches the message from the backend and saves it into the database
    /// - Parameters:
    ///   - cid: The channel identifier the message relates to.
    ///   - messageId: The message identifier.
    ///   - store: A boolean indicating if the message should be stored to database or should only be retrieved
    ///   - completion: The completion. Will be called with an error if something goes wrong, otherwise - will be called with `nil`.
    func getMessage(cid: ChannelId, messageId: MessageId, store: Bool, completion: (@Sendable (Result<ChatMessage, Error>) -> Void)? = nil) {
        let endpoint: Endpoint<GetMessageResponse> = .getMessage(id: messageId)
        apiClient.request(endpoint: endpoint) {
            switch $0 {
            case let .success(response):
                nonisolated(unsafe) var message: ChatMessage?
                self.database.write({ session in
                    message = try session.saveMessage(
                        payload: response.message.asMessageResponse(),
                        syncOwnReactions: true,
                        skipDraftUpdate: false,
                        cache: nil
                    )
                    .asModel()
                    if !store {
                        // Force load attachments before discarding changes
                        _ = message?.attachmentCounts
                        self.database.writableContext.rollback()
                    }
                }, completion: { error in
                    if let error = error {
                        completion?(.failure(error))
                    } else if let message = message {
                        completion?(.success(message))
                    } else {
                        let error = ClientError.MessagePayloadSavingFailure("Missing message or error")
                        completion?(.failure(error))
                    }
                })
            case let .failure(error):
                completion?(.failure(error))
            }
        }
    }

    /// Fetches a message and saves it to the database.
    /// - Parameters:
    ///   - messageId: The message identifier.
    ///   - discardingLocalChanges: Replaces local changes the server has not accepted, such as a refused edit or delete, with the server copy.
    ///   - completion: Called with an error if fetching or saving the message failed.
    func getMessage(messageId: MessageId, discardingLocalChanges: Bool, completion: @escaping @Sendable (Error?) -> Void) {
        let endpoint: Endpoint<GetMessageResponse> = .getMessage(id: messageId)
        apiClient.request(endpoint: endpoint) { [database] result in
            switch result {
            case let .success(response):
                database.write({ session in
                    if discardingLocalChanges {
                        // Saving skips messages with local text changes, so those are cleared first.
                        let messageDTO = session.message(id: messageId)
                        messageDTO?.localMessageState = nil
                        messageDTO?.textUpdatedAt = nil
                    }
                    try session.saveMessage(
                        payload: response.message.asMessageResponse(),
                        syncOwnReactions: true,
                        skipDraftUpdate: false,
                        cache: nil
                    )
                }, completion: completion)
            case let .failure(error):
                completion(error)
            }
        }
    }

    /// Fetches a message id before the specified message when sorting by the creation date in the local database.
    func getMessage(
        before request: MarkUnreadRequest,
        in cid: ChannelId,
        completion: @escaping @Sendable (Result<MessageId?, Error>) -> Void
    ) {
        let context = database.backgroundReadOnlyContext
        context.perform {
            let clientConfig = context.chatClientConfig
            let shouldShowShadowedMessages = clientConfig?.shouldShowShadowedMessages ?? false
            do {
                if let messageId = request.messageId {
                    let resultId = try MessageDTO.loadMessage(
                        before: messageId,
                        cid: cid.rawValue,
                        shouldShowShadowedMessages: shouldShowShadowedMessages,
                        context: context
                    )?.id
                    completion(.success(resultId))
                } else if let messageTimestamp = request.messageTimestamp {
                    let resultId = try MessageDTO.loadMessage(
                        beforeOrEqual: messageTimestamp,
                        cid: cid.rawValue,
                        shouldShowShadowedMessages: shouldShowShadowedMessages,
                        context: context
                    )?.id
                    completion(.success(resultId))
                } else {
                    completion(.success(nil))
                }
            } catch {
                completion(.failure(error))
            }
        }
    }

    func getCurrentUserActiveLiveLocationMessages(
        for channelId: ChannelId,
        completion: @escaping @Sendable (Result<[ChatMessage], Error>) -> Void
    ) {
        let context = database.backgroundReadOnlyContext
        context.perform {
            do {
                guard let currentUserId = context.currentUser?.user.id else {
                    return completion(.failure(ClientError.CurrentUserDoesNotExist()))
                }
                let messages = try MessageDTO.loadCurrentUserActiveLiveLocationMessages(
                    currentUserId: currentUserId,
                    channelId: channelId,
                    context: context
                )
                .map {
                    try $0.asModel()
                }
                completion(.success(messages))
            } catch {
                completion(.failure(error))
            }
        }
    }

    func updateMessage(withID id: MessageId, localState: LocalMessageState?, completion: @escaping @Sendable (Result<ChatMessage, Error>) -> Void) {
        database.write(converting: {
            guard let dto = $0.message(id: id) else { throw ClientError.MessageDoesNotExist(messageId: id) }
            dto.localMessageState = localState
            return try dto.asModel()
        }, completion: completion)
    }

    func saveSentReaction(
        message: MessageResponse,
        reaction: MessageReactionPayload,
        version: String?,
        completion: (@Sendable () -> Void)? = nil
    ) {
        database.write { session in
            try session.saveMessage(
                payload: message,
                syncOwnReactions: false,
                skipDraftUpdate: true,
                cache: nil
            )
            Self.clearSoftUnread(for: message.cid, userId: reaction.userId, in: session)
            let dto = session.reaction(messageId: reaction.messageId, userId: reaction.userId, type: reaction.type)
            guard dto?.localState != .pendingDelete else { return }
            guard dto?.version == nil || dto?.version == version else { return }
            try session.saveReaction(payload: reaction, query: nil, cache: nil)
        } completion: { error in
            if let error = error {
                log.error("Error saving sent reaction for message with id \(message.id): \(error)")
            }
            completion?()
        }
    }

    func saveDeletedReaction(
        message: MessageResponse,
        reaction: MessageReactionPayload,
        completion: (@Sendable () -> Void)? = nil
    ) {
        database.write { session in
            try session.saveMessage(
                payload: message,
                syncOwnReactions: false,
                skipDraftUpdate: true,
                cache: nil
            )
            guard let dto = session.reaction(
                messageId: reaction.messageId,
                userId: reaction.userId,
                type: reaction.type
            ) else { return }
            guard dto.localState == .pendingDelete else { return }
            session.delete(reaction: dto)
        } completion: { error in
            if let error = error {
                log.error("Error saving deleted reaction for message with id \(message.id): \(error)")
            }
            completion?()
        }
    }

    func undoReactionAddition(
        on messageId: MessageId,
        type: MessageReactionType,
        completion: (@Sendable () -> Void)? = nil
    ) {
        database.write {
            let reaction = try $0.removeReaction(from: messageId, type: type, on: nil)
            reaction?.localState = .sendingFailed
        } completion: { error in
            if let error = error {
                log.error("Error removing reaction for message with id \(messageId): \(error)")
            }
            completion?()
        }
    }

    func undoReactionDeletion(
        on messageId: MessageId,
        type: MessageReactionType,
        score: Int,
        completion: (@Sendable () -> Void)? = nil
    ) {
        database.write {
            _ = try $0.addReaction(to: messageId, type: type, score: score, enforceUnique: false, extraData: [:], localState: .deletingFailed)
        } completion: { error in
            if let error = error {
                log.error("Error adding reaction for message with id \(messageId): \(error)")
            }
            completion?()
        }
    }

    private static func clearSoftUnread(for rawCid: String?, userId: UserId, in session: DatabaseSession) {
        guard
            let currentUserId = session.currentUser?.user.id,
            userId == currentUserId,
            let rawCid,
            let cid = try? ChannelId(cid: rawCid),
            let read = session.loadChannelRead(cid: cid, userId: currentUserId)
        else { return }
        let wasUnread = ChannelListQueryDTO.hasUnread(of: read.channel, currentUserId: currentUserId)
        read.softUnread = false
        session.updateFilteredGroupUnreadChannelCountsForUnreadTransition(of: read.channel, wasUnread: wasUnread)
    }
}

extension MessageRepository {
    /// Fetches messages from the database with a date range.
    func messages(from fromDate: Date, to toDate: Date, in cid: ChannelId) async throws -> [ChatMessage] {
        try await database.read { session in
            try session.loadMessages(
                from: fromDate,
                to: toDate,
                in: cid,
                sortAscending: true
            )
            .map { try $0.asModel() }
        }
    }

    /// Fetches replies from the database with a date range.
    func replies(from fromDate: Date, to toDate: Date, in message: MessageId) async throws -> [ChatMessage] {
        try await database.read { session in
            try session.loadReplies(
                from: fromDate,
                to: toDate,
                in: message,
                sortAscending: true
            )
            .map { try $0.asModel() }
        }
    }
}
