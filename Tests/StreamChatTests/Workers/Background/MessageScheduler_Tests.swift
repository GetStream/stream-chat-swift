//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class MessageScheduler_Tests: XCTestCase {
    var apiClient: APIClient_Spy!
    var database: DatabaseContainer_Spy!
    var eventNotificationCenter: EventNotificationCenter_Mock!
    var repository: ScheduledMessagesRepository!
    var scheduler: MessageScheduler!
    var cid: ChannelId!
    var userId: UserId!

    // MARK: - Setup

    override func setUp() {
        super.setUp()

        apiClient = APIClient_Spy()
        database = DatabaseContainer_Spy()
        eventNotificationCenter = EventNotificationCenter_Mock(database: database)
        repository = ScheduledMessagesRepository(database: database, apiClient: apiClient)
        cid = .unique
        userId = .unique
        try? database.createCurrentUser(id: userId)
        scheduler = makeScheduler()
    }

    override func tearDown() {
        apiClient.cleanUp()

        weak var weakScheduler = scheduler
        weak var weakRepository = repository
        weak var weakAPIClient = apiClient
        weak var weakDatabase = database
        scheduler = nil
        eventNotificationCenter = nil
        repository = nil
        apiClient = nil
        database = nil
        wait(until: { weakScheduler == nil && weakRepository == nil && weakAPIClient == nil && weakDatabase == nil })
        cid = nil
        userId = nil

        super.tearDown()
    }

    // MARK: - Tests

    func test_scheduler_sendsTheMessage_whenItIsScheduledLocally() throws {
        apiClient.test_mockResponseResult(.success(sendResponse(id: "scheduled-id")))

        try scheduleLocally(id: "scheduled-id")

        wait(until: { [self] in
            apiClient.request_endpoint?.path.value == EndpointPath.sendMessage(type: cid.type.rawValue, id: cid.id).value
        })
        wait(until: { [self] in localState(of: "scheduled-id") == nil })
    }

    func test_scheduler_waitsForTheAttachmentsToBeUploaded() throws {
        apiClient.test_mockResponseResult(.success(sendResponse(id: "scheduled-id")))

        try scheduleLocally(id: "scheduled-id", attachments: [.mockFile])

        waitWhile { [self] in apiClient.request_endpoint == nil }

        try database.writeSynchronously { session in
            session.scheduledMessage(id: "scheduled-id")?.message?.attachments.forEach { $0.localState = .uploaded }
        }

        wait(until: { [self] in
            apiClient.request_endpoint?.path.value == EndpointPath.sendMessage(type: cid.type.rawValue, id: cid.id).value
        })
    }

    func test_scheduler_syncsTheChanges_ofAMessageOnTheServer() throws {
        try database.writeSynchronously { [cid, userId] session in
            try session.saveScheduledMessage(payload: .dummy(id: "scheduled-id", cid: cid!, user: .dummy(userId: userId!)))
        }
        apiClient.test_mockResponseResult(.success(UpdateScheduledMessageResponse(
            scheduledMessage: .dummy(id: "scheduled-id", cid: cid, user: .dummy(userId: userId))
        )))

        try database.writeSynchronously { session in
            try session.updateScheduledMessage(id: "scheduled-id", content: nil, scheduledAt: Date().addingTimeInterval(7200))
        }

        wait(until: { [self] in
            apiClient.request_endpoint?.path.value == EndpointPath.updateScheduledMessage(id: "scheduled-id").value
        })
    }

    func test_scheduler_whenStarted_syncsTheChangesStuckInSyncing() throws {
        scheduler = nil
        try database.writeSynchronously { [cid, userId] session in
            try session.saveScheduledMessage(payload: .dummy(id: "scheduled-id", cid: cid!, user: .dummy(userId: userId!)))
            try session.updateScheduledMessage(id: "scheduled-id", content: nil, scheduledAt: Date().addingTimeInterval(7200))
            session.scheduledMessage(id: "scheduled-id")?.message?.localMessageState = .syncing
        }
        apiClient.test_mockResponseResult(.success(UpdateScheduledMessageResponse(
            scheduledMessage: .dummy(id: "scheduled-id", cid: cid, user: .dummy(userId: userId))
        )))

        scheduler = makeScheduler()

        wait(until: { [self] in
            apiClient.request_endpoint?.path.value == EndpointPath.updateScheduledMessage(id: "scheduled-id").value
        })
        wait(until: { [self] in localState(of: "scheduled-id") == nil })
    }

    func test_scheduler_withoutConnection_sendsTheMessageAgainOnceConnected() throws {
        let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        apiClient.test_mockResponseResult(Result<SendMessageResponsePayload, Error>.failure(error))

        try scheduleLocally(id: "scheduled-id")

        wait(until: { [self] in apiClient.request_allRecordedCalls.count == 1 })
        wait(until: { [self] in localState(of: "scheduled-id") == .pendingSend })
        waitWhile { [self] in apiClient.request_allRecordedCalls.count == 1 }

        apiClient.test_mockResponseResult(.success(sendResponse(id: "scheduled-id")))
        scheduler.didUpdateConnectionState(.connected(healthCheckInfo: .init(connectionId: .unique)))

        wait(until: { [self] in apiClient.request_allRecordedCalls.count == 2 })
        wait(until: { [self] in localState(of: "scheduled-id") == nil })
    }

    func test_scheduler_whenConnected_uploadsAgainTheAttachmentsThatFailedWithoutConnection() throws {
        try scheduleLocally(id: "pending-id", attachments: [.mockFile])
        try scheduleLocally(id: "failed-id", attachments: [.mockFile])
        try database.writeSynchronously { session in
            session.scheduledMessage(id: "pending-id")?.message?.attachments.forEach { $0.localState = .uploadingFailed }
            let failed = session.scheduledMessage(id: "failed-id")?.message
            failed?.attachments.forEach { $0.localState = .uploadingFailed }
            failed?.localMessageState = .sendingFailed
        }

        scheduler.didUpdateConnectionState(.connected(healthCheckInfo: .init(connectionId: .unique)))

        wait(until: { [self] in attachmentStates(of: "pending-id") == [.pendingUpload] })
        XCTAssertEqual(attachmentStates(of: "failed-id"), [.uploadingFailed])
    }

    func test_scheduler_whenTheRequestFails_marksTheMessageFailed() throws {
        let error = ClientError(with: APIError(code: 4, message: "Pick a time at least 1 minute from now", statusCode: 400))
        apiClient.test_mockResponseResult(Result<SendMessageResponsePayload, Error>.failure(error))

        try scheduleLocally(id: "scheduled-id")

        wait(until: { [self] in localState(of: "scheduled-id") == .sendingFailed })
    }

    func test_scheduler_whenTheServerSendsTheMessageRightAway_postsASentNowEvent() throws {
        try database.createChannel(cid: cid)
        apiClient.test_mockResponseResult(.success(SendMessageResponsePayload(
            message: .dummy(messageId: "scheduled-id", authorUserId: userId, cid: cid),
            scheduledMessage: nil
        )))

        try scheduleLocally(id: "scheduled-id")

        wait(until: { [self] in !eventNotificationCenter.mock_processCalledWithEvents.isEmpty })
        let event = try XCTUnwrap(eventNotificationCenter.mock_processCalledWithEvents.first as? ScheduledMessageSentEvent)
        XCTAssertTrue(event.isSentNow)
        XCTAssertEqual(event.messageId, "scheduled-id")
        XCTAssertEqual(event.cid, cid)
    }

    func test_scheduler_sendsNow_aMessageMarkedToBeSentNow() throws {
        try database.writeSynchronously { [cid, userId] session in
            let dto = try session.saveScheduledMessage(payload: .dummy(id: "scheduled-id", cid: cid!, user: .dummy(userId: userId!)))
            dto.isPendingSendNow = true
        }
        apiClient.test_mockResponseResult(.success(SendScheduledMessageNowResponse(
            scheduledMessage: .dummy(id: "scheduled-id", cid: cid, user: .dummy(userId: userId), status: .sending)
        )))

        wait(until: { [self] in
            apiClient.request_endpoint?.path.value == EndpointPath.sendScheduledMessageNow(id: "scheduled-id").value
        })
    }

    func test_scheduler_waitsForTheAttachmentsBeforeSendingNow() throws {
        try scheduleLocally(id: "scheduled-id", attachments: [.mockFile])
        try database.writeSynchronously { session in
            session.scheduledMessage(id: "scheduled-id")?.isPendingSendNow = true
        }

        waitWhile { [self] in apiClient.request_endpoint == nil }
    }

    func test_scheduler_deletesOnTheServer_aMessageDeletedLocally() throws {
        try saveOnServer(id: "scheduled-id")
        apiClient.test_mockResponseResult(.success(deleteResponse(id: "scheduled-id")))

        _ = try waitFor { repository.delete(id: "scheduled-id", completion: $0) }

        wait(until: { [self] in
            apiClient.request_endpoint?.path.value == EndpointPath.deleteScheduledMessage(id: "scheduled-id").value
        })
        wait(until: { [self] in !isStored("scheduled-id") })
    }

    func test_scheduler_withoutConnection_deletesAgainOnceConnected() throws {
        try saveOnServer(id: "scheduled-id")
        let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        apiClient.test_mockResponseResult(Result<DeleteScheduledMessageResponse, Error>.failure(error))

        _ = try waitFor { repository.delete(id: "scheduled-id", completion: $0) }

        wait(until: { [self] in apiClient.request_allRecordedCalls.count == 1 })
        waitWhile { [self] in apiClient.request_allRecordedCalls.count == 1 }
        XCTAssertEqual(localState(of: "scheduled-id"), .deleting)

        apiClient.test_mockResponseResult(.success(deleteResponse(id: "scheduled-id")))
        scheduler.didUpdateConnectionState(.connected(healthCheckInfo: .init(connectionId: .unique)))

        wait(until: { [self] in apiClient.request_allRecordedCalls.count == 2 })
        wait(until: { [self] in !isStored("scheduled-id") })
    }

    func test_scheduler_whenTheDeleteFails_deletesAgainOnceConnected() throws {
        try saveOnServer(id: "scheduled-id")
        let error = ClientError(with: APIError(code: -1, message: "Internal error", statusCode: 500))
        apiClient.test_mockResponseResult(Result<DeleteScheduledMessageResponse, Error>.failure(error))

        _ = try waitFor { repository.delete(id: "scheduled-id", completion: $0) }

        wait(until: { [self] in localState(of: "scheduled-id") == .deletingFailed })
        waitWhile { [self] in apiClient.request_allRecordedCalls.count == 1 }

        apiClient.test_mockResponseResult(.success(deleteResponse(id: "scheduled-id")))
        scheduler.didUpdateConnectionState(.connected(healthCheckInfo: .init(connectionId: .unique)))

        wait(until: { [self] in !isStored("scheduled-id") })
    }

    func test_scheduler_whenDeletedWhileSyncing_deletesItAfterTheSync() throws {
        try saveOnServer(id: "scheduled-id")
        apiClient.test_mockResponseResult(.success(deleteResponse(id: "scheduled-id")))
        try database.writeSynchronously { session in
            try session.updateScheduledMessage(id: "scheduled-id", content: nil, scheduledAt: Date().addingTimeInterval(7200))
        }
        wait(until: { [self] in
            apiClient.request_endpoint?.path.value == EndpointPath.updateScheduledMessage(id: "scheduled-id").value
        })

        _ = try waitFor { repository.delete(id: "scheduled-id", completion: $0) }
        apiClient.test_simulateResponse(.success(UpdateScheduledMessageResponse(
            scheduledMessage: .dummy(id: "scheduled-id", cid: cid, user: .dummy(userId: userId))
        )))

        wait(until: { [self] in
            apiClient.request_endpoint?.path.value == EndpointPath.deleteScheduledMessage(id: "scheduled-id").value
        })
        wait(until: { [self] in !isStored("scheduled-id") })
    }

    func test_scheduler_whenCreated_doesNotWaitForTheDatabase() throws {
        let unblock = database.backgroundReadOnlyContext.blockQueue()
        defer { unblock() }

        try waitFor { done in
            DispatchQueue.global().async { [repository, eventNotificationCenter, database, apiClient] in
                _ = MessageScheduler(
                    scheduledMessagesRepository: repository!,
                    eventNotificationCenter: eventNotificationCenter!,
                    database: database!,
                    apiClient: apiClient!
                )
                done(())
            }
        }
    }

    // MARK: - Helpers

    private func saveOnServer(id: String) throws {
        try database.writeSynchronously { [cid, userId] session in
            try session.saveScheduledMessage(payload: .dummy(id: id, cid: cid!, user: .dummy(userId: userId!)))
        }
    }

    private func deleteResponse(id: String) -> DeleteScheduledMessageResponse {
        DeleteScheduledMessageResponse(scheduledMessage: .dummy(id: id, cid: cid, status: .canceled))
    }

    private func makeScheduler() -> MessageScheduler {
        MessageScheduler(
            scheduledMessagesRepository: repository,
            eventNotificationCenter: eventNotificationCenter,
            database: database,
            apiClient: apiClient
        )
    }

    private func scheduleLocally(id: String, attachments: [AnyAttachmentPayload] = []) throws {
        let content = ScheduledMessageContent(
            text: "Hello",
            attachments: attachments,
            mentionedUserIds: [],
            quotedMessageId: nil,
            parentId: nil,
            showReplyInChannel: false,
            extraData: [:]
        )
        try database.writeSynchronously { [cid] session in
            try session.createNewScheduledMessage(id: id, cid: cid!, content: content, scheduledAt: Date().addingTimeInterval(3600))
        }
    }

    private func isStored(_ id: String) -> Bool {
        (try? database.readSynchronously { $0.scheduledMessage(id: id) != nil }) ?? true
    }

    private func localState(of id: String) -> LocalMessageState? {
        database.viewContext.scheduledMessage(id: id)?.message?.localMessageState
    }

    private func attachmentStates(of id: String) -> [LocalAttachmentState?] {
        database.viewContext.scheduledMessage(id: id)?.message?.attachments.map(\.localState) ?? []
    }

    private func sendResponse(id: String) -> SendMessageResponsePayload {
        SendMessageResponsePayload(
            message: .dummy(cid: cid),
            scheduledMessage: .dummy(id: id, cid: cid, user: .dummy(userId: userId))
        )
    }
}
