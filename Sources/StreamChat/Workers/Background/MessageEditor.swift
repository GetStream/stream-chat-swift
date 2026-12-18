//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import CoreData
import Foundation

/// Observers the storage for messages in a `pendingSync` state and updates them on the backend.
///
/// Sending of the message has the following phases:
///     1. When a message with `pendingSync` state local state appears in the db, the editor eques it in the sending queue.
///     2. The pending messages are edited one by one, the order doesn't matter here.
///     3. When the message is being sent, its local state is changed to `syncing`
///     4. If the operation is successful, the local state of the message is changed to `nil`. If the operation fails, the local
///     state of is changed to `syncingFailed`.
///
// TODO:
/// - Message edit retry
/// - Start editing messages when connection status changes (offline -> online)
///
class MessageEditor: Worker, @unchecked Sendable {
    @Atomic private var pendingMessageIDs: Set<MessageId> = []

    private let observer: StateLayerDatabaseObserver<ListResult, MessageId, MessageDTO>
    private let messageRepository: MessageRepository
    private var continuations = [MessageId: CheckedContinuation<ChatMessage, Error>]()
    private let continuationsQueue = DispatchQueue(label: "co.getStream.ChatClient.MessageEditor")

    init(messageRepository: MessageRepository, database: DatabaseContainer, apiClient: APIClient) {
        observer = StateLayerDatabaseObserver(
            database: database,
            fetchRequest: MessageDTO.messagesPendingSyncFetchRequest(),
            itemCreator: { $0.id },
            itemReuseKeyPaths: nil
        )
        self.messageRepository = messageRepository
        super.init(database: database, apiClient: apiClient)

        startObserving()
    }

    // MARK: - Private

    private func startObserving() {
        observer.startObserving(waitForInitialFetch: false) { [weak self] _, changes in
            self?.handleChanges(changes: changes)
        }
    }

    private func handleChanges(changes: [ListChange<MessageId>]) {
        guard !changes.isEmpty else { return }

        var wasEmpty: Bool = false
        _pendingMessageIDs.mutate { pendingMessageIDs in
            wasEmpty = pendingMessageIDs.isEmpty
            changes.pendingEditMessageIDs.forEach { pendingMessageIDs.insert($0) }
        }

        if wasEmpty {
            processNextMessage()
        }
    }

    private func processNextMessage() {
        database.write { [weak self, weak messageRepository] session in
            guard let messageId = self?.pendingMessageIDs.first else { return }

            guard
                let dto = session.message(id: messageId),
                dto.localMessageState == .pendingSync
            else {
                self?.removeMessageIDAndContinue(messageId, result: .failure(ClientError.MessageDoesNotExist(messageId: messageId)))
                return
            }

            let requestBody = dto.asMessageRequest()
            let skipPush = dto.skipPush
            let skipEnrichUrl = dto.skipEnrichUrl
            messageRepository?.updateMessage(withID: messageId, localState: .syncing) { [weak self, weak messageRepository] _ in
                self?.apiClient.request(
                    endpoint: .updateMessage(
                        id: messageId,
                        updateMessageRequest: UpdateMessageRequest(
                            message: requestBody,
                            skipEnrichUrl: skipEnrichUrl,
                            skipPush: skipPush
                        )
                    )
                ) { [weak self, weak messageRepository] apiResult in
                    if apiResult.error?.isMessageWindowExpiredError == true {
                        let result: Result<ChatMessage, Error> = .failure(ClientError.MessageEditWindowExpired(messageId: messageId))
                        messageRepository?.getMessage(messageId: messageId, discardingLocalChanges: true) { [weak self, weak messageRepository] error in
                            guard error != nil else {
                                self?.removeMessageIDAndContinue(messageId, result: result)
                                return
                            }
                            messageRepository?.updateMessage(withID: messageId, localState: .syncingFailed) { [weak self] _ in
                                self?.removeMessageIDAndContinue(messageId, result: result)
                            }
                        }
                        return
                    }
                    let newMessageState: LocalMessageState? = apiResult.error == nil ? nil : .syncingFailed

                    messageRepository?.updateMessage(
                        withID: messageId,
                        localState: newMessageState
                    ) { [weak self] updateResult in
                        switch apiResult {
                        case .success:
                            self?.removeMessageIDAndContinue(messageId, result: updateResult)
                        case let .failure(apiError):
                            self?.removeMessageIDAndContinue(messageId, result: .failure(apiError))
                        }
                    }
                }
            }
        }
    }

    private func removeMessageIDAndContinue(_ messageId: MessageId, result: Result<ChatMessage, Error>) {
        _pendingMessageIDs.mutate { $0.remove(messageId) }
        notifyAPIRequestFinished(for: messageId, result: result)
        processNextMessage()
    }
}

private extension Array where Element == ListChange<MessageId> {
    var pendingEditMessageIDs: [MessageId] {
        compactMap {
            switch $0 {
            case let .insert(messageId, _), let .update(messageId, _):
                return messageId
            case .move, .remove:
                return nil
            }
        }
    }
}

// MARK: - Chat State Layer

extension MessageEditor {
    func waitForAPIRequest(messageId: MessageId) async throws -> ChatMessage {
        try await withCheckedThrowingContinuation { continuation in
            registerContinuation(forMessage: messageId, continuation: continuation)
        }
    }
    
    private func registerContinuation(
        forMessage messageId: MessageId,
        continuation: CheckedContinuation<ChatMessage, Error>
    ) {
        continuationsQueue.async {
            self.continuations[messageId] = continuation
        }
    }
    
    private func notifyAPIRequestFinished(
        for messageId: MessageId,
        result: Result<ChatMessage, Error>
    ) {
        continuationsQueue.async {
            guard let continuation = self.continuations.removeValue(forKey: messageId) else { return }
            continuation.resume(with: result)
        }
    }
}
