//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import CoreData
import Foundation

/// The type provides the API for getting/editing/deleting a message
class MessageUpdater: Worker, @unchecked Sendable {
    private let repository: MessageRepository
    private let isLocalStorageEnabled: Bool

    init(
        isLocalStorageEnabled: Bool,
        messageRepository: MessageRepository,
        database: DatabaseContainer,
        apiClient: APIClient
    ) {
        self.isLocalStorageEnabled = isLocalStorageEnabled
        repository = messageRepository
        super.init(database: database, apiClient: apiClient)
    }

    /// Fetches the message from the backend and saves it into the database
    /// - Parameters:
    ///   - cid: The channel identifier the message relates to.
    ///   - messageId: The message identifier.
    ///   - completion: The completion. Will be called with an error if something goes wrong, otherwise - will be called with `nil`.
    func getMessage(cid: ChannelId, messageId: MessageId, completion: (@Sendable (Result<ChatMessage, Error>) -> Void)? = nil) {
        repository.getMessage(cid: cid, messageId: messageId, store: true, completion: completion)
    }

    /// Deletes the message.
    ///
    /// If the message with a provided `messageId` has `pendingSend` or `sendingFailed` state
    /// it will be removed locally as it hasn't been sent yet.
    ///
    /// If the message with the provided `messageId` has some other local state it should be removed on the backend.
    /// Before the `delete` network call happens the local state is set to `deleting` and based on
    /// the response it becomes either `nil` if request succeeds or `deletingFailed` if request fails.
    ///
    /// - Parameters:
    ///   - messageId: The message identifier.
    ///   - hard: A Boolean value to determine if the message will be delete permanently on the backend.
    ///   - deleteForMe: A Boolean value to determine if the message should be deleted only for the current user.
    ///   - completion: The completion. Will be called with an error if smth goes wrong, otherwise - will be called with `nil`.
    func deleteMessage(messageId: MessageId, hard: Bool, deleteForMe: Bool? = nil, completion: (@Sendable (Error?) -> Void)? = nil) {
        nonisolated(unsafe) var shouldDeleteOnBackend = true

        database.write({ session in
            guard let messageDTO = session.message(id: messageId) else {
                // Even though the message does not exist locally
                // we don't throw any error because we still want
                // to try to delete the message on the backend.
                return
            }

            if deleteForMe != true, messageDTO.isDeleteWindowExpired {
                throw ClientError.MessageDeleteWindowExpired(messageId: messageId)
            }

            // Hard Deleting is necessary for messages which are only available locally in the DB
            // or if we want to explicitly hard delete the message with hard == true.
            let shouldBeHardDeleted = hard || messageDTO.isLocalOnly
            messageDTO.isHardDeleted = shouldBeHardDeleted

            if messageDTO.isLocalOnly {
                messageDTO.type = MessageType.deleted.rawValue
                messageDTO.deletedAt = DBDate()

                // If a message is local only, it means it is not in the server, so we should
                // not make any call to the server.
                shouldDeleteOnBackend = false
            } else {
                messageDTO.localMessageState = .deleting
            }
        }, completion: { [weak database, weak apiClient, weak repository] error in
            guard shouldDeleteOnBackend, error == nil else {
                completion?(error)
                return
            }

            apiClient?.request(
                endpoint: .deleteMessage(
                    id: messageId,
                    hard: hard,
                    deleteForMe: deleteForMe
                )
            ) { [weak repository, weak database] result in
                switch result {
                case let .success(response):
                    repository?.saveSuccessfullyDeletedMessage(message: response.message, completion: completion)
                case let .failure(error):
                    let isWindowExpired = error.isMessageWindowExpiredError
                    database?.write({ session in
                        let messageDTO = session.message(id: messageId)
                        messageDTO?.localMessageState = isWindowExpired ? nil : .deletingFailed
                        messageDTO?.isHardDeleted = false
                    }, completion: { _ in
                        completion?(isWindowExpired ? ClientError.MessageDeleteWindowExpired(messageId: messageId) : error)
                    })
                }
            }
        })
    }

    /// Edits a new message in the local DB and sets its local state to `.pendingSync`
    /// The message should exist locally and have current user as a sender
    ///  - Parameters:
    ///   - messageId: The message identifier.
    ///   - text: The updated message text.
    ///   - skipEnrichUrl: If true, the url preview won't be attached to the message
    ///   - skipPush: If true, skips sending push notification when message is edited.
    ///   - attachments: An array of the attachments for the message.
    ///   - mentionedUserIds: The list of user ids mentioned in the message. When `nil`, existing mentions are preserved.
    ///   - mentionedHere: If true, the message mentions users currently online in the channel. When `nil`, the existing value is preserved.
    ///   - mentionedChannel: If true, the message mentions all users in the channel. When `nil`, the existing value is preserved.
    ///   - mentionedGroupIds: The list of user group ids mentioned in the message. When `nil`, existing group mentions are preserved.
    ///   - mentionedRoles: The list of roles mentioned in the message. When `nil`, existing role mentions are preserved.
    ///   - extraData: Extra Data for the message.
    ///   - completion: The completion handler with the local updated message.
    func editMessage(
        messageId: MessageId,
        text: String,
        skipEnrichUrl: Bool,
        skipPush: Bool,
        attachments: [AnyAttachmentPayload] = [],
        mentionedUserIds: [UserId]? = nil,
        mentionedHere: Bool? = nil,
        mentionedChannel: Bool? = nil,
        mentionedGroupIds: [String]? = nil,
        mentionedRoles: [String]? = nil,
        restrictedVisibility: [UserId],
        extraData: [String: RawJSON]? = nil,
        completion: (@Sendable (Result<ChatMessage, Error>) -> Void)? = nil
    ) {
        nonisolated(unsafe) var message: ChatMessage?
        database.write({ session in
            let messageDTO = try session.messageEditableByCurrentUser(messageId)

            func updateMessage(localState: LocalMessageState) throws {
                let newUpdatedAt = DBDate()

                if messageDTO.text != text {
                    messageDTO.textUpdatedAt = newUpdatedAt
                }
                messageDTO.updatedAt = newUpdatedAt

                messageDTO.text = text
                let encodedExtraData = extraData.map { try? JSONEncoder.default.encode($0) } ?? messageDTO.extraData
                messageDTO.extraData = encodedExtraData

                messageDTO.localMessageState = localState

                messageDTO.skipEnrichUrl = skipEnrichUrl
                messageDTO.skipPush = skipPush
                messageDTO.restrictedVisibility = Set(restrictedVisibility)

                if let mentionedUserIds {
                    messageDTO.mentionedUserIds = mentionedUserIds
                    messageDTO.mentionedUsers = Set(mentionedUserIds.compactMap { session.user(id: $0) })
                }
                if let mentionedHere {
                    messageDTO.mentionedHere = mentionedHere
                }
                if let mentionedChannel {
                    messageDTO.mentionedChannel = mentionedChannel
                }
                if let mentionedGroupIds {
                    messageDTO.mentionedGroupIds = mentionedGroupIds
                }
                if let mentionedRoles {
                    messageDTO.mentionedRoles = mentionedRoles
                }

                messageDTO.quotedBy.forEach { message in
                    message.updatedAt = messageDTO.updatedAt
                }

                guard let cid = try? messageDTO.channel.map({ try ChannelId(cid: $0.cid) }) else { return }
                let messageId = messageDTO.id

                messageDTO.attachments.forEach {
                    session.delete(attachment: $0)
                }

                messageDTO.attachments = Set(
                    try attachments.enumerated().map { index, attachment in
                        let id = AttachmentId(cid: cid, messageId: messageId, index: index)
                        return try session.createNewAttachment(attachment: attachment, id: id)
                    }
                )
            }

            if messageDTO.isBounced {
                try updateMessage(localState: .pendingSend)
                message = try messageDTO.asModel()
                return
            }

            switch messageDTO.localMessageState {
            case nil, .pendingSync, .syncingFailed, .deletingFailed:
                if messageDTO.isEditWindowExpired {
                    throw ClientError.MessageEditWindowExpired(messageId: messageId)
                }
                try updateMessage(localState: .pendingSync)
            case .pendingSend, .sendingFailed:
                try updateMessage(localState: .pendingSend)
            case .sending, .syncing, .deleting:
                throw ClientError.MessageEditing(
                    messageId: messageId,
                    reason: "message is in `\(messageDTO.localMessageState!)` state"
                )
            }
            message = try messageDTO.asModel()
        }, completion: { error in
            if let error {
                completion?(.failure(error))
            } else if let message {
                completion?(.success(message))
            } else {
                completion?(.failure(ClientError.MessageDoesNotExist(messageId: messageId)))
            }
        })
    }

    func updatePartialMessage(
        messageId: MessageId,
        text: String? = nil,
        attachments: [AnyAttachmentPayload]? = nil,
        extraData: [String: RawJSON]? = nil,
        unset: [String]? = nil,
        completion: (@Sendable (Result<ChatMessage, Error>) -> Void)? = nil
    ) {
        var set: [String: RawJSON] = extraData ?? [:]
        if let text {
            set["text"] = .string(text)
        }
        if let attachments {
            set["attachments"] = .array(attachments.compactMap { attachment in
                // Note: partial update expects flattened data without custom being nested
                guard var flattenedPayload = attachment.payload.rawJSON?.dictionaryValue else { return nil }
                flattenedPayload[StringCodingKey.type.stringValue] = .string(attachment.type.rawValue)
                return .dictionary(flattenedPayload)
            })
        }

        apiClient.request(
            endpoint: .updateMessagePartial(
                id: messageId,
                updateMessagePartialRequest: UpdateMessagePartialRequest(
                    set: set,
                    unset: unset
                )
            )
        ) { [weak self] result in
            switch result {
            case .success(let response):
                guard let messagePayload = response.message else {
                    completion?(.failure(ClientError.Unknown()))
                    return
                }
                self?.database.write { session in
                    let messageDTO = try session.saveMessage(
                        payload: messagePayload,
                        syncOwnReactions: false,
                        skipDraftUpdate: true,
                        cache: nil
                    )
                    let message = try messageDTO.asModel()
                    completion?(.success(message))
                } completion: { error in
                    guard let error else { return }
                    completion?(.failure(error))
                }
            case .failure(let error):
                completion?(.failure(error))
            }
        }
    }

    /// Creates a new reply message in the local DB and sets its local state to `.pendingSend`.
    ///
    /// - Parameters:
    ///   - cid: The cid of the channel the message is create in.
    ///   - messageId: The id for the sent message.
    ///   - text: Text of the message.
    ///   - pinning: Pins the new message. Nil if should not be pinned.
    ///   - parentMessageId: The `MessageId` of the message this message replies to.
    ///   - attachments: An array of the attachments for the message.
    ///   - showReplyInChannel: Set this flag to `true` if you want the message to be also visible in the channel, not only
    ///   in the response thread.
    ///   - quotedMessageId: An id of the message new message quotes. (inline reply)
    ///   - skipPush: If true, skips sending push notification to channel members.
    ///   - skipEnrichUrl: If true, the url preview won't be attached to the message.
    ///   - extraData: Additional extra data of the message object.
    ///   - completion: Called when saving the message to the local DB finishes.
    ///
    func createNewReply(
        in cid: ChannelId,
        messageId: MessageId?,
        text: String,
        pinning: MessagePinning?,
        command: String?,
        arguments: String?,
        parentMessageId: MessageId,
        attachments: [AnyAttachmentPayload],
        mentionedUserIds: [UserId],
        mentionedHere: Bool = false,
        mentionedChannel: Bool = false,
        mentionedGroupIds: [String] = [],
        mentionedRoles: [String] = [],
        showReplyInChannel: Bool,
        isSilent: Bool,
        quotedMessageId: MessageId?,
        skipPush: Bool,
        skipEnrichUrl: Bool,
        extraData: [String: RawJSON],
        completion: (@Sendable (Result<ChatMessage, Error>) -> Void)? = nil
    ) {
        nonisolated(unsafe) var newMessage: ChatMessage?
        database.write({ (session) in
            let newMessageDTO = try session.createNewMessage(
                in: cid,
                messageId: messageId,
                text: text,
                pinning: pinning,
                command: command,
                arguments: arguments,
                parentMessageId: parentMessageId,
                attachments: attachments,
                mentionedUserIds: mentionedUserIds,
                showReplyInChannel: showReplyInChannel,
                isSilent: isSilent,
                isSystem: false,
                quotedMessageId: quotedMessageId,
                createdAt: nil,
                skipPush: skipPush,
                skipEnrichUrl: skipEnrichUrl,
                poll: nil,
                location: nil,
                restrictedVisibility: [],
                extraData: extraData
            )

            newMessageDTO.mentionedHere = mentionedHere
            newMessageDTO.mentionedChannel = mentionedChannel
            newMessageDTO.mentionedGroupIds = mentionedGroupIds
            newMessageDTO.mentionedRoles = mentionedRoles
            newMessageDTO.showInsideThread = true
            newMessageDTO.localMessageState = .pendingSend
            newMessage = try newMessageDTO.asModel()

        }) { error in
            if let message = newMessage, error == nil {
                completion?(.success(message))
            } else {
                completion?(.failure(error ?? ClientError.Unknown()))
            }
        }
    }

    /// Updates live location sharing for the given message.
    func updateLiveLocation(
        messageId: MessageId,
        locationInfo: LocationInfo,
        completion: @escaping @Sendable (Result<SharedLocation, Error>) -> Void
    ) {
        database.write { [weak self] session in
            // Update the location locally first so that the observers
            // can report if active live location are not available anymore.
            let messageDTO = try session.messageEditableByCurrentUser(messageId)
            messageDTO.location?.latitude = locationInfo.latitude
            messageDTO.location?.longitude = locationInfo.longitude

            guard messageDTO.isActiveLiveLocation else {
                completion(.failure(ClientError.MessageDoesNotHaveLiveLocationAttachment()))
                return
            }

            guard session.currentUser?.currentDevice?.id != nil else {
                completion(.failure(ClientError.CurrentUserDoesNotExist()))
                return
            }

            let request = UpdateLiveLocationRequest(
                latitude: locationInfo.latitude,
                longitude: locationInfo.longitude,
                messageId: messageId
            )

            let endpoint = Endpoint<SharedLocation>.updateLiveLocation(updateLiveLocationRequest: request)
            self?.apiClient.request(endpoint: endpoint) { [weak self] result in
                switch result {
                case let .success(payload):
                    self?.database.write { session in
                        let sharedLocation = try session.saveLocation(payload: payload, cache: nil)
                        return try sharedLocation.asModel()
                    } completion: { result in
                        completion(result)
                    }
                case let .failure(error):
                    completion(.failure(error))
                }
            }
        }
    }

    /// Stops live location sharing for the given message.
    func stopLiveLocationSharing(
        messageId: MessageId,
        completion: @escaping @Sendable (Result<SharedLocation, Error>) -> Void
    ) {
        // Optimistic update
        nonisolated(unsafe) var previousEndAt: DBDate?
        database.write { session in
            let messageDTO = try session.messageEditableByCurrentUser(messageId)
            previousEndAt = messageDTO.location?.endAt
            messageDTO.location?.endAt = Date().bridgeDate
        }

        database.backgroundReadOnlyContext.perform { [weak self] in
            guard self?.database.backgroundReadOnlyContext.currentUser?.currentDevice?.id != nil else {
                completion(.failure(ClientError.CurrentUserDoesNotExist()))
                return
            }
            let request = UpdateLiveLocationRequest(endAt: Date(), messageId: messageId)
            let endpoint = Endpoint<SharedLocation>.updateLiveLocation(updateLiveLocationRequest: request)
            self?.apiClient.request(endpoint: endpoint) { [weak self] result in
                switch result {
                case let .success(payload):
                    self?.database.write { session in
                        let sharedLocation = try session.saveLocation(payload: payload, cache: nil)
                        return try sharedLocation.asModel()
                    } completion: { result in
                        completion(result)
                    }
                case let .failure(error):
                    self?.database.write { session in
                        // If the request fails, we revert the optimistic update.
                        guard let messageDTO = session.message(id: messageId) else { return }
                        messageDTO.location?.endAt = previousEndAt
                    } completion: { _ in
                        completion(.failure(error))
                    }
                }
            }
        }
    }

    /// Loads replies for the given message.
    ///
    ///  - Parameters:
    ///   - cid: The `channelId` that messages should be linked to.
    ///   - messageId: The message identifier.
    ///   - pagination: The pagination for replies.
    ///   - completion: The completion. Will be called with an error if smth goes wrong, otherwise - will be called with `nil`.
    func loadReplies(
        cid: ChannelId,
        messageId: MessageId,
        pagination: MessagesPagination,
        paginationStateHandler: MessagesPaginationStateHandling,
        completion: (@Sendable (Result<GetRepliesResponse, Error>) -> Void)? = nil
    ) {
        paginationStateHandler.begin(pagination: pagination)

        let didLoadFirstPage = pagination.parameter == nil
        let didJumpToMessage = pagination.parameter?.isJumpingToMessage == true
        let endpoint: Endpoint<GetRepliesResponse> = .getReplies(
            parentId: messageId,
            limit: pagination.pageSize,
            idGte: pagination.parameter?.messageIdAfterOrEqual,
            idGt: pagination.parameter?.messageIdAfter,
            idLte: pagination.parameter?.messageIdBeforeOrEqual,
            idLt: pagination.parameter?.messageIdBefore,
            idAround: pagination.parameter?.aroundMessageId,
            sort: nil,
            memberCustomInclude: nil
        )

        apiClient.request(endpoint: endpoint) {
            paginationStateHandler.end(pagination: pagination, with: $0.map(\.messages))

            switch $0 {
            case let .success(payload):
                self.database.write({ session in
                    // If it is first page or jumping to a message, clear the current messages.
                    if let parentMessage = session.message(id: messageId) {
                        if didJumpToMessage || didLoadFirstPage {
                            parentMessage.replies.filter { !$0.isLocalOnly }.forEach {
                                $0.showInsideThread = false
                            }
                        }

                        parentMessage.newestReplyAt = paginationStateHandler.state.newestMessageAt?.bridgeDate
                    }

                    let replies = session.saveMessages(payload.messages, syncOwnReactions: true)
                    replies.forEach {
                        $0.showInsideThread = true
                    }

                }, completion: { error in
                    if let error = error {
                        completion?(.failure(error))
                    } else {
                        completion?(.success(payload))
                    }
                })
            case let .failure(error):
                completion?(.failure(error))
            }
        }
    }

    func loadReactions(
        cid: ChannelId,
        messageId: MessageId,
        pagination: Pagination,
        completion: (@Sendable (Result<[ChatMessageReaction], Error>) -> Void)? = nil
    ) {
        let endpoint: Endpoint<MessageReactionsPayload> = .getReactions(
            id: messageId,
            limit: pagination.pageSize,
            offset: pagination.offset
        )

        apiClient.request(endpoint: endpoint) { result in
            switch result {
            case let .success(payload):
                self.database.write(converting: { session in
                    try session.saveReactions(payload: payload, query: nil).map { try $0.asModel() }
                }, completion: {
                    completion?($0)
                })
            case let .failure(error):
                completion?(.failure(error))
            }
        }
    }

    /// Flags or unflags the message with the provided `messageId` depending on `flag` value.
    /// If the message doesn't exist locally it will be fetched and saved locally first first.
    ///
    /// Unflagging is not supported by the API, therefore it only updates the local state.
    ///
    /// - Parameters:
    ///   - flag: The indicator saying whether the message should be flagged or unflagged.
    ///   - messageId: The identifier of a message that should be flagged or unflagged.
    ///   - cid: The identifier of the channel the message belongs to.
    ///   - reason: The flag reason.
    ///   - extraData: Additional data associated with the flag request.
    ///   - completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    ///
    func flagMessage(
        _ flag: Bool,
        with messageId: MessageId,
        in cid: ChannelId,
        reason: String? = nil,
        extraData: [String: RawJSON]? = nil,
        completion: (@Sendable (Error?) -> Void)? = nil
    ) {
        if !flag {
            database.write({ session in
                guard let messageDTO = session.message(id: messageId) else { return }
                session.currentUser?.flaggedMessages.remove(messageDTO)
            }, completion: { error in
                completion?(error)
            })
            return
        }

        fetchAndSaveMessageIfNeeded(messageId, cid: cid) { error in
            guard error == nil else {
                completion?(error)
                return
            }

            let endpoint: Endpoint<EmptyResponse> = .flag(flagRequest: .init(messageId: messageId, reason: reason, custom: extraData))
            self.apiClient.request(endpoint: endpoint) { result in
                switch result {
                case .success:
                    self.database.write({ session in
                        guard let messageDTO = session.message(id: messageId) else {
                            throw ClientError.MessageDoesNotExist(messageId: messageId)
                        }

                        session.currentUser?.flaggedMessages.insert(messageDTO)
                    }, completion: { error in
                        completion?(error)
                    })
                case let .failure(error):
                    completion?(error)
                }
            }
        }
    }

    /// Adds a new reaction to the message.
    /// - Parameters:
    ///   - type: The reaction type.
    ///   - score: The reaction score.
    ///   - enforceUnique: If set to `true`, new reaction will replace all reactions the user has (if any) on this message.
    ///   - skipPush: If set to `true`, skips sending push notification when reacting a message.
    ///   - pushEmojiCode: The emoji code for the reaction when a push notification is received.
    ///   - extraData: The extra data attached to the reaction.
    ///   - messageId: The message identifier the reaction will be added to.
    ///   - completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    func addReaction(
        _ type: MessageReactionType,
        score: Int,
        enforceUnique: Bool,
        skipPush: Bool,
        pushEmojiCode: String?,
        extraData: [String: RawJSON],
        messageId: MessageId,
        completion: (@Sendable (Error?) -> Void)? = nil
    ) {
        let version = UUID().uuidString

        let endpoint: Endpoint<SendReactionResponse> = .sendReaction(
            id: messageId,
            sendReactionRequest: SendReactionRequest(
                enforceUnique: enforceUnique,
                extraData: extraData,
                pushEmojiCode: pushEmojiCode,
                score: score,
                skipPush: skipPush,
                type: type
            )
        )

        database.write { session in
            do {
                let reaction = try session.addReaction(
                    to: messageId,
                    type: type,
                    score: score,
                    enforceUnique: enforceUnique,
                    extraData: extraData,
                    localState: .sending
                )
                reaction.version = version
            } catch {
                log.warning("Failed to optimistically add the reaction to the database: \(error)")
            }
        } completion: { [weak self, weak repository] error in
            self?.apiClient.request(endpoint: endpoint) { [weak self, weak repository] result in
                switch result {
                case .success(let response):
                    repository?.saveSentReaction(message: response.message, reaction: response.reaction, version: version)
                case .failure(let error):
                    if self?.canKeepReactionState(for: error) == true { return }

                    repository?.undoReactionAddition(on: messageId, type: type)
                }
            }
            completion?(error)
        }
    }

    /// Deletes the message reaction left by the current user.
    /// - Parameters:
    ///   - type: The reaction type.
    ///   - messageId: The message identifier the reaction will be deleted from.
    ///   - completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    func deleteReaction(
        _ type: MessageReactionType,
        messageId: MessageId,
        completion: (@Sendable (Error?) -> Void)? = nil
    ) {
        nonisolated(unsafe) var reactionScore: Int?
        database.write { session in
            do {
                guard let reaction = try session.removeReaction(from: messageId, type: type, on: nil) else { return }
                reaction.localState = .pendingDelete
                reactionScore = Int(reaction.score)
            } catch {
                log.warning("Failed to remove the reaction from to the database: \(error)")
            }
        } completion: { [weak self, weak repository] error in
            let endpoint: Endpoint<DeleteReactionResponse> = .deleteReaction(id: messageId, type: type.rawValue)
            self?.apiClient.request(endpoint: endpoint) { [weak self, weak repository] result in
                switch result {
                case .success(let response):
                    repository?.saveDeletedReaction(message: response.message, reaction: response.reaction)
                case .failure(let error):
                    if self?.canKeepReactionState(for: error) == true { return }
                    if error.isClientError { return }

                    repository?.undoReactionDeletion(on: messageId, type: type, score: reactionScore ?? 1)
                }
            }
            completion?(error)
        }
    }

    private func canKeepReactionState(for error: Error) -> Bool {
        isLocalStorageEnabled && ClientError.isEphemeral(error: error)
    }

    /// Pin the message with the provided message id.
    ///  - Parameters:
    ///   - messageId: The message identifier.
    ///   - pinning: The pinning expiration information. It supports setting an infinite expiration, setting a date, or the amount of time a message is pinned.
    func pinMessage(messageId: MessageId, pinning: MessagePinning, completion: (@Sendable (Result<ChatMessage, Error>) -> Void)? = nil) {
        pinLocalMessage(on: messageId, pinning: pinning) { [weak self] pinResult in
            switch pinResult {
            case .failure(let pinError):
                completion?(.failure(pinError))
            case .success(let message):
                let endpoint: Endpoint<UpdateMessagePartialResponse> = .updateMessagePartial(
                    id: messageId,
                    updateMessagePartialRequest: UpdateMessagePartialRequest(set: ["pinned": .bool(true)])
                )

                self?.apiClient.request(endpoint: endpoint) { [weak self] result in
                    switch result {
                    case .success:
                        completion?(.success(message))
                    case .failure(let apiError):
                        self?.unpinLocalMessage(on: messageId) { _, _ in
                            completion?(.failure(apiError))
                        }
                    }
                }
            }
        }
    }

    /// Unpin the message with the provided message id.
    ///  - Parameters:
    ///   - messageId: The message identifier.
    ///   - completion: The completion handler with the result.
    func unpinMessage(messageId: MessageId, completion: (@Sendable (Result<ChatMessage, Error>) -> Void)? = nil) {
        unpinLocalMessage(on: messageId) { [weak self] unpinResult, pinning in
            switch unpinResult {
            case .failure(let unpinError):
                completion?(.failure(unpinError))
            case .success(let message):
                let endpoint: Endpoint<UpdateMessagePartialResponse> = .updateMessagePartial(
                    id: messageId,
                    updateMessagePartialRequest: UpdateMessagePartialRequest(set: ["pinned": .bool(false)])
                )

                self?.apiClient.request(endpoint: endpoint) { [weak self] result in
                    switch result {
                    case .success:
                        completion?(.success(message))
                    case .failure(let apiError):
                        self?.pinLocalMessage(on: messageId, pinning: pinning) { _ in
                            completion?(.failure(apiError))
                        }
                    }
                }
            }
        }
    }

    private func pinLocalMessage(
        on messageId: MessageId,
        pinning: MessagePinning,
        completion: (@Sendable (Result<ChatMessage, Error>) -> Void)? = nil
    ) {
        nonisolated(unsafe) var message: ChatMessage!
        database.write { session in
            guard let messageDTO = session.message(id: messageId) else {
                throw ClientError.MessageDoesNotExist(messageId: messageId)
            }
            try session.pin(message: messageDTO, pinning: pinning)
            message = try messageDTO.asModel()
        } completion: { error in
            if let error = error {
                log.error("Error pinning the message with id \(messageId): \(error)")
                completion?(.failure(error))
            } else {
                completion?(.success(message))
            }
        }
    }

    private func unpinLocalMessage(
        on messageId: MessageId,
        completion: (@Sendable (Result<ChatMessage, Error>, MessagePinning) -> Void)? = nil
    ) {
        nonisolated(unsafe) var message: ChatMessage!
        nonisolated(unsafe) var pinning: MessagePinning = .noExpiration
        database.write { session in
            guard let messageDTO = session.message(id: messageId) else {
                throw ClientError.MessageDoesNotExist(messageId: messageId)
            }
            pinning = .init(expirationDate: messageDTO.pinExpires?.bridgeDate)
            session.unpin(message: messageDTO)
            message = try messageDTO.asModel()
        } completion: { error in
            if let error = error {
                log.error("Error unpinning the message with id \(messageId): \(error)")
                completion?(.failure(error), pinning)
            } else {
                completion?(.success(message), pinning)
            }
        }
    }

    static let minSignificantDownloadingProgressChange: Double = 0.01

    func downloadAttachment<Payload>(
        _ attachment: ChatMessageAttachment<Payload>,
        request: URLRequest? = nil,
        completion: @escaping @Sendable (Result<ChatMessageAttachment<Payload>, Error>) -> Void
    ) where Payload: DownloadableAttachmentPayload {
        let attachmentId = attachment.id
        let localURL = URL.streamAttachmentLocalStorageURL(
            forRelativePath: attachment.relativeStoragePath,
            baseURL: database.chatClientConfig.localAttachmentDownloadsFolderURL
        )
        let downloadRequest = request ?? URLRequest(url: attachment.remoteURL)
        apiClient.downloadFile(
            downloadRequest,
            to: localURL,
            progress: { [weak self] progress in
                self?.updateDownloadProgress(
                    for: attachmentId,
                    payloadType: Payload.self,
                    newState: .downloading(progress: progress),
                    localURL: localURL
                )
            },
            completion: { [weak self] error in
                self?.updateDownloadProgress(
                    for: attachmentId,
                    payloadType: Payload.self,
                    newState: error == nil ? .downloaded : .downloadingFailed,
                    localURL: localURL,
                    completion: { result in
                        if let downloadError = error {
                            completion(.failure(downloadError))
                        } else {
                            completion(result)
                        }
                    }
                )
            }
        )
    }

    func deleteLocalAttachmentDownload(for attachmentId: AttachmentId, completion: @escaping @Sendable (Error?) -> Void) {
        database.write({ session in
            let dto = session.attachment(id: attachmentId)
            guard let attachment = dto?.asAnyModel() else {
                throw ClientError.AttachmentDoesNotExist(id: attachmentId)
            }
            guard attachment.downloadingState?.state == .downloaded else { return }
            guard let localURL = attachment.downloadingState?.localFileURL else { return }
            guard FileManager.default.fileExists(atPath: localURL.path) else { return }
            try FileManager.default.removeItem(at: localURL)
            dto?.clearLocalState()
        }, completion: completion)
    }

    private func updateDownloadProgress<Payload>(
        for attachmentId: AttachmentId,
        payloadType: Payload.Type,
        newState: LocalAttachmentDownloadState,
        localURL: URL,
        completion: (@Sendable (Result<ChatMessageAttachment<Payload>, Error>) -> Void)? = nil
    ) where Payload: DownloadableAttachmentPayload {
        nonisolated(unsafe) var model: ChatMessageAttachment<Payload>?
        database.write({ session in
            guard let attachmentDTO = session.attachment(id: attachmentId) else {
                throw ClientError.AttachmentDoesNotExist(id: attachmentId)
            }
            let needsUpdate: Bool = {
                if case let .downloading(lastProgress) = attachmentDTO.localDownloadState,
                   case let .downloading(currentProgress) = newState {
                    return abs(currentProgress - lastProgress) >= Self.minSignificantDownloadingProgressChange
                } else {
                    return attachmentDTO.localDownloadState != newState
                }
            }()
            guard needsUpdate else { return }
            attachmentDTO.localDownloadState = newState
            // Store only the relative path because sandboxed base URL can change between app launchs
            attachmentDTO.localRelativePath = localURL.relativePath

            guard completion != nil else { return }
            guard let attachmentAnyModel = attachmentDTO.asAnyModel() else {
                throw ClientError.AttachmentDoesNotExist(id: attachmentId)
            }
            guard let result = attachmentAnyModel.attachment(payloadType: Payload.self) else {
                throw ClientError.AttachmentDownloading(id: attachmentId, reason: "Invalid payload type: \(Payload.self)")
            }
            model = result
        }, completion: { error in
            if let error {
                completion?(.failure(error))
            } else if let model {
                completion?(.success(model))
            }
        })
    }

    /// Updates local state of attachment with provided `id` to be enqueued by attachment uploader.
    /// - Parameters:
    ///   - id: The attachment identifier.
    ///   - completion: Called when the attachment database entity is updated. Called with `Error` if update fails.
    func restartFailedAttachmentUploading(
        with id: AttachmentId,
        completion: @escaping @Sendable (Error?) -> Void
    ) {
        database.write({
            guard let attachmentDTO = $0.attachment(id: id) else {
                throw ClientError.AttachmentDoesNotExist(id: id)
            }

            guard case .uploadingFailed = attachmentDTO.localState else {
                throw ClientError.AttachmentEditing(
                    id: id,
                    reason: "uploading can be restarted for attachments in `.uploadingFailed` state only"
                )
            }

            attachmentDTO.localState = .pendingUpload
        }, completion: completion)
    }

    /// Updates local state of the message with provided `messageId` to be enqueued by message sender background worker.
    /// - Parameters:
    ///   - messageId: The message identifier.
    ///   - completion: Called when the message database entity is updated. Called with `Error` if update fails.
    func resendMessage(
        with messageId: MessageId,
        completion: @escaping @Sendable (Error?) -> Void
    ) {
        database.write({
            let messageDTO = try $0.messageEditableByCurrentUser(messageId)

            guard messageDTO.localMessageState == .sendingFailed || messageDTO.isBounced else {
                throw ClientError.MessageEditing(
                    messageId: messageId,
                    reason: "only failed or bounced messages can be resent."
                )
            }

            let failedAttachments = messageDTO.attachments.filter { $0.localState == .uploadingFailed }
            failedAttachments.forEach {
                $0.localState = .pendingUpload
            }

            messageDTO.localMessageState = .pendingSend
        }, completion: completion)
    }

    /// Executes the provided action on the message.
    /// - Parameters:
    ///   - messageId: The message identifier to take the action on.
    ///   - action: The action to take.
    ///   - completion: The completion called when the API call is finished. Called with `Error` if request fails.
    func dispatchEphemeralMessageAction(
        messageId: MessageId,
        action: AttachmentAction,
        completion: (@Sendable (Error?) -> Void)? = nil
    ) {
        database.write({ session in
            let messageDTO = try session.messageEditableByCurrentUser(messageId)

            guard messageDTO.type == MessageType.ephemeral.rawValue else {
                throw ClientError.MessageEditing(
                    messageId: messageId,
                    reason: "actions can be sent only for messages with `.ephemeral` type"
                )
            }

            guard action.isCancel else { return }
            // For ephemeral messages we don't change `state` to `.deleted`
            messageDTO.deletedAt = DBDate()
        }, completion: { error in
            if let error {
                completion?(error)
            } else {
                if action.isCancel {
                    completion?(nil)
                } else {
                    let endpoint: Endpoint<MessageActionResponse> = .runMessageAction(
                        id: messageId,
                        messageActionRequest: MessageActionRequest(formData: [action.name: action.value])
                    )
                    self.apiClient.request(endpoint: endpoint) {
                        switch $0 {
                        case let .success(response):
                            guard let message = response.message else {
                                completion?(nil)
                                return
                            }
                            self.database.write({ session in
                                try session.saveMessage(
                                    payload: message,
                                    syncOwnReactions: true,
                                    skipDraftUpdate: true,
                                    cache: nil
                                )
                            }, completion: { error in
                                completion?(error)
                            })
                        case let .failure(error):
                            completion?(error)
                        }
                    }
                }
            }
        })
    }

    func search(query: MessageSearchQuery, policy: UpdatePolicy = .merge, completion: (@Sendable (Result<MessageSearchResults, Error>) -> Void)? = nil) {
        apiClient.request(endpoint: .search(payload: query.asSearchPayload())) { result in
            switch result {
            case let .success(payload):
                nonisolated(unsafe) var messages = [ChatMessage]()
                self.database.write { session in
                    if case .replace = policy {
                        let dto = session.saveQuery(query: query)
                        dto.messages.removeAll()
                    }

                    let dtos = session.saveMessageSearch(payload: payload, for: query)
                    if completion != nil {
                        messages = try dtos.map { try $0.asModel() }
                    }
                } completion: { error in
                    if let error = error {
                        completion?(.failure(error))
                    } else {
                        completion?(.success(MessageSearchResults(payload: payload, models: messages)))
                    }
                }
            case let .failure(error):
                completion?(.failure(error))
            }
        }
    }

    func clearSearchResults(for query: MessageSearchQuery, completion: (@Sendable (Error?) -> Void)? = nil) {
        database.write { session in
            let dto = session.saveQuery(query: query)
            dto.messages.removeAll()
        } completion: { error in
            completion?(error)
        }
    }

    func translate(messageId: MessageId, to language: TranslationLanguage, completion: (@Sendable (Result<ChatMessage, Error>) -> Void)? = nil) {
        let endpoint: Endpoint<TranslateMessageResponse> = .translateMessage(
            id: messageId,
            translateMessageRequest: TranslateMessageRequest(language: language)
        )
        apiClient.request(endpoint: endpoint, completion: { result in
            switch result {
            case let .success(response):
                nonisolated(unsafe) var translatedMessage: ChatMessage?
                self.database.write { session in
                    let messageDTO = try session.saveMessage(
                        payload: response.message,
                        syncOwnReactions: false,
                        skipDraftUpdate: true,
                        cache: nil
                    )
                    if completion != nil {
                        translatedMessage = try messageDTO.asModel()
                    }
                } completion: { error in
                    if let translatedMessage, error == nil {
                        completion?(.success(translatedMessage))
                    } else {
                        completion?(.failure(error ?? ClientError.Unknown()))
                    }
                }
            case let .failure(error):
                completion?(.failure(error))
            }
        })
    }

    func addMark(
        _ type: MessageMarkType,
        cid: ChannelId,
        messageId: MessageId,
        completion: (@Sendable (Error?) -> Void)? = nil
    ) {
        database.read { session in
            Self.shouldSendMark(type, cid: cid, messageId: messageId, session: session)
        } completion: { result in
            guard (try? result.get()) ?? true else {
                completion?(nil)
                return
            }
            self.sendMark(type, messageId: messageId, completion: completion)
        }
    }

    // The server refuses a type the channel type doesn't list and a user without the capability, and ignores
    // a mark on the current user's own message or a repeated one. Without the channel or the message stored,
    // there is nothing to check, so the server decides.
    private static func shouldSendMark(
        _ type: MessageMarkType,
        cid: ChannelId,
        messageId: MessageId,
        session: DatabaseSession
    ) -> Bool {
        if let channel = session.channel(cid: cid) {
            guard
                channel.config.markTypes?.contains(type.rawValue) == true,
                channel.ownCapabilities.contains(ChannelCapability.sendMessageMark.rawValue)
            else { return false }
        }
        if let currentUserId = session.currentUser?.user.id, let message = session.message(id: messageId) {
            guard
                message.user.id != currentUserId,
                !message.decodedOwnMarks().contains(where: { $0.type == type.rawValue })
            else { return false }
        }
        return true
    }

    private func sendMark(
        _ type: MessageMarkType,
        messageId: MessageId,
        completion: (@Sendable (Error?) -> Void)?
    ) {
        let endpoint: Endpoint<CreateMessageMarkResponse> = .createMessageMark(
            id: messageId,
            createMessageMarkRequest: CreateMessageMarkRequest(type: type.rawValue)
        )
        apiClient.request(endpoint: endpoint) { result in
            switch result {
            case let .success(response):
                self.database.write { session in
                    // The server answers a mark on the current user's own message without writing it.
                    guard
                        let currentUserId = session.currentUser?.user.id,
                        let messageDTO = session.message(id: messageId),
                        messageDTO.user.id != currentUserId
                    else { return }
                    messageDTO.addMark(response.mark.asModel(), currentUserId: currentUserId)
                } completion: { error in
                    completion?(error)
                }
            case let .failure(error):
                completion?(error)
            }
        }
    }

    func loadMarks(
        messageId: MessageId,
        type: MessageMarkType?,
        limit: Int?,
        next: String?,
        completion: @escaping @Sendable (Result<MessageMarkPage, Error>) -> Void
    ) {
        let request = QueryMessageMarksRequest(
            filter: type.map { QueryMessageMarksFilter(type: $0.rawValue) },
            limit: limit,
            next: next
        )
        apiClient.request(endpoint: .queryMessageMarks(id: messageId, queryMessageMarksRequest: request)) { result in
            completion(result.map { $0.asModel() })
        }
    }

    func transcribe(messageId: MessageId, completion: (@Sendable (Error?) -> Void)? = nil) {
        // The server stores no pending state for on-demand requests, so it is kept locally until
        // the server sends the transcript, and removed if the request fails.
        database.write(converting: { session in
            try Self.markVoiceRecordingsPendingTranscription(messageId: messageId, session: session)
        }, completion: { result in
            if case let .failure(error) = result, error is ClientError.MessageAlreadyTranscribed {
                completion?(error)
                return
            }
            let pendingAttachmentIds = (try? result.get()) ?? []
            self.apiClient.request(endpoint: .transcribeMessage(id: messageId)) { result in
                switch result {
                case .success:
                    completion?(nil)
                case let .failure(error):
                    guard !pendingAttachmentIds.isEmpty else {
                        completion?(error)
                        return
                    }
                    self.database.write({ session in
                        Self.removePendingTranscription(attachmentIds: pendingAttachmentIds, session: session)
                    }, completion: { _ in
                        completion?(error)
                    })
                }
            }
        })
    }

    private static func markVoiceRecordingsPendingTranscription(
        messageId: MessageId,
        session: DatabaseSession
    ) throws -> [AttachmentId] {
        guard let messageDTO = session.message(id: messageId) else { return [] }
        let message = try messageDTO.asModel()
        let untranscribedIds = Set(message.voiceRecordingsWithoutTranscript.map(\.id))
        if !message.voiceRecordingAttachments.isEmpty && untranscribedIds.isEmpty {
            throw ClientError.MessageAlreadyTranscribed()
        }
        var pendingAttachmentIds: [AttachmentId] = []
        for attachmentDTO in messageDTO.attachments {
            guard let attachmentId = attachmentDTO.attachmentID, untranscribedIds.contains(attachmentId) else { continue }
            attachmentDTO.localVoiceTranscriptStatus = .pending
            pendingAttachmentIds.append(attachmentId)
        }
        return pendingAttachmentIds
    }

    private static func removePendingTranscription(attachmentIds: [AttachmentId], session: DatabaseSession) {
        for attachmentId in attachmentIds {
            guard let attachmentDTO = session.attachment(id: attachmentId) else { continue }
            attachmentDTO.localVoiceTranscriptStatus = nil
        }
    }

    func markThreadRead(
        cid: ChannelId,
        threadId: MessageId,
        completion: @escaping (@Sendable (Error?) -> Void)
    ) {
        apiClient.request(
            endpoint: .markRead(type: cid.type.rawValue, id: cid.id, markReadRequest: MarkReadRequest(threadId: threadId))
        ) { result in
            completion(result.error)
        }
    }

    func markThreadUnread(
        cid: ChannelId,
        threadId: MessageId,
        completion: @escaping (@Sendable (Error?) -> Void)
    ) {
        apiClient.request(
            endpoint: .markUnread(type: cid.type.rawValue, id: cid.id, markUnreadRequest: MarkUnreadRequest(threadId: threadId))
        ) { result in
            completion(result.error)
        }
    }

    func loadThread(query: ThreadQuery, completion: @escaping @Sendable (Result<ChatThread, Error>) -> Void) {
        apiClient.request(
            endpoint: .getThread(
                messageId: query.messageId,
                watch: query.watch,
                replyLimit: query.replyLimit,
                participantLimit: query.participantLimit,
                memberLimit: query.memberLimit,
                requiresConnectionId: query.watch
            )
        ) { result in
            switch result {
            case .success(let response):
                self.database.write(converting: { session in
                    try session.saveThread(payload: response.thread, cache: nil).asModel()
                }, completion: completion)
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    func updateThread(
        for messageId: MessageId,
        request: UpdateThreadPartialRequest,
        completion: @escaping @Sendable (Result<ChatThread, Error>) -> Void
    ) {
        apiClient.request(
            endpoint: .updateThreadPartial(
                messageId: messageId,
                updateThreadPartialRequest: request
            )) { result in
                switch result {
                case .success(let response):
                    self.database.write(converting: { session in
                        guard let threadDTO = try session.saveThread(partialPayload: response.thread) else {
                            throw ClientError("Thread \(response.thread.parentMessageId) was not saved")
                        }
                        return try threadDTO.asModel()
                    }, completion: completion)
                case .failure(let error):
                    completion(.failure(error))
                }
            }
    }
}

extension MessageUpdater {
    struct MessageSearchResults {
        let payload: SearchResponse
        let models: [ChatMessage]

        var next: String? { payload.next }
    }
}

// MARK: - Private

private extension MessageUpdater {
    func fetchAndSaveMessageIfNeeded(_ messageId: MessageId, cid: ChannelId, completion: @escaping @Sendable (Error?) -> Void) {
        checkMessageExistsLocally(messageId) { exists in
            exists ? completion(nil) : self.getMessage(
                cid: cid,
                messageId: messageId,
                completion: { completion($0.error) }
            )
        }
    }

    func checkMessageExistsLocally(_ messageId: MessageId, completion: @escaping @Sendable (Bool) -> Void) {
        let context = database.backgroundReadOnlyContext
        context.perform {
            let exists = context.message(id: messageId) != nil
            completion(exists)
        }
    }
}

extension ClientError {
    final class MessageDoesNotExist: ClientError, @unchecked Sendable {
        init(messageId: MessageId) {
            super.init("There is no `MessageDTO` instance in the DB matching id: \(messageId).")
        }
    }

    final class MessageEditing: ClientError, @unchecked Sendable {
        init(messageId: String, reason: String) {
            super.init("Message with id: \(messageId) can't be edited (\(reason)")
        }
    }

    /// The message can't be edited because its edit window has passed. See ``ChannelConfig/messageEditWindow``.
    public final class MessageEditWindowExpired: ClientError, @unchecked Sendable {
        init(messageId: MessageId) {
            super.init("The edit window of the message with id: \(messageId) has passed.")
        }
    }

    /// The message can't be deleted because its delete window has passed. See ``ChannelConfig/messageDeleteWindow``.
    public final class MessageDeleteWindowExpired: ClientError, @unchecked Sendable {
        init(messageId: MessageId) {
            super.init("The delete window of the message with id: \(messageId) has passed.")
        }
    }
}

extension DatabaseSession {
    /// This helper return the message if it can be edited by the current user.
    /// The message entity will be returned if it exists and authored by the current user.
    /// If any of the requirements is not met the error will be thrown.
    ///
    /// - Parameter messageId: The message identifier.
    /// - Throws: Either `CurrentUserDoesNotExist`/`MessageDoesNotExist`/
    /// - Returns: The message entity.
    func messageEditableByCurrentUser(_ messageId: MessageId) throws -> MessageDTO {
        guard currentUser != nil else {
            throw ClientError.CurrentUserDoesNotExist()
        }

        guard let messageDTO = message(id: messageId) else {
            throw ClientError.MessageDoesNotExist(messageId: messageId)
        }

        return messageDTO
    }
}

extension MessageUpdater {
    func addReaction(
        _ type: MessageReactionType,
        score: Int,
        enforceUnique: Bool,
        skipPush: Bool,
        pushEmojiCode: String?,
        extraData: [String: RawJSON],
        messageId: MessageId
    ) async throws {
        try await withCheckedThrowingContinuation { continuation in
            addReaction(
                type,
                score: score,
                enforceUnique: enforceUnique,
                skipPush: skipPush,
                pushEmojiCode: pushEmojiCode,
                extraData: extraData,
                messageId: messageId
            ) { error in
                continuation.resume(with: error)
            }
        }
    }

    func clearSearchResults(for query: MessageSearchQuery) async throws {
        try await withCheckedThrowingContinuation { continuation in
            clearSearchResults(for: query) { error in
                continuation.resume(with: error)
            }
        }
    }

    func createNewReply(
        in cid: ChannelId,
        messageId: MessageId?,
        text: String,
        pinning: MessagePinning?,
        command: String?,
        arguments: String?,
        parentMessageId: MessageId,
        attachments: [AnyAttachmentPayload],
        mentionedUserIds: [UserId],
        mentionedHere: Bool = false,
        mentionedChannel: Bool = false,
        mentionedGroupIds: [String] = [],
        mentionedRoles: [String] = [],
        showReplyInChannel: Bool,
        isSilent: Bool,
        quotedMessageId: MessageId?,
        skipPush: Bool,
        skipEnrichUrl: Bool,
        extraData: [String: RawJSON]
    ) async throws -> ChatMessage {
        try await withCheckedThrowingContinuation { continuation in
            createNewReply(
                in: cid,
                messageId: messageId,
                text: text,
                pinning: pinning,
                command: command,
                arguments: arguments,
                parentMessageId: parentMessageId,
                attachments: attachments,
                mentionedUserIds: mentionedUserIds,
                mentionedHere: mentionedHere,
                mentionedChannel: mentionedChannel,
                mentionedGroupIds: mentionedGroupIds,
                mentionedRoles: mentionedRoles,
                showReplyInChannel: showReplyInChannel,
                isSilent: isSilent,
                quotedMessageId: quotedMessageId,
                skipPush: skipPush,
                skipEnrichUrl: skipEnrichUrl,
                extraData: extraData
            ) { result in
                continuation.resume(with: result)
            }
        }
    }

    func deleteLocalAttachmentDownload(for attachmentId: AttachmentId) async throws {
        try await withCheckedThrowingContinuation { continuation in
            deleteLocalAttachmentDownload(for: attachmentId) { error in
                continuation.resume(with: error)
            }
        }
    }

    func deleteMessage(messageId: MessageId, hard: Bool, deleteForMe: Bool? = nil) async throws {
        try await withCheckedThrowingContinuation { continuation in
            deleteMessage(messageId: messageId, hard: hard, deleteForMe: deleteForMe) { error in
                continuation.resume(with: error)
            }
        }
    }

    func deleteReaction(_ type: MessageReactionType, messageId: MessageId) async throws {
        try await withCheckedThrowingContinuation { continuation in
            deleteReaction(type, messageId: messageId) { error in
                continuation.resume(with: error)
            }
        }
    }

    func dispatchEphemeralMessageAction(
        messageId: MessageId,
        action: AttachmentAction
    ) async throws {
        try await withCheckedThrowingContinuation { continuation in
            dispatchEphemeralMessageAction(
                messageId: messageId,
                action: action
            ) { error in
                continuation.resume(with: error)
            }
        }
    }

    func downloadAttachment<Payload>(
        _ attachment: ChatMessageAttachment<Payload>,
        request: URLRequest? = nil
    ) async throws -> ChatMessageAttachment<Payload> where Payload: DownloadableAttachmentPayload {
        try await withCheckedThrowingContinuation { continuation in
            downloadAttachment(attachment, request: request) { result in
                continuation.resume(with: result)
            }
        }
    }

    func editMessage(
        messageId: MessageId,
        text: String,
        skipEnrichUrl: Bool,
        skipPush: Bool,
        attachments: [AnyAttachmentPayload] = [],
        mentionedUserIds: [UserId]? = nil,
        mentionedHere: Bool? = nil,
        mentionedChannel: Bool? = nil,
        mentionedGroupIds: [String]? = nil,
        mentionedRoles: [String]? = nil,
        restrictedVisibility: [UserId] = [],
        extraData: [String: RawJSON]? = nil
    ) async throws -> ChatMessage {
        try await withCheckedThrowingContinuation { continuation in
            editMessage(
                messageId: messageId,
                text: text,
                skipEnrichUrl: skipEnrichUrl,
                skipPush: skipPush,
                attachments: attachments,
                mentionedUserIds: mentionedUserIds,
                mentionedHere: mentionedHere,
                mentionedChannel: mentionedChannel,
                mentionedGroupIds: mentionedGroupIds,
                mentionedRoles: mentionedRoles,
                restrictedVisibility: restrictedVisibility,
                extraData: extraData
            ) { result in
                continuation.resume(with: result)
            }
        }
    }

    func flagMessage(
        _ flag: Bool,
        with messageId: MessageId,
        in cid: ChannelId,
        reason: String?,
        extraData: [String: RawJSON]?
    ) async throws {
        try await withCheckedThrowingContinuation { continuation in
            flagMessage(
                flag,
                with: messageId,
                in: cid,
                reason: reason,
                extraData: extraData
            ) { error in
                continuation.resume(with: error)
            }
        }
    }

    func getMessage(cid: ChannelId, messageId: MessageId) async throws -> ChatMessage {
        try await withCheckedThrowingContinuation { continuation in
            getMessage(cid: cid, messageId: messageId) { result in
                continuation.resume(with: result)
            }
        }
    }

    func loadReactions(
        cid: ChannelId,
        messageId: MessageId,
        pagination: Pagination
    ) async throws -> [ChatMessageReaction] {
        try await withCheckedThrowingContinuation { continuation in
            loadReactions(
                cid: cid,
                messageId: messageId,
                pagination: pagination
            ) { result in
                continuation.resume(with: result)
            }
        }
    }

    @discardableResult func loadReplies(
        cid: ChannelId,
        messageId: MessageId,
        pagination: MessagesPagination,
        paginationStateHandler: MessagesPaginationStateHandling
    ) async throws -> GetRepliesResponse {
        try await withCheckedThrowingContinuation { continuation in
            loadReplies(
                cid: cid,
                messageId: messageId,
                pagination: pagination,
                paginationStateHandler: paginationStateHandler
            ) { result in
                continuation.resume(with: result)
            }
        }
    }

    func pinMessage(messageId: MessageId, pinning: MessagePinning) async throws -> ChatMessage {
        try await withCheckedThrowingContinuation { continuation in
            pinMessage(messageId: messageId, pinning: pinning) { result in
                continuation.resume(with: result)
            }
        }
    }

    func resendAttachment(with id: AttachmentId) async throws {
        try await withCheckedThrowingContinuation { continuation in
            restartFailedAttachmentUploading(with: id) { error in
                continuation.resume(with: error)
            }
        }
    }

    func resendMessage(with messageId: MessageId) async throws {
        try await withCheckedThrowingContinuation { continuation in
            resendMessage(with: messageId) { error in
                continuation.resume(with: error)
            }
        }
    }

    func search(query: MessageSearchQuery, policy: UpdatePolicy) async throws -> MessageSearchResults {
        try await withCheckedThrowingContinuation { continuation in
            search(query: query, policy: policy) { result in
                continuation.resume(with: result)
            }
        }
    }

    func translate(messageId: MessageId, to language: TranslationLanguage) async throws -> ChatMessage {
        try await withCheckedThrowingContinuation { continuation in
            translate(messageId: messageId, to: language) { result in
                continuation.resume(with: result)
            }
        }
    }

    func addMark(_ type: MessageMarkType, cid: ChannelId, messageId: MessageId) async throws {
        try await withCheckedThrowingContinuation { continuation in
            addMark(type, cid: cid, messageId: messageId) { error in
                continuation.resume(with: error)
            }
        }
    }

    func loadMarks(
        messageId: MessageId,
        type: MessageMarkType?,
        limit: Int?,
        next: String?
    ) async throws -> MessageMarkPage {
        try await withCheckedThrowingContinuation { continuation in
            loadMarks(messageId: messageId, type: type, limit: limit, next: next) { result in
                continuation.resume(with: result)
            }
        }
    }

    func transcribe(messageId: MessageId) async throws {
        try await withCheckedThrowingContinuation { continuation in
            transcribe(messageId: messageId) { error in
                continuation.resume(with: error)
            }
        }
    }

    func unpinMessage(messageId: MessageId) async throws -> ChatMessage {
        try await withCheckedThrowingContinuation { continuation in
            unpinMessage(messageId: messageId) { result in
                continuation.resume(with: result)
            }
        }
    }

    // MARK: -

    func loadReplies(
        for parentMessageId: MessageId,
        pagination: MessagesPagination,
        cid: ChannelId,
        paginationStateHandler: MessagesPaginationStateHandling
    ) async throws -> [ChatMessage] {
        let payload = try await loadReplies(
            cid: cid,
            messageId: parentMessageId,
            pagination: pagination,
            paginationStateHandler: paginationStateHandler
        )
        guard let fromDate = payload.messages.first?.createdAt else { return [] }
        guard let toDate = payload.messages.last?.createdAt else { return [] }
        return try await repository.replies(from: fromDate, to: toDate, in: parentMessageId)
    }

    func loadReplies(
        for parentMessageId: MessageId,
        before replyId: MessageId?,
        limit: Int?,
        cid: ChannelId,
        paginationStateHandler: MessagesPaginationStateHandling
    ) async throws {
        guard !paginationStateHandler.state.hasLoadedAllPreviousMessages else { return }
        guard !paginationStateHandler.state.isLoadingPreviousMessages else { return }
        guard let replyId = replyId ?? paginationStateHandler.state.oldestFetchedMessage?.id else {
            throw ClientError.MessageEmptyReplies()
        }
        let pageSize = limit ?? .messagesPageSize
        let pagination = MessagesPagination(pageSize: pageSize, parameter: .lessThan(replyId))
        try await loadReplies(
            cid: cid,
            messageId: parentMessageId,
            pagination: pagination,
            paginationStateHandler: paginationStateHandler
        )
    }

    func loadReplies(
        for parentMessageId: MessageId,
        after replyId: MessageId?,
        limit: Int?,
        cid: ChannelId,
        paginationStateHandler: MessagesPaginationStateHandling
    ) async throws {
        guard !paginationStateHandler.state.hasLoadedAllNextMessages else { return }
        guard !paginationStateHandler.state.isLoadingNextMessages else { return }
        guard let replyId = replyId ?? paginationStateHandler.state.newestFetchedMessage?.id else {
            throw ClientError.MessageEmptyReplies()
        }
        let pageSize = limit ?? .messagesPageSize
        let pagination = MessagesPagination(pageSize: pageSize, parameter: .greaterThan(replyId))
        try await loadReplies(
            cid: cid,
            messageId: parentMessageId,
            pagination: pagination,
            paginationStateHandler: paginationStateHandler
        )
    }

    func loadReplies(
        for parentMessageId: MessageId,
        around replyId: MessageId,
        limit: Int?,
        cid: ChannelId,
        paginationStateHandler: MessagesPaginationStateHandling
    ) async throws {
        guard !paginationStateHandler.state.isLoadingMiddleMessages else { return }
        let pageSize = limit ?? .messagesPageSize
        let pagination = MessagesPagination(pageSize: pageSize, parameter: .around(replyId))
        try await loadReplies(
            cid: cid,
            messageId: parentMessageId,
            pagination: pagination,
            paginationStateHandler: paginationStateHandler
        )
    }
}
