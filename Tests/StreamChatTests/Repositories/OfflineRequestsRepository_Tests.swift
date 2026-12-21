//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import CoreData
@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class OfflineRequestsRepository_Tests: XCTestCase {
    var messageRepository: MessageRepository_Mock!
    var repository: OfflineRequestsRepository!
    var database: DatabaseContainer_Spy!
    var apiClient: APIClient_Spy!

    override func setUp() {
        let client = ChatClient.mock
        database = client.mockDatabaseContainer
        apiClient = client.mockAPIClient
        messageRepository = MessageRepository_Mock(database: database, apiClient: apiClient)
        repository = OfflineRequestsRepository(
            messageRepository: messageRepository,
            database: database,
            apiClient: apiClient,
            maxHoursThreshold: 12
        )
    }

    override func tearDown() {
        super.tearDown()
        messageRepository.clear()
        messageRepository = nil
        repository = nil
        database = nil
        apiClient.cleanUp()
        apiClient = nil
    }

    // MARK: - Run queued requests

    func test_runQueuedRequestsWithoutPendingRequests() {
        let expectation = self.expectation(description: "Running completes")
        repository.runQueuedRequests {
            expectation.fulfill()
        }
        waitForExpectations(timeout: defaultTimeout, handler: nil)

        // No calls should be performed when there are no queued requests
        XCTAssertEqual(apiClient.recoveryRequest_allRecordedCalls.count, 0)
    }

    func test_runQueuedRequestsWithPendingRequests() throws {
        // We add one request to the queue
        try createSendMessageRequests(count: 1)

        let expectation = self.expectation(description: "Running completes")
        repository.runQueuedRequests {
            expectation.fulfill()
        }

        AssertAsync.willBeTrue(apiClient.recoveryRequest_endpoint != nil)
        apiClient.test_simulateRecoveryResponse(.success(Data()))

        waitForExpectations(timeout: defaultTimeout, handler: nil)

        // One call should be performed
        XCTAssertEqual(apiClient.recoveryRequest_allRecordedCalls.count, 1)

        // Upon completing, the request should be removed from the queue
        let pendingRequests = QueuedRequestDTO.loadAllPendingRequests(context: database.viewContext)
        XCTAssertEqual(pendingRequests.count, 0)
    }

    func test_runQueuedRequestsWithPendingRequests_getOrCreateChannel() throws {
        // We add one .getOrCreateChannel request to the queue. This is NOT a supported offline action anymore.
        try createRequest(id: .unique, path: .getOrCreateChannel(type: "messaging", id: .unique))

        let expectation = self.expectation(description: "Running completes")
        repository.runQueuedRequests {
            expectation.fulfill()
        }

        // We reset the counter to properly assert later
        database.writeSessionCounter = 0
        waitForExpectations(timeout: defaultTimeout, handler: nil)

        // No actions should be taken for a request that is not supported offline
        XCTAssertEqual(apiClient.recoveryRequest_allRecordedCalls.count, 0)
        let pendingRequests = QueuedRequestDTO.loadAllPendingRequests(context: database.viewContext)
        XCTAssertEqual(pendingRequests.count, 0)
        // 1 to remove the request from the queue
        XCTAssertEqual(database.writeSessionCounter, 1)
    }

    func test_runQueuedRequestsWithPendingRequests_sendMessage() throws {
        // We add one .sendMessage request to the queue
        try createRequest(id: .unique, path: .sendMessage(type: ChannelType.messaging.rawValue, id: .unique))

        let expectation = self.expectation(description: "Running completes")
        repository.runQueuedRequests {
            expectation.fulfill()
        }

        // We reset the counter to properly assert later
        database.writeSessionCounter = 0
        AssertAsync.willBeTrue(apiClient.recoveryRequest_endpoint != nil)

        let jsonData = XCTestCase.mockData(fromJSONFile: "Message")
        apiClient.test_simulateRecoveryResponse(.success(jsonData))

        waitForExpectations(timeout: defaultTimeout, handler: nil)

        XCTAssertEqual(apiClient.recoveryRequest_allRecordedCalls.count, 1)
        let pendingRequests = QueuedRequestDTO.loadAllPendingRequests(context: database.viewContext)
        XCTAssertEqual(pendingRequests.count, 0)

        // 1 to remove the request from the queue
        XCTAssertEqual(database.writeSessionCounter, 1)
        XCTAssertCall("saveSuccessfullySentMessage(message:completion:)", on: messageRepository, times: 1)
    }

    func test_runQueuedRequestsWithPendingRequests_editMessage() throws {
        // We add one .updateMessage request to the queue
        try createRequest(id: .unique, path: .updateMessage(id: .unique))

        let expectation = self.expectation(description: "Running completes")
        repository.runQueuedRequests {
            expectation.fulfill()
        }

        // We reset the counter to properly assert later
        database.writeSessionCounter = 0
        AssertAsync.willBeTrue(apiClient.recoveryRequest_endpoint != nil)

        apiClient.test_simulateRecoveryResponse(.success(Data()))

        waitForExpectations(timeout: defaultTimeout, handler: nil)

        XCTAssertEqual(apiClient.recoveryRequest_allRecordedCalls.count, 1)
        let pendingRequests = QueuedRequestDTO.loadAllPendingRequests(context: database.viewContext)
        XCTAssertEqual(pendingRequests.count, 0)

        // 1 to remove the request from the queue
        XCTAssertEqual(database.writeSessionCounter, 1)
        XCTAssertCall("saveSuccessfullyEditedMessage(for:completion:)", on: messageRepository, times: 1)
    }

    func test_runQueuedRequestsWithPendingRequests_updateMessagePartial() throws {
        // We add one .updateMessagePartial request to the queue
        try createRequest(id: .unique, path: .updateMessagePartial(id: .unique))

        let expectation = self.expectation(description: "Running completes")
        repository.runQueuedRequests {
            expectation.fulfill()
        }

        // We reset the counter to properly assert later
        database.writeSessionCounter = 0
        AssertAsync.willBeTrue(apiClient.recoveryRequest_endpoint != nil)

        apiClient.test_simulateRecoveryResponse(.success(Data()))

        waitForExpectations(timeout: defaultTimeout, handler: nil)

        XCTAssertEqual(apiClient.recoveryRequest_allRecordedCalls.count, 1)
        let pendingRequests = QueuedRequestDTO.loadAllPendingRequests(context: database.viewContext)
        XCTAssertEqual(pendingRequests.count, 0)

        // 1 to remove the request from the queue
        XCTAssertEqual(database.writeSessionCounter, 1)
        XCTAssertCall("saveSuccessfullyEditedMessage(for:completion:)", on: messageRepository, times: 1)
    }

    func test_runQueuedRequestsWithPendingRequests_deleteMessage() throws {
        // We add one .deleteMessage request to the queue
        try createRequest(id: .unique, path: .deleteMessage(id: .unique), method: .delete)

        let expectation = self.expectation(description: "Running completes")
        repository.runQueuedRequests {
            expectation.fulfill()
        }

        // We reset the counter to properly assert later
        database.writeSessionCounter = 0
        AssertAsync.willBeTrue(apiClient.recoveryRequest_endpoint != nil)

        let jsonData = XCTestCase.mockData(fromJSONFile: "Message")
        apiClient.test_simulateRecoveryResponse(.success(jsonData))

        waitForExpectations(timeout: defaultTimeout, handler: nil)

        XCTAssertEqual(apiClient.recoveryRequest_allRecordedCalls.count, 1)
        let pendingRequests = QueuedRequestDTO.loadAllPendingRequests(context: database.viewContext)
        XCTAssertEqual(pendingRequests.count, 0)

        // 1 to remove the request from the queue
        XCTAssertEqual(database.writeSessionCounter, 1)
        XCTAssertCall("saveSuccessfullyDeletedMessage(message:completion:)", on: messageRepository, times: 1)
    }

    func test_runQueuedRequestsWithManyPendingRequests() throws {
        // We put 5 .sendMessage requests in the queue
        let count = 5
        try createSendMessageRequests(count: count)

        let expectation = self.expectation(description: "Running completes")
        repository.runQueuedRequests {
            expectation.fulfill()
        }

        apiClient.waitForRecoveryRequest()

        XCTAssertEqual(apiClient.recoveryRequest_allRecordedCalls.count, 5)
        // We make all the requests succeed
        apiClient.recoveryRequest_allRecordedCalls.forEach { _, completion in
            let completion = completion as? ((Result<Data, Error>) -> Void)
            completion?(.success(Data()))
        }

        waitForExpectations(timeout: defaultTimeout, handler: nil)

        // Queued requests should be removed once completed
        let pendingRequests = QueuedRequestDTO.loadAllPendingRequests(context: database.viewContext)
        XCTAssertEqual(pendingRequests.count, 0)
    }

    func test_runQueuedRequestsWithManyPendingRequestsOneNetworkFailureShouldBeKept() throws {
        // We put 5 .sendMessage requests in the queue
        let count = 5
        try createSendMessageRequests(count: count)

        let expectation = self.expectation(description: "Running completes")
        repository.runQueuedRequests {
            expectation.fulfill()
        }

        apiClient.waitForRecoveryRequest()

        XCTAssertEqual(apiClient.recoveryRequest_allRecordedCalls.count, 5)

        // We make all the requests succeed but 1, which receives a Connection Error
        apiClient.recoveryRequest_allRecordedCalls.forEach { endpoint, completion in
            let completion = completion as? ((Result<Data, Error>) -> Void)
            if case let .sendMessage(_, id) = endpoint.path, id == "request2" {
                completion?(.failure(ClientError.ConnectionError()))
            } else {
                completion?(.success(Data()))
            }
        }

        waitForExpectations(timeout: defaultTimeout, handler: nil)

        // Queued requests with ConnectionError should be kept
        let pendingRequests = QueuedRequestDTO.loadAllPendingRequests(context: database.viewContext)
        XCTAssertEqual(pendingRequests.count, 1)
    }

    func test_runQueuedRequestsWhichFailShouldBeRemoved() throws {
        // We put 5 .sendMessage requests in the queue
        let count = 5
        try createSendMessageRequests(count: count)

        let expectation = self.expectation(description: "Running completes")
        repository.runQueuedRequests {
            expectation.fulfill()
        }

        apiClient.waitForRecoveryRequest()

        XCTAssertEqual(apiClient.recoveryRequest_allRecordedCalls.count, 5)

        // We make all the requests succeed but 1, which receives a random error
        apiClient.recoveryRequest_allRecordedCalls.forEach { endpoint, completion in
            let completion = completion as? ((Result<Data, Error>) -> Void)
            if case let .sendMessage(_, id) = endpoint.path, id == "request2" {
                completion?(.failure(NSError(domain: "whatever", code: 1, userInfo: nil)))
            } else {
                completion?(.success(Data()))
            }
        }

        waitForExpectations(timeout: defaultTimeout, handler: nil)

        // Queued requests should be removed when result is either success or an error that is not connection related
        let pendingRequests = QueuedRequestDTO.loadAllPendingRequests(context: database.viewContext)
        XCTAssertEqual(pendingRequests.count, 0)
    }
    
    func test_runQueuedRequests_whenEditIsRefusedForEditWindow_discardsLocalEdit() throws {
        try createRequest(id: .unique, path: .updateMessage(id: .unique))

        runQueuedRequestRefusedForMessageWindow()

        XCTAssertCall("getMessage(messageId:discardingLocalChanges:completion:)", on: messageRepository, times: 1)
    }

    func test_runQueuedRequests_whenDeleteIsRefusedForDeleteWindow_discardsLocalDelete() throws {
        let messageId = MessageId.unique
        try database.createMessage(id: messageId, localState: .deletingFailed)
        try database.writeSynchronously { session in
            session.message(id: messageId)?.isHardDeleted = true
        }
        try createRequest(id: .unique, path: .deleteMessage(id: messageId), method: .delete)

        runQueuedRequestRefusedForMessageWindow()

        XCTAssertNotCall("getMessage(messageId:discardingLocalChanges:completion:)", on: messageRepository)
        let (localState, isHardDeleted, queuedRequestCount) = try database.readSynchronously { session in
            let messageDTO = try XCTUnwrap(session.message(id: messageId))
            return (messageDTO.localMessageState, messageDTO.isHardDeleted, session.allQueuedRequests().count)
        }
        XCTAssertNil(localState)
        XCTAssertFalse(isHardDeleted)
        XCTAssertEqual(queuedRequestCount, 0)
    }

    private func runQueuedRequestRefusedForMessageWindow() {
        let finished = expectation(description: "Running completes")
        repository.runQueuedRequests {
            finished.fulfill()
        }
        apiClient.waitForRecoveryRequest()
        let refusal = ClientError(with: APIError(code: 142, message: .unique, statusCode: 403))
        apiClient.test_simulateRecoveryResponse(Result<Data, Error>.failure(refusal))
        wait(for: [finished], timeout: defaultTimeout)
    }

    func test_runQueuedRequestsSkipOldOnes() throws {
        // We put 3 .sendMessage requests in the queue, 20 hours old.
        let count = 3
        let date = Date(timeIntervalSinceNow: -3600 * 20)
        try createSendMessageRequests(count: count, date: date)

        let expectation = self.expectation(description: "Running completes")
        repository.runQueuedRequests {
            expectation.fulfill()
        }

        waitForExpectations(timeout: defaultTimeout, handler: nil)

        XCTAssertEqual(apiClient.recoveryRequest_allRecordedCalls.count, 0)

        // Queued requests should be deleted.
        let pendingRequests = QueuedRequestDTO.loadAllPendingRequests(context: database.viewContext)
        XCTAssertEqual(pendingRequests.count, 0)
    }
    
    func test_runQueuedRequestsMixOldAndNew() throws {
        // We put 3 .sendMessage requests in the queue, 20 hours old.
        let count = 3
        let date = Date(timeIntervalSinceNow: -3600 * 20)
        try createSendMessageRequests(count: count, date: date)
        
        // Create one recent.
        let id = "request\(count)"
        try createRequest(
            id: id,
            path: .sendMessage(type: ChannelType.messaging.rawValue, id: id),
            body: ["some\(id)": 123],
            date: Date()
        )

        let expectation = self.expectation(description: "Running completes")
        repository.runQueuedRequests {
            expectation.fulfill()
        }
        
        apiClient.waitForRecoveryRequest()
        
        XCTAssertEqual(apiClient.recoveryRequest_allRecordedCalls.count, 1)
        
        apiClient.recoveryRequest_allRecordedCalls.forEach { _, completion in
            let completion = completion as? ((Result<Data, Error>) -> Void)
            completion?(.success(Data()))
        }

        waitForExpectations(timeout: defaultTimeout, handler: nil)

        // Queued requests should be deleted.
        let pendingRequests = QueuedRequestDTO.loadAllPendingRequests(context: database.viewContext)
        XCTAssertEqual(pendingRequests.count, 0)
    }

    private func createSendMessageRequests(count: Int, date: Date = Date().addingTimeInterval(-3600)) throws {
        try (1...count).forEach {
            try createSendMessageRequest(
                requestIdNumber: $0,
                messageIdNumber: $0,
                date: date.addingTimeInterval(TimeInterval($0))
            )
        }

        let allRequests = QueuedRequestDTO.loadAllPendingRequests(context: database.viewContext)
        XCTAssertEqual(allRequests.count, count)
    }
    
    private func createSendMessageRequest(requestIdNumber: Int, messageIdNumber: Int, date: Date) throws {
        let id = "request\(requestIdNumber)"
        let messageId = "message\(messageIdNumber)"
        let requestBody = MessageRequest(
            id: messageId,
            text: .unique
        )
        let endpoint: Endpoint<SendMessageResponsePayload> = .sendMessage(
            type: ChannelType.messaging.rawValue,
            id: id,
            sendMessageRequest: SendMessageRequest(
                message: requestBody,
                skipEnrichUrl: false,
                skipPush: false
            )
        )
        let endpointData: Data = try JSONEncoder.stream.encode(endpoint.withDataResponse)
        try database.writeSynchronously { _ in
            QueuedRequestDTO.createRequest(id: id, date: date, endpoint: endpointData, context: self.database.writableContext)
        }
    }

    private func createRequest(id: String, path: EndpointPath, method: EndpointMethod = .post, body: Encodable? = nil, date: Date = Date()) throws {
        let endpoint = Endpoint<EmptyResponse>(
            path: path,
            method: method,
            queryItems: nil,
            requiresConnectionId: true,
            requiresToken: false,
            body: body
        )
        let endpointData: Data = try JSONEncoder.stream.encode(endpoint)
        try database.writeSynchronously { _ in
            QueuedRequestDTO.createRequest(id: id, date: date, endpoint: endpointData, context: self.database.writableContext)
        }
    }

    // MARK: - Queue requests

    func test_queueOfflineRequestNotWanted() {
        let endpoint = DataEndpoint(
            path: .sendEvent(type: "messaging", id: "id"),
            method: .post,
            queryItems: nil,
            requiresConnectionId: true,
            requiresToken: true,
            body: nil
        )

        let expectation = self.expectation(description: "Queuing completes")
        repository.queueOfflineRequest(endpoint: endpoint) {
            expectation.fulfill()
        }
        waitForExpectations(timeout: defaultTimeout, handler: nil)
        XCTAssertNotCall("write(_:completion:)", on: database)
    }

    func test_queueOfflineRequestWanted() {
        let endpoint = DataEndpoint(
            path: .sendMessage(type: ChannelType.messaging.rawValue, id: .unique),
            method: .post,
            queryItems: nil,
            requiresConnectionId: true,
            requiresToken: true,
            body: nil
        )

        let expectation = self.expectation(description: "Queuing completes")
        repository.queueOfflineRequest(endpoint: endpoint) {
            expectation.fulfill()
        }
        waitForExpectations(timeout: defaultTimeout, handler: nil)
        XCTAssertCall("write(_:completion:)", on: database, times: 1)
    }

    func test_queueOfflineRequest_whenThereIsCurrentUser_queuesRequest() throws {
        try database.createCurrentUser()
        let endpoint = DataEndpoint(
            path: .sendMessage(type: ChannelType.messaging.rawValue, id: .unique),
            method: .post,
            queryItems: nil,
            requiresConnectionId: true,
            requiresToken: true,
            body: nil
        )

        let expectation = self.expectation(description: "Queuing completes")
        repository.queueOfflineRequest(endpoint: endpoint) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: defaultTimeout)

        let queuedRequestCount = try database.readSynchronously { session in
            QueuedRequestDTO.loadAllPendingRequests(context: session as! NSManagedObjectContext).count
        }
        XCTAssertEqual(queuedRequestCount, 1)
    }

    func test_queueOfflineRequest_whenThereIsNoCurrentUser_doesNotQueueRequest() throws {
        let endpoint = DataEndpoint(
            path: .sendMessage(type: ChannelType.messaging.rawValue, id: .unique),
            method: .post,
            queryItems: nil,
            requiresConnectionId: true,
            requiresToken: true,
            body: nil
        )

        let expectation = self.expectation(description: "Queuing completes")
        repository.queueOfflineRequest(endpoint: endpoint) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: defaultTimeout)

        let queuedRequestCount = try database.readSynchronously { session in
            QueuedRequestDTO.loadAllPendingRequests(context: session as! NSManagedObjectContext).count
        }
        XCTAssertEqual(queuedRequestCount, 0)
    }
    
    func test_queueOfflineRequestsMultipleTimesThenDuplicateSendMessageRequestsAreCoalesced() throws {
        try createSendMessageRequests(count: 5) // 1...5
        // Duplicate second and forth
        try createSendMessageRequest(requestIdNumber: 6, messageIdNumber: 2, date: Date())
        try createSendMessageRequest(requestIdNumber: 7, messageIdNumber: 4, date: Date())
        
        // 5 successful responses, 2 should never end up here because these should be coalesced
        for _ in 0..<5 {
            apiClient.test_mockRecoveryResponseResult(Result<Data, Error>.success(Data()))
        }
        
        let expectation = XCTestExpectation(description: "Run")
        repository.runQueuedRequests {
            expectation.fulfill()
        }
        
        // When failure happens then request merging did not work
        wait(for: [expectation], timeout: defaultTimeout)
        
        // Validate that all the requests are cleaned up
        try database.readSynchronously { session in
            let requests = session.allQueuedRequests()
            XCTAssertEqual(0, requests.count)
        }
    }
}
