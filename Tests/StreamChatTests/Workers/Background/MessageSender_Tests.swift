//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class MessageSender_Tests: XCTestCase {
    var messageRepository: MessageRepository_Mock!
    var webSocketClient: WebSocketClient_Mock!
    var apiClient: APIClient_Spy!
    var database: DatabaseContainer_Spy!
    var eventsNotificationCenter: EventNotificationCenter_Mock!

    var sender: MessageSender!

    var cid: ChannelId!

    override func setUp() {
        super.setUp()

        webSocketClient = WebSocketClient_Mock()
        apiClient = APIClient_Spy()
        database = DatabaseContainer_Spy()
        messageRepository = MessageRepository_Mock(database: database, apiClient: apiClient)
        eventsNotificationCenter = EventNotificationCenter_Mock(database: database)
        sender = MessageSender(
            messageRepository: messageRepository,
            eventsNotificationCenter: eventsNotificationCenter,
            database: database,
            apiClient: apiClient
        )

        cid = .unique

        try! database.createCurrentUser()
        try! database.createChannel(cid: cid)
    }

    override func tearDown() {
        apiClient.cleanUp()
        messageRepository.clear()

        AssertAsync {
            Assert.canBeReleased(&sender)
            Assert.canBeReleased(&webSocketClient)
            Assert.canBeReleased(&messageRepository)
            Assert.canBeReleased(&apiClient)
            Assert.canBeReleased(&eventsNotificationCenter)
            Assert.canBeReleased(&database)
        }

        sender = nil
        webSocketClient = nil
        messageRepository = nil
        apiClient = nil
        eventsNotificationCenter = nil
        database = nil

        super.tearDown()
    }

    func test_senderSendsMessage_withPendingSendLocalState_and_uploadedOrEmptyAttachments() throws {
        let message1Id: MessageId = .unique
        nonisolated(unsafe) var message2Id: MessageId!

        let message = ChatMessage.mock(id: message1Id, cid: cid, text: "Message sent", author: .unique)
        messageRepository.sendMessageResult = .success(message)

        // Create 3 messages in the DB:
        //  - message in .pendingSend without attachments
        //  - message in .pendingSend with attachments
        //  - message without local state
        try database.writeSynchronously { session in
            let message1 = try session.createNewMessage(
                in: self.cid,
                messageId: .unique,
                text: "Message pending send without attachments",
                pinning: nil,
                quotedMessageId: nil,
                isSilent: false,
                isSystem: false,
                skipPush: false,
                skipEnrichUrl: false,
                extraData: [:]
            )
            message1.localMessageState = .pendingSend
            message1.id = message1Id

            let message2 = try session.createNewMessage(
                in: self.cid,
                messageId: .unique,
                text: "Message pending send with attachments",
                pinning: nil,
                quotedMessageId: nil,
                isSilent: false,
                isSystem: false,
                skipPush: false,
                skipEnrichUrl: false,
                attachments: [
                    .mockFile,
                    .mockImage,
                    .mockFile
                ],
                extraData: [:]
            )
            message2.localMessageState = .pendingSend
            message2Id = message2.id

            // Create 3rd message
            try session.createNewMessage(
                in: self.cid,
                messageId: .unique,
                text: "Message without local state",
                pinning: nil,
                quotedMessageId: nil,
                isSilent: false,
                isSystem: false,
                skipPush: false,
                skipEnrichUrl: false,
                attachments: [],
                extraData: [:]
            )
        }

        // Check only the message1 was sent
        AssertAsync {
            Assert.willBeTrue(self.messageRepository.sendMessageIds.contains(where: { $0 == message1Id }))
            Assert.willBeTrue(self.messageRepository.sendMessageIds.count == 1)
        }

        XCTAssertCall("sendMessage(with:completion:)", on: messageRepository, times: 1)

        let message2 = ChatMessage.mock(id: message2Id, cid: cid, text: "Message sent 2", author: .unique)
        messageRepository.sendMessageResult = .success(message2)

        // Simulate all message2 attachments are uploaded.
        try database.writeSynchronously { session in
            let message2 = try XCTUnwrap(session.message(id: message2Id))
            message2.attachments.forEach { $0.localState = .uploaded }
        }

        // Check message2 was sent.
        AssertAsync {
            Assert.willBeTrue(self.messageRepository.sendMessageIds.contains(where: { $0 == message2Id }))
            Assert.willBeTrue(self.messageRepository.sendMessageIds.count == 2)
        }
        XCTAssertCall("sendMessage(with:completion:)", on: messageRepository, times: 2)
    }

    func test_sender_sendsMessage_withUploadedAttachments() throws {
        nonisolated(unsafe) var messageId: MessageId!

        try database.writeSynchronously { session in
            let message = try session.createNewMessage(
                in: self.cid,
                messageId: .unique,
                text: "Message pending send",
                pinning: nil,
                quotedMessageId: nil,
                isSilent: false,
                isSystem: false,
                skipPush: false,
                skipEnrichUrl: false,
                attachments: [
                    .init(payload: TestAttachmentPayload.unique),
                    .init(payload: TestAttachmentPayload.unique)
                ],
                extraData: [:]
            )
            message.localMessageState = .pendingSend
            messageId = message.id
        }

        AssertAsync.willBeTrue(messageRepository.sendMessageIds.contains(where: { $0 == messageId }))
        XCTAssertCall("sendMessage(with:completion:)", on: messageRepository, times: 1)
    }

    func test_sender_sendsMessage_withBothNotUploadableAttachmentAndUploadedAttachments() throws {
        nonisolated(unsafe) var messageId: MessageId!

        try database.writeSynchronously { session in
            let message = try session.createNewMessage(
                in: self.cid,
                messageId: .unique,
                text: "Message pending send",
                pinning: nil,
                quotedMessageId: nil,
                isSilent: false,
                isSystem: false,
                skipPush: false,
                skipEnrichUrl: false,
                attachments: [
                    .mockImage,
                    .init(payload: TestAttachmentPayload.unique)
                ],
                extraData: [:]
            )
            message.localMessageState = .pendingSend
            messageId = message.id
        }

        AssertAsync.staysTrue(messageRepository.sendMessageIds.isEmpty)

        // Simulate attachment seed uploaded
        try database.writeSynchronously { session in
            let message = try XCTUnwrap(session.message(id: messageId))
            message.attachments.forEach {
                guard $0.localURL != nil else { return }
                $0.localState = .uploaded
            }
        }

        AssertAsync.willBeTrue(messageRepository.sendMessageIds.contains(where: { $0 == messageId }))
    }

    func test_senderSendsMessage_inTheOrderTheyWereCreatedLocally() throws {
        nonisolated(unsafe) var message1Id: MessageId!
        nonisolated(unsafe) var message2Id: MessageId!
        nonisolated(unsafe) var message3Id: MessageId!

        // Create 3 messages in the DB, all with `.pendingSend` local state
        try database.writeSynchronously { session in
            let message1 = try session.createNewMessage(
                in: self.cid,
                messageId: .unique,
                text: "Message pending send 1",
                pinning: nil,
                quotedMessageId: nil,
                isSilent: false,
                isSystem: false,
                skipPush: false,
                skipEnrichUrl: false,
                extraData: [:]
            )
            message1.localMessageState = .pendingSend
            message1Id = message1.id

            let message2 = try session.createNewMessage(
                in: self.cid,
                messageId: .unique,
                text: "Message pending send 2",
                pinning: nil,
                quotedMessageId: nil,
                isSilent: false,
                isSystem: false,
                skipPush: false,
                skipEnrichUrl: false,
                extraData: [:]
            )
            message2.localMessageState = .pendingSend
            message2Id = message2.id

            let message3 = try session.createNewMessage(
                in: self.cid,
                messageId: .unique,
                text: "Message pending send 3",
                pinning: nil,
                quotedMessageId: nil,
                isSilent: false,
                isSystem: false,
                skipPush: false,
                skipEnrichUrl: false,
                extraData: [:]
            )
            message3.localMessageState = .pendingSend
            message3Id = message3.id
        }

        // Check the 1st call
        AssertAsync.willBeEqual(messageRepository.sendMessageCalls.first?.key, message1Id)

        let m1 = ChatMessage.mock(id: message1Id, cid: cid, text: "Message sent", author: .unique)
        let callback1 = messageRepository.sendMessageCalls.first?.value
        messageRepository.sendMessageCalls = [:]
        callback1?(.success(m1))

        // Check the 2nd call
        AssertAsync.willBeEqual(messageRepository.sendMessageCalls.first?.key, message2Id)

        // Simulate the second call response
        let m2 = ChatMessage.mock(id: message2Id, cid: cid, text: "Message sent", author: .unique)
        let callback2 = messageRepository.sendMessageCalls.first?.value
        messageRepository.sendMessageCalls = [:]
        callback2?(.success(m2))

        // Check the 3rd API call
        AssertAsync.willBeEqual(messageRepository.sendMessageCalls.first?.key, message3Id)
    }

    func test_senderSendsMessages_forMultipleChannelsInParalel_butStillInTheCorrectOrder() throws {
        let cidA = cid!
        let cidB = ChannelId.unique
        try database.createChannel(cid: cidB)

        nonisolated(unsafe) var channelA_message1: MessageId!
        nonisolated(unsafe) var channelA_message2: MessageId!

        nonisolated(unsafe) var channelB_message1: MessageId!
        nonisolated(unsafe) var channelB_message2: MessageId!

        // Create 2 new messages in two channel the DB
        try database.writeSynchronously { session in
            let messageA1 = try session.createNewMessage(
                in: cidA,
                messageId: .unique,
                text: "Channel A message 1",
                pinning: nil,
                quotedMessageId: nil,
                isSilent: false,
                isSystem: false,
                skipPush: false,
                skipEnrichUrl: false,
                extraData: [:]
            )
            messageA1.localMessageState = .pendingSend
            channelA_message1 = messageA1.id

            let messageA2 = try session.createNewMessage(
                in: cidA,
                messageId: .unique,
                text: "Channel A message 2",
                pinning: nil,
                quotedMessageId: nil,
                isSilent: false,
                isSystem: false,
                skipPush: false,
                skipEnrichUrl: false,
                extraData: [:]
            )
            messageA2.localMessageState = .pendingSend
            channelA_message2 = messageA2.id

            let messageB1 = try session.createNewMessage(
                in: cidB,
                messageId: .unique,
                text: "Channel B message 1",
                pinning: nil,
                quotedMessageId: nil,
                isSilent: false,
                isSystem: false,
                skipPush: false,
                skipEnrichUrl: false,
                extraData: [:]
            )
            messageB1.localMessageState = .pendingSend
            channelB_message1 = messageB1.id

            let messageB2 = try session.createNewMessage(
                in: cidB,
                messageId: .unique,
                text: "Channel B message 2",
                pinning: nil,
                quotedMessageId: nil,
                isSilent: false,
                isSystem: false,
                skipPush: false,
                skipEnrichUrl: false,
                extraData: [:]
            )
            messageB2.localMessageState = .pendingSend
            channelB_message2 = messageB2.id
        }

        // Wait for 2 repository calls to be made
        AssertAsync.willBeEqual(messageRepository.sendMessageCalls.count, 2)
        XCTAssertTrue(messageRepository.sendMessageCalls.keys.contains(channelA_message1))
        XCTAssertTrue(messageRepository.sendMessageCalls.keys.contains(channelB_message1))

        // Simulate successful responses for both calls
        messageRepository.sendMessageCalls.forEach {
            let message = ChatMessage.mock(id: $0.key, cid: cid, text: "Message sent", author: .unique)
            $0.value(.success(message))
        }

        // Wait for 2 more repository calls to be made
        AssertAsync.willBeEqual(messageRepository.sendMessageCalls.count, 4)
        XCTAssertTrue(messageRepository.sendMessageCalls.keys.contains(channelA_message2))
        XCTAssertTrue(messageRepository.sendMessageCalls.keys.contains(channelB_message2))

        // Check the repository calls are for the second messages from both channels
        messageRepository.sendMessageCalls.forEach {
            let message = ChatMessage.mock(id: $0.key, cid: cid, text: "Message sent", author: .unique)
            $0.value(.success(message))
        }
    }

    func test_sender_sendsMessage_whenError_sendsEvent() throws {
        nonisolated(unsafe) var messageId: MessageId!

        struct MockError: Error {}
        messageRepository.sendMessageResult = .failure(.failedToSendMessage(MockError()))

        try database.writeSynchronously { session in
            let message = try session.createNewMessage(
                in: self.cid,
                messageId: .unique,
                text: "Message pending send",
                pinning: nil,
                quotedMessageId: nil,
                isSilent: false,
                isSystem: false,
                skipPush: false,
                skipEnrichUrl: false,
                attachments: [
                    .init(payload: TestAttachmentPayload.unique),
                    .init(payload: TestAttachmentPayload.unique)
                ],
                extraData: [:]
            )
            message.localMessageState = .pendingSend
            messageId = message.id
        }

        AssertAsync.willBeTrue(messageRepository.sendMessageIds.contains(where: { $0 == messageId }))
        AssertAsync.willBeTrue(eventsNotificationCenter.mock_processCalledWithEvents.first is NewMessageErrorEvent)
        XCTAssertCall("sendMessage(with:completion:)", on: messageRepository, times: 1)
    }
    
    func test_senderSendsMessages_forwardsPendingMessagesToOfflineHandlingOnConnectionError() throws {
        // Sender with non-mock message repository
        let nonMockMessageRepository = MessageRepository(database: database, apiClient: apiClient)
        sender = MessageSender(
            messageRepository: nonMockMessageRepository,
            eventsNotificationCenter: eventsNotificationCenter,
            database: database,
            apiClient: apiClient
        )
        var queueOfflineRequestCounter = 0
        let offlineQueuingExpectation = XCTestExpectation(description: "2, 3, 4, 5 queued")
        apiClient.queueOfflineRequest = { _ in
            queueOfflineRequestCounter += 1
            guard queueOfflineRequestCounter == 4 else { return }
            offlineQueuingExpectation.fulfill()
        }
        
        // At the end of test all 5 are expected to finish successfully
        let messageIds = (1...5).map { "\($0)" }
        
        try database.writeSynchronously { session in
            for id in messageIds {
                try self.createMessage(id: id, in: session)
            }
        }
        
        // First: success
        apiClient.waitForRequest()
        try resumeAPIRequestAndWaitForLocalStateChange(messageId: "1", success: true)
        
        // Second: connection error
        apiClient.waitForRequest()
        try resumeAPIRequestAndWaitForLocalStateChange(messageId: "2", success: false)
        
        // We use mocked API client which does not do the automatic forwarding, therefore we simulate it here
        apiClient.queueOfflineRequest?(DataEndpoint(path: .sendMessage(type: cid.type.rawValue, id: cid.id), method: .post))
        
        // Since connection error was received, all the remaining queued messages are sent directly to offline repository
        wait(for: [offlineQueuingExpectation], timeout: defaultTimeout)
        
        // Verify states (one successful, others failing)
        try database.readSynchronously { session in
            let localMessageStates = messageIds.map { session.message(id: $0)?.localMessageState }
            let expected: [LocalMessageState?] = [nil, .sendingFailed, .sendingFailed, .sendingFailed, .sendingFailed]
            XCTAssertEqual(expected, localMessageStates)
        }
        
        // Offline repository is now responsible of sending the requests
    }

    func test_sender_whenSendRequestIsFlushedInRecoveryMode_sendsNextMessagesInChannel() throws {
        let encoder = RequestEncoder_Spy(baseURL: .unique(), apiKey: .init(.unique))
        let decoder = RequestDecoder_Spy()
        let listeningAPIClient = RequestListeningAPIClient(
            sessionConfiguration: .ephemeral,
            requestEncoder: encoder,
            requestDecoder: decoder,
            attachmentDownloader: AttachmentDownloader_Spy(),
            cdnStorage: CDNStorage_Spy()
        )
        sender = MessageSender(
            messageRepository: MessageRepository(database: database, apiClient: listeningAPIClient),
            eventsNotificationCenter: eventsNotificationCenter,
            database: database,
            apiClient: listeningAPIClient
        )
        let cidB = ChannelId.unique
        try database.createChannel(cid: cidB)

        // Channel A's first message is sent while the API client is in recovery mode
        listeningAPIClient.enterRecoveryMode()
        try database.writeSynchronously { session in
            try self.createMessage(id: "A1", in: session)
        }
        wait(for: [listeningAPIClient.requestExpectation], timeout: defaultTimeout)

        // A1's flushed request is queued offline first. A2's offline retry is queued after both local states are written.
        let channelARequestsAreQueuedOffline = expectation(description: "Channel A requests are queued offline")
        channelARequestsAreQueuedOffline.expectedFulfillmentCount = 2
        listeningAPIClient.queueOfflineRequest = { _ in
            channelARequestsAreQueuedOffline.fulfill()
        }

        // ChatClient.disconnect flushes the queue before the recovery ends
        listeningAPIClient.flushRequestsQueue()
        listeningAPIClient.exitRecoveryMode()

        decoder.decodeRequestResponse = .success(
            SendMessageResponsePayload.dummy(message: .dummy(messageId: "B1", text: "processed", cid: cidB))
        )
        let channelBPath = EndpointPath.sendMessage(type: cidB.type.rawValue, id: cidB.id).value
        let channelBIsSent = expectation(description: "Channel B sends B1")
        encoder.onEncodeRequestCall = { [weak encoder] in
            if encoder?.encodeRequest_endpoints.contains(where: { $0.path.value == channelBPath }) == true {
                channelBIsSent.fulfill()
            }
        }
        try database.writeSynchronously { session in
            try self.createMessage(id: "A2", in: session)
            let messageB1 = try session.createNewMessage(
                in: cidB,
                messageId: "B1",
                text: "B1",
                pinning: nil,
                quotedMessageId: nil,
                isSystem: false,
                skipPush: false,
                skipEnrichUrl: false
            )
            messageB1.localMessageState = .pendingSend
        }

        wait(for: [channelBIsSent, channelARequestsAreQueuedOffline], timeout: defaultTimeout)

        XCTAssertTrue(
            localState(of: "A1", matches: { $0 != .sending }),
            "A1 stays `sending`: its flushed request never calls the completion"
        )
        XCTAssertTrue(
            localState(of: "A2", matches: { $0 != .pendingSend }),
            "A2 stays `pendingSend`: channel A's queue waits for A1's completion"
        )
    }

    // MARK: - Life cycle tests

    func test_sender_doesNotRetainItself() throws {
        let messageId: MessageId = .unique

        // Create a message with pending state
        try database.createMessage(id: messageId, cid: cid, text: "Message pending send", localState: .pendingSend)

        // Wait for the repository call
        AssertAsync.willBeTrue(messageRepository.sendMessageCalls.count == 1)

        // Assert sender can be released even though network response hasn't come yet
        AssertAsync.canBeReleased(&sender)
    }

    func test_sender_whenCreated_doesNotWaitForTheDatabase() throws {
        let unblock = database.backgroundReadOnlyContext.blockQueue()
        defer { unblock() }

        try waitFor { done in
            DispatchQueue.global().async { [messageRepository, eventsNotificationCenter, database, apiClient] in
                _ = MessageSender(
                    messageRepository: messageRepository!,
                    eventsNotificationCenter: eventsNotificationCenter!,
                    database: database!,
                    apiClient: apiClient!
                )
                done(())
            }
        }
    }

    func test_senderSendsMessage_whenPendingMessageExistsBeforeSenderIsCreated() throws {
        let messageId: MessageId = .unique
        sender = nil

        try database.createMessage(id: messageId, cid: cid, text: "Message pending send", localState: .pendingSend)

        sender = MessageSender(
            messageRepository: messageRepository,
            eventsNotificationCenter: eventsNotificationCenter,
            database: database,
            apiClient: apiClient
        )

        AssertAsync.willBeTrue(messageRepository.sendMessageCalls.keys.contains(messageId))
    }

    // MARK: Rescue messages

    func test_sender_startsMessagesRescueOnInit() throws {
        // Given
        let channelId = ChannelId.unique
        let messageId = MessageId.unique

        try database.writeSynchronously { session in
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: channelId)))
            let message = try session.saveMessage(
                payload: .dummy(messageId: messageId, cid: channelId),
                syncOwnReactions: false,
                cache: nil
            )
            message.localMessageState = .sending
        }

        let initialMessages = MessageDTO.loadSendingMessages(context: database.viewContext)
        XCTAssertEqual(initialMessages.count, 1)
        XCTAssertEqual(initialMessages.first?.id, messageId)
        XCTAssertEqual(initialMessages.first?.localMessageState, .sending)

        // When
        let sessionMock = DatabaseSessionRescueListener(underlyingSession: database.writableContext)
        let mockDatabase = DatabaseContainer_Spy(sessionMock: sessionMock)
        sender = .init(
            messageRepository: messageRepository,
            eventsNotificationCenter: EventNotificationCenter_Mock(database: mockDatabase),
            database: mockDatabase,
            apiClient: apiClient
        )

        // Then
        wait(for: [sessionMock.rescueMessagesExpectation], timeout: defaultTimeout)
    }
    
    // MARK: -
    
    @discardableResult func createMessage(id: MessageId, in session: DatabaseSession) throws -> MessageId {
        let dto = try session.createNewMessage(
            in: cid,
            messageId: id,
            text: "\(id)",
            pinning: nil,
            quotedMessageId: nil,
            isSystem: false,
            skipPush: false,
            skipEnrichUrl: false
        )
        dto.localMessageState = .pendingSend
        return dto.id
    }
    
    private func resumeAPIRequestAndWaitForLocalStateChange(messageId: MessageId, success: Bool) throws {
        let localStateExpectation = XCTestExpectation(description: "\(messageId) - local state change")
        database.didWrite = {
            // Extra delay for allowing MessageSender to run the MessageRepository's completion
            DispatchQueue.main.async {
                localStateExpectation.fulfill()
            }
        }
        if success {
            apiClient.test_simulateResponse(.success(SendMessageResponsePayload.dummy(message: .dummy(messageId: messageId, text: "processed", cid: cid))))
        } else {
            apiClient.test_simulateResponse(Result<SendMessageResponsePayload, Error>.failure(NSError(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost)))
        }
        wait(for: [localStateExpectation], timeout: defaultTimeout)
    }

    private func localState(of messageId: MessageId, matches isMatch: @escaping @Sendable (LocalMessageState?) -> Bool) -> Bool {
        let matches = try? database.readSynchronously { session in
            session.message(id: messageId).map { isMatch($0.localMessageState) }
        }
        return matches == true
    }
}

private class DatabaseSessionRescueListener: DatabaseSession_Mock {
    let rescueMessagesExpectation = XCTestExpectation(description: "rescue messages")

    override func rescueMessagesStuckInSending() {
        rescueMessagesExpectation.fulfill()
    }
}

private final class RequestListeningAPIClient: APIClient, @unchecked Sendable {
    let requestExpectation: XCTestExpectation = {
        let expectation = XCTestExpectation(description: "API request")
        expectation.assertForOverFulfill = false
        return expectation
    }()

    override func request<Response: Decodable & Sendable>(
        endpoint: Endpoint<Response>,
        completion: @escaping @Sendable (Result<Response, Error>) -> Void
    ) {
        super.request(endpoint: endpoint, completion: completion)
        requestExpectation.fulfill()
    }
}
