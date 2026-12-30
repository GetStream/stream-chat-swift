//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import CoreData
@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class ChannelController_Tests: XCTestCase {
    fileprivate var env: TestEnvironment!

    var client: ChatClient_Mock!

    var channelId: ChannelId!

    var controller: ChatChannelController!

    override func setUp() {
        super.setUp()

        setUp(with: ChatClient_Mock.defaultMockedConfig)
    }
    
    func setUp(with config: ChatClientConfig) {
        env = TestEnvironment()
        client = ChatClient.mock(config: config)
        channelId = ChannelId.unique
        controller = .init(channelQuery: .init(cid: channelId), channelListQuery: nil, client: client, environment: env.environment)
    }

    override func tearDown() {
        client?.cleanUp()
        env?.channelUpdater?.cleanUp()
        env?.memberUpdater?.cleanUp()
        env?.eventSender?.cleanUp()
        env = nil

        AssertAsync {
            Assert.canBeReleased(&controller)
            Assert.canBeReleased(&client)
            Assert.canBeReleased(&env)
        }

        channelId = nil

        super.tearDown()
    }

    // MARK: - Init tests

    func test_init_assignsValuesCorrectly() {
        let channelQuery = ChannelQuery(cid: channelId)
        let channelListQuery = ChannelListQuery(filter: .containMembers(userIds: [.unique]))

        let controller = ChatChannelController(
            channelQuery: channelQuery,
            channelListQuery: channelListQuery,
            client: client
        )

        XCTAssertEqual(controller.channelQuery.cid, channelId)
        XCTAssertEqual(controller.channelListQuery, channelListQuery)
        XCTAssert(controller.client === client)
    }

    // MARK: - Channel

    func test_channel_accessible_initially() throws {
        let payload = dummyPayload(with: channelId)

        waitForMessagesUpdate(count: 1) {
            // Save two channels to DB (only one matching the query) and wait for completion
            try client.databaseContainer.writeSynchronously { session in
                // Channel with the id matching the query
                try session.saveChannel(payload: payload)
                // Other channel
                try session.saveChannel(payload: self.dummyPayload(with: .unique))
            }
        }
        
        // Assert the channel and messages are loaded
        XCTAssertEqual(controller.channel?.cid, channelId)
        XCTAssertEqual(Set(controller.messages.map(\.id)), Set(payload.messages.map(\.id)))
    }

    // MARK: - hasLoadedAllPreviousMessages

    func test_hasLoadedAllPreviousMessages_whenPaginationStateHasLoadedAllPreviousMessages_thenReturnsTrue() {
        // Given
        env.channelUpdater?.mockPaginationState.hasLoadedAllPreviousMessages = true

        // When
        let result = controller.hasLoadedAllPreviousMessages

        // Then
        XCTAssertTrue(result)
    }

    func test_hasLoadedAllPreviousMessages_whenPaginationStateHasNotLoadedAllPreviousMessages_thenReturnsFalse() {
        // Given
        env.channelUpdater?.mockPaginationState.hasLoadedAllPreviousMessages = false

        // When
        let result = controller.hasLoadedAllPreviousMessages

        // Then
        XCTAssertFalse(result)
    }

    // MARK: - hasLoadedAllNextMessages

    func test_hasLoadedAllNextMessages_whenPaginationStateHasLoadedAllNextMessagesOrMessagesAreEmpty_thenReturnsTrue() throws {
        // Given
        try setupChannel(
            channelPayload: .dummy(messages: []),
            withAllNextMessagesLoaded: true
        )

        // When
        let result = controller.hasLoadedAllNextMessages

        // Then
        XCTAssertTrue(result)
    }

    func test_hasLoadedAllNextMessages_whenPaginationStateHasNotLoadedAllNextMessagesAndMessagesAreNotEmpty_thenReturnsFalse() throws {
        // Given
        try setupChannel(
            channelPayload: .dummy(channel: .dummy(cid: controller.cid!), messages: [.dummy(), .dummy()]),
            withAllNextMessagesLoaded: false
        )

        // When
        let result = controller.hasLoadedAllNextMessages

        // Then
        XCTAssertFalse(result)
    }

    // MARK: - isLoadingPreviousMessages

    func test_isLoadingPreviousMessages_whenPaginationStateIsLoadingPreviousMessages_thenReturnsTrue() {
        // Given
        env.channelUpdater?.mockPaginationState.isLoadingPreviousMessages = true

        // When
        let result = controller.isLoadingPreviousMessages

        // Then
        XCTAssertTrue(result)
    }

    func test_isLoadingPreviousMessages_whenPaginationStateIsNotLoadingPreviousMessages_thenReturnsFalse() {
        // Given
        env.channelUpdater?.mockPaginationState.isLoadingPreviousMessages = false

        // When
        let result = controller.isLoadingPreviousMessages

        // Then
        XCTAssertFalse(result)
    }

    // MARK: - Tests for isLoadingNextMessages

    func test_isLoadingNextMessages_whenPaginationStateIsLoadingNextMessages_thenReturnsTrue() {
        // Given
        env.channelUpdater?.mockPaginationState.isLoadingNextMessages = true

        // When
        let result = controller.isLoadingNextMessages

        // Then
        XCTAssertTrue(result)
    }

    func test_isLoadingNextMessages_whenPaginationStateIsNotLoadingNextMessages_thenReturnsFalse() {
        // Given
        env.channelUpdater?.mockPaginationState.isLoadingNextMessages = false

        // When
        let result = controller.isLoadingNextMessages

        // Then
        XCTAssertFalse(result)
    }

    // MARK: - Tests for isLoadingMiddleMessages

    func test_isLoadingMiddleMessages_whenPaginationStateIsLoadingMiddleMessages_thenReturnsTrue() {
        // Given
        env.channelUpdater?.mockPaginationState.isLoadingMiddleMessages = true

        // When
        let result = controller.isLoadingMiddleMessages

        // Then
        XCTAssertTrue(result)
    }

    func test_isLoadingMiddleMessages_whenPaginationStateIsNotLoadingMiddleMessages_thenReturnsFalse() {
        // Given
        env.channelUpdater?.mockPaginationState.isLoadingMiddleMessages = false

        // When
        let result = controller.isLoadingMiddleMessages

        // Then
        XCTAssertFalse(result)
    }

    // MARK: - Tests for isJumpingToMessage

    func test_isJumpingToMessage_whenPaginationStateIsJumpingToMessage_thenReturnsTrue() {
        // Given
        env.channelUpdater?.mockPaginationState.hasLoadedAllNextMessages = false

        // When
        let result = controller.isJumpingToMessage

        // Then
        XCTAssertTrue(result)
    }

    func test_isJumpingToMessage_whenPaginationStateIsNotJumpingToMessage_thenReturnsFalse() {
        // Given
        env.channelUpdater?.mockPaginationState.hasLoadedAllNextMessages = true

        // When
        let result = controller.isJumpingToMessage

        // Then
        XCTAssertFalse(result)
    }

    // MARK: - Tests for lastOldestMessageId

    func test_lastOldestMessageId_whenPaginationStateHasOldestFetchedMessage_thenReturnsItsId() {
        // Given
        let oldestFetchedMessage = MessagePayload.dummy()
        env.channelUpdater?.mockPaginationState.oldestFetchedMessage = oldestFetchedMessage

        // When
        let result = controller.lastOldestMessageId

        // Then
        XCTAssertEqual(result, oldestFetchedMessage.id)
    }

    func test_lastOldestMessageId_whenPaginationStateHasNoOldestFetchedMessage_thenReturnsNil() {
        // Given
        env.channelUpdater?.mockPaginationState.oldestFetchedMessage = nil

        // When
        let result = controller.lastOldestMessageId

        // Then
        XCTAssertNil(result)
    }

    // MARK: - Tests for lastNewestMessageId

    func test_lastNewestMessageId_whenPaginationStateHasNewestFetchedMessage_thenReturnsItsId() {
        // Given
        let newestFetchedMessage = MessagePayload.dummy()
        env.channelUpdater?.mockPaginationState.newestFetchedMessage = newestFetchedMessage

        // When
        let result = controller.lastNewestMessageId

        // Then
        XCTAssertEqual(result, newestFetchedMessage.id)
    }

    func test_lastNewestMessageId_whenPaginationStateHasNoNewestFetchedMessage_thenReturnsNil() {
        // Given
        env.channelUpdater?.mockPaginationState.newestFetchedMessage = nil

        // When
        let result = controller.lastNewestMessageId

        // Then
        XCTAssertNil(result)
    }

    // MARK: - First Unread Message Id

    func test_firstUnreadMessageId_whenThereIsNoChannel() {
        XCTAssertNil(controller.firstUnreadMessageId)
    }

    func test_firstUnreadMessageId_whenReadsDoesNotContainCurrentUserId_whenNOTAllPreviousMessagesAreLoaded() throws {
        let oldestMessageId = MessageId.unique
        let newestMessageId = MessageId.unique
        createChannel(oldestMessageId: oldestMessageId, newestMessageId: newestMessageId)

        try mockHasLoadedAllPreviousMessages(false)

        XCTAssertNil(controller.firstUnreadMessageId)
    }

    func test_firstUnreadMessageId_whenReadsDoesNotContainCurrentUserId_whenAllPreviousMessagesAreLoaded() throws {
        let oldestMessageId = MessageId.unique
        let newestMessageId = MessageId.unique
        createChannel(oldestMessageId: oldestMessageId, newestMessageId: newestMessageId)

        try mockHasLoadedAllPreviousMessages(true)

        XCTAssertEqual(controller.firstUnreadMessageId, oldestMessageId)
    }

    func test_firstUnreadMessageId_whenReadsContainsCurrentUserId_whenUnreadMessageCountIsZero() throws {
        let userId = UserId.unique
        let oldestMessageId = MessageId.unique
        let newestMessageId = MessageId.unique
        createChannel(
            oldestMessageId: oldestMessageId,
            newestMessageId: newestMessageId,
            channelReads: [
                ChannelReadPayload(
                    user: .dummy(userId: userId),
                    lastReadAt: .unique,
                    lastReadMessageId: nil,
                    unreadMessagesCount: 0
                )
            ]
        )

        client.currentUserId_mock = userId

        XCTAssertEqual(controller.firstUnreadMessageId, nil)
    }

    func test_firstUnreadMessageId_whenReadsContainsCurrentUserId_whenLastReadMessageIdIsNil_whenNotAllPreviousMessagesAreLoaded() throws {
        let userId = UserId.unique
        let channelRead = ChannelReadPayload(
            user: .dummy(userId: userId),
            lastReadAt: .unique,
            lastReadMessageId: nil,
            unreadMessagesCount: 3
        )
        let token = Token(rawValue: "", userId: userId, expiration: nil)
        controller.client.authenticationRepository.setMockToken(token)

        let oldestMessageId = MessageId.unique
        let newestMessageId = MessageId.unique
        createChannel(oldestMessageId: oldestMessageId, newestMessageId: newestMessageId, channelReads: [channelRead])
        try client.databaseContainer.writeSynchronously {
            try $0.saveCurrentUser(payload: .dummy(userId: userId, role: .user))
        }

        try mockHasLoadedAllPreviousMessages(false)

        XCTAssertNil(controller.firstUnreadMessageId)
    }

    func test_firstUnreadMessageId_whenReadsContainsCurrentUserId_whenLastReadMessageIdIsNil_whenAllPreviousMessagesAreLoaded() throws {
        let userId = UserId.unique
        let channelRead = ChannelReadPayload(
            user: .dummy(userId: userId),
            lastReadAt: .unique,
            lastReadMessageId: nil,
            unreadMessagesCount: 3
        )
        let token = Token(rawValue: "", userId: userId, expiration: nil)
        controller.client.authenticationRepository.setMockToken(token)

        let oldestMessageId = MessageId.unique
        let newestMessageId = MessageId.unique
        createChannel(oldestMessageId: oldestMessageId, newestMessageId: newestMessageId, channelReads: [channelRead])
        try client.databaseContainer.writeSynchronously {
            try $0.saveCurrentUser(payload: .dummy(userId: userId, role: .user))
        }

        try mockHasLoadedAllPreviousMessages(true)

        XCTAssertEqual(controller.firstUnreadMessageId, oldestMessageId)
    }

    func test_firstUnreadMessageId_whenReadsContainsCurrentUserId_whenLastReadMessageIdIsNil_whenOldestMessageIsDeleted() throws {
        try mockHasLoadedAllPreviousMessages(true)
        try AssertFirstUnreadMessageIsOldestRegularMessageId(oldestMessageType: .deleted)
    }

    func test_firstUnreadMessageId_whenReadsContainsCurrentUserId_whenLastReadMessageIdIsNil_whenOldestMessageIsEphemeral() throws {
        try mockHasLoadedAllPreviousMessages(true)
        try AssertFirstUnreadMessageIsOldestRegularMessageId(oldestMessageType: .ephemeral)
    }

    func test_firstUnreadMessageId_whenReadsContainsCurrentUserId_whenLastReadMessageIdIsNil_whenOldestMessageIsError() throws {
        try mockHasLoadedAllPreviousMessages(true)
        try AssertFirstUnreadMessageIsOldestRegularMessageId(oldestMessageType: .error)
    }

    func test_firstUnreadMessageId_whenReadsContainsCurrentUserId_whenLastReadMessageIdIsNil_whenOldestMessageIsSystem() throws {
        try mockHasLoadedAllPreviousMessages(true)
        try AssertFirstUnreadMessageIsOldestRegularMessageId(oldestMessageType: .system)
    }

    func test_firstUnreadMessageId_whenReadsContainsCurrentUserId_whenLastReadMessageIdNotFoundLocally() throws {
        let oldestMessageId = MessageId.unique
        let newestMessageId = MessageId.unique
        let notLoadedLastReadMessageId = MessageId.unique

        let userId = UserId.unique
        let channelRead = ChannelReadPayload(
            user: .dummy(userId: userId),
            lastReadAt: .unique,
            lastReadMessageId: notLoadedLastReadMessageId,
            unreadMessagesCount: 3
        )
        let token = Token(rawValue: "", userId: userId, expiration: nil)
        controller.client.authenticationRepository.setMockToken(token)

        createChannel(oldestMessageId: oldestMessageId, newestMessageId: newestMessageId, channelReads: [channelRead])

        try client.databaseContainer.writeSynchronously {
            try $0.saveCurrentUser(payload: .dummy(userId: userId, role: .user))
        }

        XCTAssertNil(controller.firstUnreadMessageId)
    }

    func test_firstUnreadMessageId_whenReadsContainsCurrentUserId_whenLastReadMessageIdNotFoundLocally_whenAllPreviousMessagesAreLoaded() throws {
        let oldestMessageId = MessageId.unique
        let newestMessageId = MessageId.unique
        let notLoadedLastReadMessageId = MessageId.unique

        let userId = UserId.unique
        let channelRead = ChannelReadPayload(
            user: .dummy(userId: userId),
            lastReadAt: .unique,
            lastReadMessageId: notLoadedLastReadMessageId,
            unreadMessagesCount: 3
        )
        let token = Token(rawValue: "", userId: userId, expiration: nil)
        controller.client.authenticationRepository.setMockToken(token)

        createChannel(oldestMessageId: oldestMessageId, newestMessageId: newestMessageId, channelReads: [channelRead])

        try client.databaseContainer.writeSynchronously {
            try $0.saveCurrentUser(payload: .dummy(userId: userId, role: .user))
        }

        // When LastReadMessageId exists, and all messages are fetched, but still the LastReadMessageId
        // is never fetched, it means this message is unreachable because the history was cleared.
        // so the unread message id is the top message of the message list (the oldest one).
        try mockHasLoadedAllPreviousMessages(true)
        XCTAssertEqual(controller.firstUnreadMessageId, oldestMessageId)
    }

    func test_firstUnreadMessageId_whenReadsContainsCurrentUserId_whenLastReadMessageIdIsTheSameAsTheLastMessage() throws {
        let oldestMessageId = MessageId.unique
        let newestMessageId = MessageId.unique

        let userId = UserId.unique
        let channelRead = ChannelReadPayload(
            user: .dummy(userId: userId),
            lastReadAt: .unique,
            lastReadMessageId: newestMessageId,
            unreadMessagesCount: 3
        )
        let token = Token(rawValue: "", userId: userId, expiration: nil)
        controller.client.authenticationRepository.setMockToken(token)
        try client.databaseContainer.createCurrentUser(id: userId)
        
        createChannel(oldestMessageId: oldestMessageId, newestMessageId: newestMessageId, channelReads: [channelRead])

        writeAndWaitForMessageUpdates(count: 2, channelChanges: true) {
            try $0.saveCurrentUser(payload: .dummy(userId: userId, role: .user))
        }

        XCTAssertNil(controller.firstUnreadMessageId)
    }

    func test_firstUnreadMessageId_whenReadsContainsCurrentUserId_whenLastReadMessageIdIsNotTheLatestMessage() throws {
        let oldestMessageId = MessageId.unique
        let newestMessageId = MessageId.unique

        let userId = UserId.unique
        let channelRead = ChannelReadPayload(
            user: .dummy(userId: userId),
            lastReadAt: .unique,
            lastReadMessageId: oldestMessageId,
            unreadMessagesCount: 3
        )
        let token = Token(rawValue: "", userId: userId, expiration: nil)
        controller.client.authenticationRepository.setMockToken(token)
        try client.mockDatabaseContainer.createCurrentUser(id: userId)

        createChannel(oldestMessageId: oldestMessageId, newestMessageId: newestMessageId, channelReads: [channelRead])

        writeAndWaitForMessageUpdates(count: 2, channelChanges: true) {
            try $0.saveCurrentUser(payload: .dummy(userId: userId, role: .user))
        }

        XCTAssertEqual(controller.firstUnreadMessageId, newestMessageId)
    }

    func test_firstUnreadMessageId_whenMessagesAfterLastReadAreDeletedAndOwned() throws {
        let notOwnMessageId = MessageId.unique
        let deletedMessageId = MessageId.unique
        let ownMessageId = MessageId.unique

        let userId = UserId.unique
        let channelRead = ChannelReadPayload(
            user: .dummy(userId: userId),
            lastReadAt: .unique,
            lastReadMessageId: notOwnMessageId,
            unreadMessagesCount: 3
        )
        let token = Token(rawValue: "", userId: userId, expiration: nil)
        controller.client.authenticationRepository.setMockToken(token)
        try client.mockDatabaseContainer.createCurrentUser(id: userId)

        let messages: [MessagePayload] = [
            .dummy(messageId: notOwnMessageId, authorUserId: .unique, createdAt: Date().addingTimeInterval(-1000)),
            .dummy(messageId: deletedMessageId, authorUserId: .unique, createdAt: Date().addingTimeInterval(0), deletedAt: Date()),
            .dummy(messageId: ownMessageId, authorUserId: userId, createdAt: Date().addingTimeInterval(1000))
        ]

        createChannel(messages: messages, channelReads: [channelRead])
        writeAndWaitForMessageUpdates(count: messages.count) {
            try $0.saveCurrentUser(payload: .dummy(userId: userId, role: .user))
        }

        XCTAssertNil(controller.firstUnreadMessageId)
    }

    func test_firstUnreadMessageId_whenMessagesAfterLastReadAlsoContainDeletedAndOwned_willPickTheFirstOneThatIsNotOwnedAndIsNotDeleted() throws {
        let notOwnMessageId = MessageId.unique
        let deletedMessageId = MessageId.unique
        let ownMessageId = MessageId.unique
        let notOwnNextValidId = MessageId.unique

        let userId = UserId.unique
        let channelRead = ChannelReadPayload(
            user: .dummy(userId: userId),
            lastReadAt: .unique,
            lastReadMessageId: notOwnMessageId,
            unreadMessagesCount: 3
        )
        let token = Token(rawValue: "", userId: userId, expiration: nil)
        controller.client.authenticationRepository.setMockToken(token)
        try client.mockDatabaseContainer.createCurrentUser(id: userId)

        let messages: [MessagePayload] = [
            .dummy(messageId: notOwnMessageId, authorUserId: .unique, createdAt: Date().addingTimeInterval(-1000)),
            .dummy(messageId: deletedMessageId, authorUserId: .unique, createdAt: Date().addingTimeInterval(0), deletedAt: Date()),
            .dummy(messageId: ownMessageId, authorUserId: userId, createdAt: Date().addingTimeInterval(1000)),
            .dummy(messageId: notOwnNextValidId, authorUserId: .unique, createdAt: Date().addingTimeInterval(2000))
        ]

        createChannel(messages: messages, channelReads: [channelRead])

        writeAndWaitForMessageUpdates(count: messages.count) {
            try $0.saveCurrentUser(payload: .dummy(userId: userId, role: .user))
        }

        XCTAssertEqual(controller.firstUnreadMessageId, notOwnNextValidId)
    }

    // MARK: - Synchronize tests

    func test_synchronize_changesControllerState() throws {
        // Check if controller has initialized state initially.
        XCTAssertEqual(controller.state, .initialized)

        // Simulate `synchronize` call.
        controller.synchronize()

        // Save channel to database.
        try client.mockDatabaseContainer.createChannel(cid: channelId)

        // Simulate successful network call.
        env.channelUpdater?.update_completion?(.success(dummyPayload(with: .unique)))

        // Check if state changed after successful network call.
        AssertAsync.willBeEqual(controller.state, .remoteDataFetched)
    }

    func test_synchronize_changesControllerStateOnError() {
        // Check if controller has `initialized` state initially.
        assert(controller.state == .initialized)

        // Simulate `synchronize` call
        controller.synchronize()

        // Simulate failed network call.
        let error = TestError()
        env.channelUpdater?.update_completion?(.failure(error))

        // Check if state changed after failed network call.
        XCTAssertEqual(controller.state, .remoteDataFetchFailed(ClientError(with: error)))
    }

    func test_synchronize_callsChannelUpdater() throws {
        // Simulate `synchronize` calls and catch the completion
        nonisolated(unsafe) var completionCalled = false
        controller.synchronize { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Assert the updater is called with the query
        XCTAssertEqual(env.channelUpdater!.update_channelQuery?.cid, channelId)
        // Completion shouldn't be called yet
        XCTAssertFalse(completionCalled)

        // Save channel to database.
        try client.mockDatabaseContainer.createChannel(cid: channelId)

        // Simulate successful update
        env.channelUpdater!.update_completion?(.success(dummyPayload(with: .unique)))
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.update_completion = nil

        // Completion should be called
        AssertAsync.willBeTrue(completionCalled)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }

    /// This test simulates a bug where the `channel` and `messages` fields were not updated if
    /// they weren't touched before calling synchronize.
    func test_synchronize_fieldsAreFetched_evenAfterCallingSynchronize() throws {
        // Simulate synchronize call
        controller.synchronize()

        let payload = dummyPayload(with: channelId)
        assert(!payload.messages.isEmpty)
        waitForMessagesUpdate(count: payload.messages.count) {
            // Simulate successful updater response
            try client.databaseContainer.writeSynchronously {
                try $0.saveChannel(payload: payload, query: nil, cache: nil)
            }
            env.channelUpdater?.update_completion?(.success(dummyPayload(with: .unique)))
        }
        
        XCTAssertEqual(controller.channel?.cid, channelId)
        XCTAssertEqual(controller.messages.count, payload.messages.count)
    }

    /// This test simulates a bug where the `channel` and `messages` fields were not updated if
    /// they weren't touched before calling synchronize.
    func test_synchronize_newChannelController_fieldsAreFetched_evenAfterCallingSynchronize() throws {
        setupControllerForNewChannel(query: .init(cid: channelId))

        // Simulate synchronize call
        controller.synchronize()

        let payload = dummyPayload(with: channelId)
        assert(!payload.messages.isEmpty)
        waitForMessagesUpdate(count: payload.messages.count) {
            // Simulate successful updater response
            try client.databaseContainer.writeSynchronously {
                try $0.saveChannel(payload: payload, query: nil, cache: nil)
            }
            env.channelUpdater?.update_onChannelCreated?(channelId)
            env.channelUpdater?.update_completion?(.success(dummyPayload(with: .unique)))
        }

        XCTAssertEqual(controller.channel?.cid, channelId)
        XCTAssertEqual(controller.messages.count, payload.messages.count)
    }

    /// This test simulates a bug where the `channel` and `messages` fields were not updated if
    /// they weren't touched before calling synchronize.
    func test_synchronize_newMessageChannelController_fieldsAreFetched_evenAfterCallingSynchronize() throws {
        setupControllerForNewMessageChannel(cid: channelId)

        // Simulate synchronize call
        controller.synchronize()

        let payload = dummyPayload(with: channelId)
        assert(!payload.messages.isEmpty)

        waitForMessagesUpdate(count: payload.messages.count) {
            // Simulate successful updater response
            try client.databaseContainer.writeSynchronously {
                try $0.saveChannel(payload: payload, query: nil, cache: nil)
            }
            env.channelUpdater?.update_onChannelCreated?(channelId)
            env.channelUpdater?.update_completion?(.success(dummyPayload(with: .unique)))
        }

        XCTAssertEqual(controller.channel?.cid, channelId)
        XCTAssertEqual(controller.messages.count, payload.messages.count)
    }

    /// This test simulates a bug where the `channel` and `messages` fields were not updated if
    /// they weren't touched before calling synchronize.
    func test_synchronize_newDMChannelController_fieldsAreFetched_evenAfterCallingSynchronize() throws {
        try XCTSkipIf(
            ProcessInfo().operatingSystemVersion.majorVersion == 14,
            "https://stream-io.atlassian.net/browse/PBE-4812"
        )
        
        setupControllerForNewDirectMessageChannel(
            currentUserId: .unique,
            otherUserId: .unique
        )

        // Simulate synchronize call
        let synchronizeExpectation = XCTestExpectation(description: "Synchronize")
        controller.synchronize { _ in
            synchronizeExpectation.fulfill()
        }

        let payload = dummyPayload(with: channelId)
        assert(!payload.messages.isEmpty)

        // Simulate successful updater response
        try client.databaseContainer.writeSynchronously {
            try $0.saveChannel(payload: payload, query: nil, cache: nil)
        }

        // We call these callbacks on a queue other than main queue
        // to simulate the actual scenario where callbacks will be called
        // from NSURLSession-delegate (serial) queue
        let _: Bool = try waitFor { completion in
            DispatchQueue.global().async {
                self.env.channelUpdater?.update_onChannelCreated?(self.channelId)
                self.env.channelUpdater?.update_completion?(.success(self.dummyPayload(with: .unique)))
                completion(true)
            }
        }
        
        wait(for: [synchronizeExpectation], timeout: defaultTimeout)
        XCTAssertEqual(controller.channel?.cid, channelId)
        XCTAssertEqual(controller.messages.count, payload.messages.count)
    }

    func test_synchronize_propagesErrorFromUpdater() {
        // Simulate `synchronize` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.synchronize { completionCalledError = $0 }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.update_completion?(.failure(testError))

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
    }

    // MARK: - Creating `ChannelController` tests

    func test_channelControllerForNewChannel_createdCorrectly() throws {
        // Simulate currently logged-in user
        let currentUserId: UserId = .unique
        client.setToken(token: .unique(userId: currentUserId))

        let cid: ChannelId = .unique
        let team: String = .unique
        let members: Set<UserId> = [.unique]
        let invites: Set<UserId> = [.unique]
        let name: String = .unique
        let imageURL: URL = .unique()

        // Create a new `ChannelController`
        for isCurrentUserMember in [true, false] {
            let controller = try client.channelController(
                createChannelWithId: cid,
                name: name,
                imageURL: imageURL,
                team: team,
                members: members,
                isCurrentUserMember: isCurrentUserMember,
                invites: invites,
                extraData: [:]
            )

            // Assert `ChannelQuery` created correctly
            XCTAssertEqual(cid, controller.channelQuery.cid)
            let channelInput = try XCTUnwrap(controller.channelQuery.channelInput)
            XCTAssertEqual(team, channelInput.team)
            XCTAssertEqual(
                members.union(invites).union(isCurrentUserMember ? [currentUserId] : []),
                Set(channelInput.members?.compactMap(\.userId) ?? [])
            )
            XCTAssertEqual(invites, Set(channelInput.invites?.compactMap(\.userId) ?? []))
            XCTAssertEqual(["name": .string(name), "image": .string(imageURL.absoluteString)], channelInput.custom)
        }
    }

    func test_channelControllerForNewChannel_throwsError_ifCurrentUserDoesNotExist() throws {
        AssertAsync {
            Assert.canBeReleased(&controller)
            Assert.canBeReleased(&client)
            Assert.canBeReleased(&env)
        }

        let clientWithoutCurrentUser = ChatClient(config: .init(apiKeyString: .unique))

        for isCurrentUserMember in [true, false] {
            // Try to create `ChannelController` while current user is missing
            XCTAssertThrowsError(
                try clientWithoutCurrentUser.channelController(
                    createChannelWithId: .unique,
                    name: .unique,
                    imageURL: .unique(),
                    team: .unique,
                    members: [.unique, .unique],
                    isCurrentUserMember: isCurrentUserMember,
                    invites: [.unique, .unique],
                    extraData: [:]
                )
            ) { error in
                // Assert `ClientError.CurrentUserDoesNotExist` is thrown
                XCTAssertTrue(error is ClientError.CurrentUserDoesNotExist)
            }
        }
    }

    func test_channelControllerForNewChannel_includesCurrentUser_byDefault() throws {
        // Simulate currently logged-in user
        let currentUserId: UserId = .unique
        client.setToken(token: .unique(userId: currentUserId))

        // Create DM channel members.
        let members: Set<UserId> = [.unique, .unique, .unique]

        // Try to create `ChannelController` with non-empty members while current user is missing
        let controller = try client.channelController(
            createChannelWithId: .unique,
            name: .unique,
            imageURL: .unique(),
            team: .unique,
            members: members,
            extraData: [:]
        )

        XCTAssertEqual(Set(controller.channelQuery.channelInput?.members?.compactMap(\.userId) ?? []), members.union([currentUserId]))
    }

    func test_channelControllerForNewChannel_withMemberInfo_forwardsMemberRoleAndExtraData() throws {
        let currentUserId: UserId = .unique
        client.setToken(token: .unique(userId: currentUserId))

        let moderatorId: UserId = .unique
        let memberId: UserId = .unique
        let inviteeId: UserId = .unique
        let controller = try client.channelController(
            createChannelWithId: .unique,
            members: [
                MemberInfo(userId: moderatorId, channelRole: .moderator, extraData: ["department": .string("support")]),
                MemberInfo(userId: memberId)
            ],
            invites: [inviteeId]
        )

        let channelInput = try XCTUnwrap(controller.channelQuery.channelInput)
        let members = try XCTUnwrap(channelInput.members)
        XCTAssertEqual(Set(members.compactMap(\.userId)), [moderatorId, memberId, inviteeId, currentUserId])
        XCTAssertEqual(members.count, 4)
        let moderator = members.first(where: { $0.userId == moderatorId })
        XCTAssertEqual(moderator?.channelRole, "channel_moderator")
        XCTAssertEqual(moderator?.custom, ["department": .string("support")])
        let member = members.first(where: { $0.userId == memberId })
        XCTAssertNil(member?.channelRole)
        XCTAssertNil(member?.custom)
        XCTAssertEqual(channelInput.invites?.compactMap(\.userId), [inviteeId])
    }

    func test_channelControllerForNewChannel_withMemberInfo_keepsCurrentUserExtraData() throws {
        let currentUserId: UserId = .unique
        client.setToken(token: .unique(userId: currentUserId))

        let controller = try client.channelController(
            createChannelWithId: .unique,
            members: [MemberInfo(userId: currentUserId, channelRole: .moderator)]
        )

        let members = try XCTUnwrap(controller.channelQuery.channelInput?.members)
        XCTAssertEqual(members.count, 1)
        XCTAssertEqual(members.first?.userId, currentUserId)
        XCTAssertEqual(members.first?.channelRole, "channel_moderator")
    }

    func test_channelControllerForNewChannel_withMemberInfo_excludesCurrentUser_whenIsCurrentUserMemberIsFalse() throws {
        let currentUserId: UserId = .unique
        client.setToken(token: .unique(userId: currentUserId))

        let memberId: UserId = .unique
        let controller = try client.channelController(
            createChannelWithId: .unique,
            members: [MemberInfo(userId: memberId)],
            isCurrentUserMember: false
        )

        let members = try XCTUnwrap(controller.channelQuery.channelInput?.members)
        XCTAssertEqual(members.compactMap(\.userId), [memberId])
    }

    func test_channelControllerForNewChannel_withMemberInfo_throwsError_ifCurrentUserDoesNotExist() {
        let clientWithoutCurrentUser = ChatClient(config: .init(apiKeyString: .unique))

        XCTAssertThrowsError(
            try clientWithoutCurrentUser.channelController(
                createChannelWithId: .unique,
                members: [MemberInfo(userId: .unique)]
            )
        ) { error in
            XCTAssertTrue(error is ClientError.CurrentUserDoesNotExist)
        }
    }

    func test_channelControllerForNew1on1Channel_createdCorrectly() throws {
        // Simulate currently logged-in user
        let currentUserId: UserId = .unique
        client.setToken(token: .unique(userId: currentUserId))

        for isCurrentUserMember in [true, false] {
            let team: String = .unique
            let members: Set<UserId> = [.unique]
            let channelType: ChannelType = .custom(.unique)
            let name: String = .unique
            let imageURL: URL = .unique()

            // Create a new `ChannelController`
            let controller = try client.channelController(
                createDirectMessageChannelWith: members,
                type: channelType,
                isCurrentUserMember: isCurrentUserMember,
                name: name,
                imageURL: imageURL,
                team: team,
                extraData: [:]
            )

            // Assert `ChannelQuery` created correctly
            let channelInput = try XCTUnwrap(controller.channelQuery.channelInput)
            XCTAssertEqual(channelInput.team, team)
            XCTAssertEqual(controller.channelQuery.type, channelType)
            XCTAssertEqual(
                members.union(isCurrentUserMember ? [currentUserId] : []),
                Set(channelInput.members?.compactMap(\.userId) ?? [])
            )
            XCTAssertEqual(channelInput.custom, ["name": .string(name), "image": .string(imageURL.absoluteString)])
        }
    }

    func test_channelControllerForNew1on1Channel_throwsError_OnEmptyMembers() {
        // Simulate currently logged-in user
        let currentUserId: UserId = .unique
        client.setToken(token: .unique(userId: currentUserId))

        let members: Set<UserId> = []

        // Create a new `ChannelController`
        do {
            _ = try client.channelController(
                createDirectMessageChannelWith: members,
                name: .unique,
                imageURL: .unique(),
                team: .unique,
                extraData: .init()
            )
        } catch {
            XCTAssert(error is ClientError.ChannelEmptyMembers)
        }
    }

    func test_channelControllerForNewChannel_failedMessageKeepsOrdering_whenLocalTimeIsNotSynced() throws {
        let userId: UserId = .unique
        let channelId: ChannelId = .unique

        // Create current user
        try client.databaseContainer.createCurrentUser(id: userId)

        // Setup controller
        setupControllerForNewMessageChannel(cid: channelId)

        // Save channel with some messages
        let channelPayload: ChannelPayload = dummyPayload(with: channelId, numberOfMessages: 5)
        let originalLastMessageAt: Date = channelPayload.channel.lastMessageAt ?? channelPayload.channel.createdAt
        writeAndWaitForMessageUpdates(count: 5) {
            try $0.saveChannel(payload: channelPayload)
        }

        // Get sorted messages (we'll use their createdAt later)
        let sortedMessages = channelPayload.messages.sorted(by: { $0.createdAt > $1.createdAt })

        // Create a new message payload that's older than `channel.lastMessageAt`
        // but newer than 2nd to last message
        let oldMessageCreatedAt = Date.unique(
            before: sortedMessages[0].createdAt,
            after: sortedMessages[1].createdAt
        )
        nonisolated(unsafe) var oldMessageId: MessageId?
        // Save the message payload and check `channel.lastMessageAt` is not updated by older message
        try client.databaseContainer.writeSynchronously {
            let dto = try $0.createNewMessage(
                in: channelId,
                messageId: .unique,
                text: .unique,
                pinning: nil,
                command: nil,
                arguments: nil,
                parentMessageId: nil,
                attachments: [],
                mentionedUserIds: [],
                showReplyInChannel: false,
                isSilent: false,
                isSystem: false,
                quotedMessageId: nil,
                createdAt: oldMessageCreatedAt,
                skipPush: false,
                skipEnrichUrl: false,
                poll: nil,
                location: nil,
                restrictedVisibility: [],
                extraData: [:]
            )
            // Simulate sending failed for this message
            dto.localMessageState = .sendingFailed
            oldMessageId = dto.id
        }
        try client.mockDatabaseContainer.readSynchronously { session in
            let dto = try XCTUnwrap(session.channel(cid: channelId))
            XCTAssertNearlySameDate(dto.lastMessageAt?.bridgeDate, originalLastMessageAt)
        }

        // Create a new message payload that's newer than `channel.lastMessageAt`
        let newerMessagePayload: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: userId,
            createdAt: .unique(after: channelPayload.channel.lastMessageAt!),
            cid: channelId
        )
        // Save the message payload and check `channel.lastMessageAt` is updated
        writeAndWaitForMessageUpdates(count: 6) {
            try $0.saveMessage(payload: newerMessagePayload, syncOwnReactions: true, cache: nil)
        }
        try client.mockDatabaseContainer.readSynchronously { session in
            let dto = try XCTUnwrap(session.channel(cid: channelId))
            XCTAssertEqual(dto.lastMessageAt?.bridgeDate, newerMessagePayload.createdAt)
        }

        // Check if the message ordering is correct
        // First message should be the newest message
        AssertAsync.willBeEqual(controller.messages[0].id, newerMessagePayload.id)
        // Third message is the failed one
        AssertAsync.willBeEqual(controller.messages[2].id, oldMessageId)
    }

    func test_channelControllerForNewDirectMessagesChannel_throwsError_ifCurrentUserDoesNotExist() {
        AssertAsync {
            Assert.canBeReleased(&controller)
            Assert.canBeReleased(&self.client)
            Assert.canBeReleased(&env)
        }

        let client = ChatClient(config: .init(apiKeyString: .unique))

        for isCurrentUserMember in [true, false] {
            // Try to create `ChannelController` with non-empty members while current user is missing
            XCTAssertThrowsError(
                try client.channelController(
                    createDirectMessageChannelWith: [.unique],
                    isCurrentUserMember: isCurrentUserMember,
                    name: .unique,
                    imageURL: .unique(),
                    team: .unique,
                    extraData: .init()
                )
            ) { error in
                // Assert `ClientError.CurrentUserDoesNotExist` is thrown
                XCTAssertTrue(error is ClientError.CurrentUserDoesNotExist)
            }
        }
    }

    func test_channelControllerForNewDirectMessagesChannel_includesCurrentUser_byDefault() throws {
        // Simulate currently logged-in user
        let currentUserId: UserId = .unique
        client.setToken(token: .unique(userId: currentUserId))

        // Create DM channel members.
        let members: Set<UserId> = [.unique, .unique, .unique]

        // Try to create `ChannelController` with non-empty members while current user is missing
        let controller = try client.channelController(
            createDirectMessageChannelWith: members,
            name: .unique,
            imageURL: .unique(),
            team: .unique,
            extraData: .init()
        )

        XCTAssertEqual(Set(controller.channelQuery.channelInput?.members?.compactMap(\.userId) ?? []), members.union([currentUserId]))
    }

    func test_channelController_returnsNilCID_forNewDirectMessageChannel() throws {
        // Simulate currently logged-in user
        let currentUserId: UserId = .unique
        client.setToken(token: .unique(userId: currentUserId))

        // Create ChatChannelController for new channel
        controller = try client.channelController(
            createDirectMessageChannelWith: [.unique],
            name: .unique,
            imageURL: .unique(),
            extraData: [:]
        )

        // Assert cid is nil
        XCTAssertNil(controller.cid)
    }

    // MARK: - Channel change propagation tests

    func test_channelChanges_arePropagated() throws {
        // Simulate changes in the DB:
        _ = try waitFor {
            client.databaseContainer.write({ session in
                try session.saveChannel(payload: self.dummyPayload(with: self.channelId), query: nil, cache: nil)
            }, completion: $0)
        }

        // Assert the resulting value is updated
        AssertAsync.willBeEqual(controller.channel?.cid, channelId)
        AssertAsync.willBeTrue(controller.channel?.isFrozen)

        // Simulate channel changes
        _ = try waitFor {
            client.databaseContainer.write({ session in
                let context = (session as! NSManagedObjectContext)
                let channelDTO = try! context.fetch(ChannelDTO.fetchRequest(for: self.channelId)).first!
                channelDTO.isFrozen = false
            }, completion: $0)
        }

        AssertAsync.willBeTrue(controller.channel?.isFrozen == false)
    }

    func test_messageChanges_arePropagated() throws {
        let payload = dummyPayload(with: channelId)

        // Simulate changes in the DB:
        _ = try waitFor {
            client.databaseContainer.write({ session in
                try session.saveChannel(payload: payload)
            }, completion: $0)
        }

        // Simulate `synchronize` call
        controller.synchronize()

        // Simulate an incoming message
        let newMessageId: MessageId = .unique
        let newMessagePayload: MessagePayload = .dummy(
            messageId: newMessageId,
            authorUserId: .unique,
            createdAt: Date(),
            cid: channelId
        )
        _ = try waitFor {
            client.databaseContainer.write({ session in
                try session.saveMessage(payload: newMessagePayload, syncOwnReactions: true, cache: nil)
            }, completion: $0)
        }

        // Assert the new message is presented
        AssertAsync.willBeTrue(controller.messages.contains { $0.id == newMessageId })
    }

    func test_messagesOrdering_topToBottom_HaveCorrectOrder() throws {
        // Create a channel
        try client.databaseContainer.createChannel(
            cid: channelId,
            withMessages: false
        )

        controller = client.channelController(
            for: channelId,
            messageOrdering: .topToBottom
        )
        waitForInitialMessagesUpdate(count: 0)

        // Insert two messages
        let message1: MessagePayload = .dummy(messageId: .unique, authorUserId: .unique, cid: channelId)
        let message2: MessagePayload = .dummy(messageId: .unique, authorUserId: .unique, cid: channelId)

        writeAndWaitForMessageUpdates(count: 2) {
            try $0.saveMessage(payload: message1, syncOwnReactions: true, cache: nil)
            try $0.saveMessage(payload: message2, syncOwnReactions: true, cache: nil)
        }

        // Check the order of messages is correct
        let topToBottomIds = [message1, message2].sorted { $0.createdAt > $1.createdAt }.map(\.id)
        XCTAssertEqual(controller.messages.map(\.id), topToBottomIds)
    }

    func test_messagesOrdering_bottomToTop_HaveCorrectOrder() throws {
        // Create a channel
        try client.databaseContainer.createChannel(
            cid: channelId,
            withMessages: false
        )

        controller = client.channelController(
            for: channelId,
            messageOrdering: .bottomToTop
        )
        waitForInitialMessagesUpdate(count: 0)

        // Insert two messages
        let message1: MessagePayload = .dummy(messageId: .unique, authorUserId: .unique, cid: channelId)
        let message2: MessagePayload = .dummy(messageId: .unique, authorUserId: .unique, cid: channelId)

        writeAndWaitForMessageUpdates(count: 2) {
            try $0.saveMessage(payload: message1, syncOwnReactions: true, cache: nil)
            try $0.saveMessage(payload: message2, syncOwnReactions: true, cache: nil)
        }

        // Check the order of messages is correct
        let bottomToTopIds = [message1, message2].sorted { $0.createdAt < $1.createdAt }.map(\.id)
        XCTAssertEqual(controller.messages.map(\.id), bottomToTopIds)
    }

    func test_threadReplies_areNotShownInChannel() throws {
        // Create a channel
        try client.databaseContainer.createChannel(cid: channelId, withMessages: false)
        controller = client.channelController(
            for: channelId,
            messageOrdering: .topToBottom
        )
        waitForInitialMessagesUpdate(count: 0)

        // Insert two messages
        let message1: MessagePayload = .dummy(messageId: "msg1-" + .unique, authorUserId: .unique, cid: channelId)
        let message2: MessagePayload = .dummy(messageId: "msg2-" + .unique, authorUserId: .unique, cid: channelId)

        // Insert reply that should be shown in channel.
        let reply1: MessagePayload = .dummy(
            messageId: "reply1-" + .unique,
            parentId: message2.id,
            showReplyInChannel: true,
            authorUserId: .unique,
            cid: channelId
        )

        // Insert reply that should be visible only in thread.
        let reply2: MessagePayload = .dummy(
            messageId: "reply2-" + .unique,
            parentId: message2.id,
            showReplyInChannel: false,
            authorUserId: .unique,
            cid: channelId
        )

        writeAndWaitForMessageUpdates(count: 3) {
            try $0.saveMessage(payload: message1, syncOwnReactions: true, cache: nil)
            try $0.saveMessage(payload: message2, syncOwnReactions: true, cache: nil)
            try $0.saveMessage(payload: reply1, syncOwnReactions: true, cache: nil)
            try $0.saveMessage(payload: reply2, syncOwnReactions: true, cache: nil)
        }

        // Check the relevant reply is shown in channel
        let messagesWithReply = [message1, message2, reply1].sorted { $0.createdAt > $1.createdAt }.map(\.id)
        XCTAssertEqual(controller.messages.map(\.id), messagesWithReply)
    }

    func test_threadEphemeralMessages_areNotShownInChannel() throws {
        // Create a channel
        try client.databaseContainer.createChannel(cid: channelId, withMessages: false)
        controller = client.channelController(
            for: channelId,
            messageOrdering: .topToBottom
        )
        waitForInitialMessagesUpdate(count: 0)

        // Insert a message
        let message1: MessagePayload = .dummy(messageId: .unique, authorUserId: .unique, cid: channelId)

        // Insert ephemeral message in message1's thread
        let ephemeralMessage: MessagePayload = .dummy(
            type: .ephemeral,
            messageId: .unique,
            parentId: message1.id,
            authorUserId: .unique,
            cid: channelId
        )

        writeAndWaitForMessageUpdates(count: 1) {
            try $0.saveMessage(payload: message1, syncOwnReactions: true, cache: nil)
            try $0.saveMessage(payload: ephemeralMessage, syncOwnReactions: true, cache: nil)
        }

        // Check the relevant ephemeral message is not shown in channel
        XCTAssertEqual(controller.messages.map(\.id), [message1].map(\.id))
    }

    func test_deletedMessages_areAlwaysVisible() throws {
        let currentUserID: UserId = .unique

        // Create current user
        try client.databaseContainer.createCurrentUser(id: currentUserID)

        // Create a channel
        try client.databaseContainer.createChannel(cid: channelId, withMessages: false)

        // Create incoming deleted message
        let incomingDeletedMessage: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique,
            deletedAt: .unique,
            cid: channelId
        )

        // Create outgoing deleted message
        let outgoingDeletedMessage: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: currentUserID,
            deletedAt: .unique,
            cid: channelId
        )

        writeAndWaitForMessageUpdates(count: 2) {
            try $0.saveMessage(payload: incomingDeletedMessage, syncOwnReactions: true, cache: nil)
            try $0.saveMessage(payload: outgoingDeletedMessage, syncOwnReactions: true, cache: nil)
        }

        // Both outgoing and incoming messages should be visible
        XCTAssertEqual(Set(controller.messages.map(\.id)), Set([outgoingDeletedMessage.id, incomingDeletedMessage.id]))
    }

    func test_shadowedMessages_whenVisible() throws {
        // Simulate the config setting
        var config = ChatClient_Mock.defaultMockedConfig
        config.shouldShowShadowedMessages = true
        setUp(with: config)

        let currentUserID: UserId = .unique

        // Create current user
        try client.databaseContainer.createCurrentUser(id: currentUserID)

        // Create a channel
        try client.databaseContainer.createChannel(cid: channelId, withMessages: false)

        // Create incoming shadowed message
        let shadowedMessage: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique,
            cid: channelId,
            isShadowed: true
        )

        // Create incoming non-shadowed message
        let nonShadowedMessage: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique,
            cid: channelId,
            isShadowed: false
        )

        writeAndWaitForMessageUpdates(count: 2) {
            try $0.saveMessage(payload: shadowedMessage, syncOwnReactions: true, cache: nil)
            try $0.saveMessage(payload: nonShadowedMessage, syncOwnReactions: true, cache: nil)
        }

        // Both messages should be visible
        XCTAssertEqual(Set(controller.messages.map(\.id)), Set([nonShadowedMessage.id, shadowedMessage.id]))
    }

    func test_shadowedMessages_defaultBehavior_isToHide() throws {
        let currentUserID: UserId = .unique

        // Create current user
        try client.databaseContainer.createCurrentUser(id: currentUserID)

        // Create a channel
        try client.databaseContainer.createChannel(cid: channelId, withMessages: false)

        // Create incoming shadowed message
        let shadowedMessage: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique,
            cid: channelId,
            isShadowed: true
        )

        // Create incoming non-shadowed message
        let nonShadowedMessage: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique,
            cid: channelId,
            isShadowed: false
        )

        writeAndWaitForMessageUpdates(count: 1) {
            try $0.saveMessage(payload: shadowedMessage, syncOwnReactions: true, cache: nil)
            try $0.saveMessage(payload: nonShadowedMessage, syncOwnReactions: true, cache: nil)
        }

        // Only non-shadowed message should be visible
        XCTAssertEqual(Set(controller.messages.map(\.id)), Set([nonShadowedMessage.id]))
    }

    // MARK: - Delegate tests

    func test_settingDelegate_leadsToFetchingLocalData() {
        let delegate = ChannelController_Delegate()

        // Check initial state
        XCTAssertEqual(controller.state, .initialized)

        controller.delegate = delegate

        // Assert state changed
        AssertAsync.willBeEqual(controller.state, .localDataFetched)
    }

    @MainActor func test_delegate_isNotifiedAboutStateChanges() throws {
        // Set the delegate
        let delegate = ChannelController_Delegate()
        controller.delegate = delegate

        // Assert delegate is notified about state changes
        AssertAsync.willBeEqual(delegate.state, .localDataFetched)

        // Synchronize
        controller.synchronize()

        // Save channel to database.
        try client.mockDatabaseContainer.createChannel(cid: channelId)

        // Simulate network call response
        env.channelUpdater?.update_completion?(.success(dummyPayload(with: .unique)))

        // Assert delegate is notified about state changes
        AssertAsync.willBeEqual(delegate.state, .remoteDataFetched)
    }

    @MainActor func test_delegateContinueToReceiveEvents_afterObserversReset() throws {
        // Assign `ChannelController` that creates new channel
        controller = ChatChannelController(
            channelQuery: ChannelQuery(cid: channelId),
            channelListQuery: nil,
            client: client,
            environment: env.environment,
            isChannelAlreadyCreated: false
        )

        // Setup delegate
        let delegate = ChannelController_Delegate()
        controller.delegate = delegate

        // Simulate `synchronize` call
        controller.synchronize()

        // Simulate updater's onChannelCreated call
        env.channelUpdater!.update_onChannelCreated!(channelId)

        // Simulate DB update
        var error = try waitFor {
            client.databaseContainer.write({ session in
                try session.saveChannel(payload: self.dummyPayload(with: self.channelId), query: nil, cache: nil)
            }, completion: $0)
        }
        XCTAssertNil(error)
        
        let channel = try client.mockDatabaseContainer.readSynchronously { session in
            try XCTUnwrap(session.channel(cid: self.channelId)).asModel()
        }
        XCTAssertEqual(channel.latestMessages.count, 1)
        let message: ChatMessage = try XCTUnwrap(channel.latestMessages.first)

        // Assert DB observers call delegate updates
        AssertAsync {
            Assert.willBeEqual(delegate.didUpdateChannel_channel, .create(channel))
            Assert.willBeEqual(delegate.didUpdateMessages_messages, [.insert(message, index: [0, 0])])
        }

        let newCid: ChannelId = .unique

        // Simulate `onChannelCreated` call that will reset DB observers to observing data with new `cid`
        env.channelUpdater!.update_onChannelCreated?(newCid)

        // Simulate DB update
        error = try waitFor {
            client.databaseContainer.write({ session in
                try session.saveChannel(payload: self.dummyPayload(with: newCid), query: nil, cache: nil)
            }, completion: $0)
        }
        XCTAssertNil(error)
        let newChannel = try client.mockDatabaseContainer.readSynchronously { session in
            try XCTUnwrap(session.channel(cid: newCid)).asModel()
        }
        assert(channel.latestMessages.count == 1)
        let newMessage: ChatMessage = newChannel.latestMessages.first!

        // Assert DB observers call delegate updates for new `cid`
        AssertAsync {
            Assert.willBeEqual(delegate.didUpdateChannel_channel, .create(newChannel))
            Assert.willBeEqual(delegate.didUpdateMessages_messages, [.insert(newMessage, index: [0, 0])])
        }
    }

    @MainActor func test_channelMemberEvents_areForwardedToDelegate() throws {
        let delegate = ChannelController_Delegate()
        controller.delegate = delegate

        // Simulate `synchronize()` call
        controller.synchronize()

        // Send notification with event happened in the observed channel
        let event = TestMemberEvent(cid: controller.channelQuery.cid!, memberUserId: .unique)
        let notification = Notification(newEventReceived: event, sender: self)
        client.webSocketClient!.eventNotificationCenter.post(notification)

        // Assert the event is received
        AssertAsync.willBeEqual(delegate.didReceiveMemberEvent_event as? TestMemberEvent, event)
    }

    @MainActor func test_channelTypingEvents_areForwardedToDelegate() throws {
        let userId: UserId = .unique
        try client.databaseContainer.createChannel(cid: channelId)
        try client.databaseContainer.createUser(id: userId)

        let delegate = ChannelController_Delegate()
        controller.delegate = delegate

        controller.synchronize()

        try client.databaseContainer.writeSynchronously { session in
            let channel = try XCTUnwrap(session.channel(cid: self.channelId))
            let user = try XCTUnwrap(session.user(id: userId))
            channel.currentlyTypingUsers.insert(user)
        }

        let typingUser = try client.mockDatabaseContainer.readSynchronously { session in
            try XCTUnwrap(session.user(id: userId)).asModel()
        }

        AssertAsync.willBeEqual(delegate.didChangeTypingUsers_typingUsers, [typingUser])
        AssertAsync.willBeEqual(delegate.didChangeTypingUsers_typingUsersInfo, [TypingUser(user: typingUser)])
    }

    @MainActor func test_delegateMethodsAreCalled() throws {
        let delegate = ChannelController_Delegate()
        controller.delegate = delegate

        // Assert the delegate is assigned correctly. We should test this because of the type-erasing we
        // do in the controller.
        XCTAssert(controller.delegate === delegate)

        // Simulate `synchronize()` call
        controller.synchronize()

        // Simulate DB update
        let error = try waitFor {
            client.databaseContainer.write({ session in
                try session.saveChannel(payload: self.dummyPayload(with: self.channelId), query: nil, cache: nil)
            }, completion: $0)
        }
        XCTAssertNil(error)
        let channel = try client.mockDatabaseContainer.readSynchronously { session in
            try XCTUnwrap(session.channel(cid: self.channelId)).asModel()
        }
        XCTAssertEqual(channel.latestMessages.count, 1)
        let message: ChatMessage = try XCTUnwrap(channel.latestMessages.first)

        AssertAsync {
            Assert.willBeEqual(delegate.didUpdateChannel_channel, .create(channel))
            Assert.willBeEqual(delegate.didUpdateMessages_messages, [.insert(message, index: [0, 0])])
        }
    }

    func test_channelUpdateDelegate_isCalled_whenChannelReadsAreUpdated() throws {
        let userId: UserId = .unique

        let originalReadDate: Date = .unique
        let payload = dummyPayload(with: channelId)
        
        waitForMessagesUpdate(count: payload.messages.count) {
            // Create a channel in the DB
            try client.databaseContainer.writeSynchronously {
                try $0.saveChannel(payload: payload, query: nil, cache: nil)
                // Create a read for the channel
                try $0.saveChannelRead(
                    payload: ChannelReadPayload(
                        user: self.dummyUser(id: userId),
                        lastReadAt: originalReadDate,
                        lastReadMessageId: .unique,
                        unreadMessagesCount: .unique // This value doesn't matter at all. It's not updated by events. We cam ignore it.
                    ),
                    for: self.channelId,
                    cache: nil
                )
            }
        }

        XCTAssertEqual(
            controller.channel?.reads.first(where: { $0.user.id == userId })?.lastReadAt,
            originalReadDate
        )

        let newReadDate: Date = .unique

        // Update the read
        try client.databaseContainer.writeSynchronously {
            let read = try XCTUnwrap($0.loadChannelRead(cid: self.channelId, userId: userId))
            read.lastReadAt = newReadDate.bridgeDate
        }

        // Assert the value is updated and the delegate is called
        AssertAsync.willBeEqual(
            controller.channel?.reads.first(where: { $0.user.id == userId })?.lastReadAt,
            newReadDate
        )
    }

    // MARK: - New direct message channel creation tests

    func test_controller_reportsInitialValues_forDMChannel_ifChannelDoesntExistLocally() throws {
        // Create mock users
        let currentUserId = UserId.unique
        let otherUserId = UserId.unique

        // Create controller for the non-existent new DM channel
        setupControllerForNewDirectMessageChannel(currentUserId: currentUserId, otherUserId: otherUserId)

        // Simulate synchronize
        controller.synchronize()

        // Create dummy channel with messages
        let dummyChannel = dummyPayload(
            with: .unique,
            numberOfMessages: 10,
            members: [
                .dummy(user: .dummy(userId: currentUserId)),
                .dummy(user: .dummy(userId: otherUserId))
            ]
        )

        // Simulate successful backend channel creation
        env.channelUpdater!.update_onChannelCreated?(dummyChannel.channel.cid)

        // Simulate new channel creation in DB
        writeAndWaitForMessageUpdates(count: dummyChannel.messages.count) { session in
            try session.saveChannel(payload: dummyChannel)
        }

        // Simulate successful network call
        env.channelUpdater!.update_completion?(.success(dummyPayload(with: .unique)))

        // Assert that initial reported values are correct
        XCTAssertEqual(controller.channel?.cid, dummyChannel.channel.cid)
        XCTAssertEqual(controller.messages.count, dummyChannel.messages.count)
    }

    @MainActor func test_controller_reportsInitialValues_forDMChannel_ifChannelExistsLocally() throws {
        // Create mock users
        let currentUserId = UserId.unique
        let otherUserId = UserId.unique

        // Create dummy channel with messages
        let dummyChannel = dummyPayload(
            with: .unique,
            numberOfMessages: 10,
            members: [
                .dummy(user: .dummy(userId: currentUserId)),
                .dummy(user: .dummy(userId: otherUserId))
            ]
        )

        // Simulate new channel creation in DB
        try client.databaseContainer.writeSynchronously { session in
            try session.saveChannel(payload: dummyChannel)
        }

        // Create controller for the existing new DM channel
        setupControllerForNewDirectMessageChannel(currentUserId: currentUserId, otherUserId: otherUserId)

        let expectation = self.expectation(description: "Synchronize completes")
        // Simulate synchronize
        controller.synchronize { _ in
            expectation.fulfill()
        }

        waitForMessagesUpdate(count: dummyChannel.messages.count) {
            // Simulate successful backend channel creation
            env.channelUpdater!.update_onChannelCreated?(dummyChannel.channel.cid)

            // Simulate successful network call.
            env.channelUpdater!.update_completion?(.success(dummyChannel))
        }

        wait(for: [expectation], timeout: defaultTimeout)

        // Since initially the controller doesn't know it's final `cid`, it can't report correct initial values.
        // That's why we simulate delegate callbacks for initial values.
        // Assert that delegate gets initial values as callback
        let delegate = controller.delegate as? ControllerUpdateWaiter
        XCTAssertEqual(delegate?.didUpdateChannel?.cid, dummyChannel.channel.cid)
        XCTAssertEqual(controller.messages.count, dummyChannel.messages.count)
    }

    // MARK: - New channel creation tests

    func test_controller_reportsInitialValues_forNewChannel_ifChannelDoesntExistLocally() throws {
        // Create controller for the non-existent new DM channel
        setupControllerForNewMessageChannel(cid: channelId)

        // Simulate synchronize
        controller.synchronize()

        // Create dummy channel with messages
        let dummyChannel = dummyPayload(
            with: channelId,
            numberOfMessages: 10,
            members: [.dummy()]
        )

        // Simulate successful backend channel creation
        env.channelUpdater!.update_onChannelCreated?(dummyChannel.channel.cid)

        // Simulate new channel creation in DB
        writeAndWaitForMessageUpdates(count: dummyChannel.messages.count) { session in
            try session.saveChannel(payload: dummyChannel)
        }

        // Simulate successful network call
        env.channelUpdater!.update_completion?(.success(dummyPayload(with: .unique)))

        // Assert that initial reported values are correct
        XCTAssertEqual(controller.channel?.cid, dummyChannel.channel.cid)
        XCTAssertEqual(controller.messages.count, dummyChannel.messages.count)
    }

    func test_controller_reportsInitialValues_forNewChannel_ifChannelExistsLocally() throws {
        // Create dummy channel with messages
        let dummyChannel = dummyPayload(
            with: channelId,
            numberOfMessages: 10,
            members: [.dummy()]
        )

        // Simulate new channel creation in DB
        try client.databaseContainer.writeSynchronously { session in
            try session.saveChannel(payload: dummyChannel)
        }

        // Create controller for the existing new DM channel
        setupControllerForNewMessageChannel(cid: channelId)

        // Trigger DB observers for background mapping
        _ = controller.messages
        waitForInitialMessagesUpdate(count: 10)
        
        // Unlike new DM ChannelController, this ChannelController knows it's final `cid` so it should be able to fetch initial values
        // from DB, without the `synchronize` call
        // Assert that initial reported values are correct
        XCTAssertEqual(controller.channel?.cid, dummyChannel.channel.cid)
        XCTAssertTrue(controller.messages.count == dummyChannel.messages.count)
    }

    // MARK: - Updating channel

    func test_updateChannel_failsForNewChannels() throws {
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)

        // Simulate `updateChannel` call and assert the error is returned
        var error: Error? = try waitFor { completion in
            controller.updateChannel(name: .unique, imageURL: .unique(), team: nil, extraData: .init()) { error in
                completion(error)
            }
        }
        XCTAssert(error is ClientError.ChannelNotCreatedYet)

        // Simulate successful backend channel creation
        env.channelUpdater!.update_onChannelCreated?(query.cid!)

        // Simulate `updateChannel` call and assert no error is returned
        error = try waitFor { completion in
            controller.updateChannel(name: .unique, imageURL: .unique(), team: nil, extraData: .init()) { error in
                completion(error)
            }
            env.channelUpdater!.updateChannel_completion?(nil)
        }
        XCTAssertNil(error)
    }

    func test_updateChannel_callsChannelUpdater() {
        // Simulate `updateChannel` call and catch the completion
        nonisolated(unsafe) var completionCalled = false
        controller.updateChannel(
            name: .unique,
            imageURL: .unique(),
            team: .unique,
            autoTranslationLanguages: [.english],
            extraData: .init()
        ) { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Assert payload is passed to `channelUpdater`, completion is not called yet
        XCTAssertEqual(env.channelUpdater!.updateChannel_arguments?.autoTranslationLanguages, [.english])

        // Simulate successful update
        env.channelUpdater!.updateChannel_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.updateChannel_completion = nil

        // Assert completion is called
        AssertAsync.willBeTrue(completionCalled)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }

    func test_updateChannel_propagesErrorFromUpdater() {
        // Simulate `updateChannel` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.updateChannel(name: .unique, imageURL: .unique(), team: .unique, extraData: .init()) {
            completionCalledError = $0
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.updateChannel_completion?(testError)

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
    }

    // MARK: - Channel partial update

    func test_partialChannelUpdate_failsForNewChannels() throws {
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)

        nonisolated(unsafe) var receivedError: Error?
        let expectation = self.expectation(description: "partialChannelUpdate completes")
        controller.partialChannelUpdate { error in
            receivedError = error
            expectation.fulfill()
        }

        waitForExpectations(timeout: defaultTimeout)
        XCTAssert(receivedError is ClientError.ChannelNotCreatedYet)
    }

    func test_partialChannelUpdate_propagatesSuccess() throws {
        let name = "Jason Bourne"
        let imageURL: URL? = nil
        let team = "team-one"
        let members: Set<UserId> = ["member1", "member2"]
        let invites: Set<UserId> = ["invite1"]
        let extraData: [String: RawJSON] = ["scope": "test"]
        let unsetProperties: [String] = ["user.id", "channel_store"]

        nonisolated(unsafe) var receivedError: Error?
        let expectation = self.expectation(description: "partialChannelUpdate completes")
        controller.partialChannelUpdate(
            name: name,
            imageURL: imageURL,
            team: team,
            members: members,
            invites: invites,
            extraData: extraData,
            unsetProperties: unsetProperties
        ) { error in
            receivedError = error
            expectation.fulfill()
        }

        let updater = try XCTUnwrap(env.channelUpdater)

        // Simulate successful update
        updater.partialChannelUpdate_completion?(nil)
        updater.partialChannelUpdate_completion = nil

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertEqual(updater.partialChannelUpdate_arguments?.name, name)
        XCTAssertEqual(updater.partialChannelUpdate_arguments?.imageURL, imageURL)
        XCTAssertEqual(updater.partialChannelUpdate_arguments?.team, team)
        XCTAssertEqual(updater.partialChannelUpdate_arguments?.members, members)
        XCTAssertEqual(updater.partialChannelUpdate_arguments?.invites, invites)
        XCTAssertEqual(updater.partialChannelUpdate_arguments?.extraData, extraData)
        XCTAssertEqual(updater.partialChannelUpdate_unsetProperties, unsetProperties)
        XCTAssertNil(receivedError)
    }

    func test_partialChannelUpdate_propagatesError() throws {
        nonisolated(unsafe) var receivedError: Error?
        let expectation = self.expectation(description: "partialChannelUpdate completes")
        controller.partialChannelUpdate(
            name: .unique,
            imageURL: .unique(),
            team: .unique,
            members: [],
            invites: [],
            extraData: [:],
            unsetProperties: []
        ) { error in
            receivedError = error
            expectation.fulfill()
        }

        let updater = try XCTUnwrap(env.channelUpdater)

        // Simulate failed update
        let testError = TestError()
        updater.partialChannelUpdate_completion?(testError)
        updater.partialChannelUpdate_completion = nil

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertEqual(receivedError, testError)
    }

    // MARK: - Muting channel

    func test_muteChannel_failsForNewChannels() throws {
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)

        // Simulate `muteChannel` call and assert error is returned
        var error: Error? = try waitFor { completion in
            controller.muteChannel { error in
                completion(error)
            }
        }
        XCTAssert(error is ClientError.ChannelNotCreatedYet)

        // Simulate successful backend channel creation
        env.channelUpdater!.update_onChannelCreated?(query.cid!)

        // Simulate `muteChannel` call and assert no error is returned
        error = try waitFor { completion in
            controller.muteChannel { error in
                completion(error)
            }
            env.channelUpdater!.muteChannel_completion?(nil)
        }

        XCTAssertNil(error)
    }
    
    func test_muteChannelWithExpiration_failsForNewChannels() throws {
        let expiration = 1_000_000
        
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)

        // Simulate `muteChannel` call and assert error is returned
        var error: Error? = try waitFor { completion in
            controller.muteChannel(expiration: expiration) { error in
                completion(error)
            }
        }
        XCTAssert(error is ClientError.ChannelNotCreatedYet)

        // Simulate successful backend channel creation
        env.channelUpdater!.update_onChannelCreated?(query.cid!)

        // Simulate `muteChannel` call and assert no error is returned
        error = try waitFor { completion in
            controller.muteChannel(expiration: expiration) { error in
                completion(error)
            }
            env.channelUpdater!.muteChannel_completion?(nil)
        }

        XCTAssertNil(error)
    }

    func test_muteChannel_callsChannelUpdater() {
        // Simulate `muteChannel` call and catch the completion
        nonisolated(unsafe) var completionCalled = false
        controller.muteChannel { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Assert cid and muted state are passed to `channelUpdater`, completion is not called yet
        XCTAssertEqual(env.channelUpdater!.muteChannel_cid, channelId)
        XCTAssertFalse(completionCalled)

        // Simulate successful update
        env.channelUpdater!.muteChannel_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.muteChannel_completion = nil

        // Assert completion is called
        AssertAsync.willBeTrue(completionCalled)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }
    
    func test_muteChannelWithExpiration_callsChannelUpdater() {
        let expiration = 1_000_000
        
        // Simulate `muteChannel` call and catch the completion
        nonisolated(unsafe) var completionCalled = false
        controller.muteChannel(expiration: expiration) { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Assert cid, muted state and expiration are passed to `channelUpdater`, completion is not called yet
        XCTAssertEqual(env.channelUpdater!.muteChannel_cid, channelId)
        XCTAssertEqual(env.channelUpdater!.muteChannel_expiration, expiration)
        XCTAssertFalse(completionCalled)

        // Simulate successful update
        env.channelUpdater!.muteChannel_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.muteChannel_completion = nil

        // Assert completion is called
        AssertAsync.willBeTrue(completionCalled)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }

    func test_muteChannel_propagatesErrorFromUpdater() {
        // Simulate `muteChannel` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.muteChannel {
            completionCalledError = $0
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.muteChannel_completion?(testError)

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
    }
    
    func test_muteChannelWithExpiration_propagatesErrorFromUpdater() {
        let expiration = 1_000_000
        
        // Simulate `muteChannel` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.muteChannel(expiration: expiration) {
            completionCalledError = $0
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.muteChannel_completion?(testError)

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
    }

    // MARK: - Unmuting channel

    func test_unmuteChannel_failsForNewChannels() throws {
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)

        // Simulate `unmuteChannel` call and assert error is returned
        var error: Error? = try waitFor { completion in
            controller.muteChannel { error in
                completion(error)
            }
        }
        XCTAssert(error is ClientError.ChannelNotCreatedYet)

        // Simulate successful backend channel creation
        env.channelUpdater!.update_onChannelCreated?(query.cid!)

        // Simulate `unmuteChannel` call and assert no error is returned
        error = try waitFor { completion in
            controller.unmuteChannel { error in
                completion(error)
            }
            env.channelUpdater!.unmuteChannel_completion?(nil)
        }

        XCTAssertNil(error)
    }

    func test_unmuteChannel_callsChannelUpdater() {
        // Simulate `unmuteChannel` call and catch the completion
        nonisolated(unsafe) var completionCalled = false
        controller.unmuteChannel { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Assert cid and muted state are passed to `channelUpdater`, completion is not called yet
        XCTAssertEqual(env.channelUpdater!.unmuteChannel_cid, channelId)
        XCTAssertFalse(completionCalled)

        // Simulate successful update
        env.channelUpdater!.unmuteChannel_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.unmuteChannel_completion = nil

        // Assert completion is called
        AssertAsync.willBeTrue(completionCalled)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }

    func test_unmuteChannel_propagatesErrorFromUpdater() {
        // Simulate `unmuteChannel` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.unmuteChannel {
            completionCalledError = $0
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.unmuteChannel_completion?(testError)

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
    }
    
    // MARK: - Archiving and Unarchiving Channels
    
    func test_archive_callsChannelUpdater() throws {
        let currentUserId = UserId.unique
        client.currentUserId_mock = currentUserId
        
        env.memberUpdater!.partialUpdate_completion_result = .success(
            ChatChannelMember.mock(
                id: currentUserId,
                archivedAt: .unique
            )
        )
        let resultingError = try waitFor { done in
            controller.archive { error in
                done(error)
            }
        }
        XCTAssertNil(resultingError)
        XCTAssertEqual(channelId, env.memberUpdater!.partialUpdate_cid)
        XCTAssertEqual(currentUserId, env.memberUpdater!.partialUpdate_userId)
        XCTAssertEqual(nil, env.memberUpdater!.partialUpdate_request?.unset)
        XCTAssertEqual(["archived": .bool(true)], env.memberUpdater!.partialUpdate_request?.set)
    }
    
    func test_unarchive_callsChannelUpdater() throws {
        let currentUserId = UserId.unique
        client.currentUserId_mock = currentUserId
        
        env.memberUpdater!.partialUpdate_completion_result = .success(
            ChatChannelMember.mock(
                id: currentUserId,
                archivedAt: .unique
            )
        )
        let resultingError = try waitFor { done in
            controller.unarchive { error in
                done(error)
            }
        }
        XCTAssertNil(resultingError)
        XCTAssertEqual(channelId, env.memberUpdater!.partialUpdate_cid)
        XCTAssertEqual(currentUserId, env.memberUpdater!.partialUpdate_userId)
        XCTAssertEqual(["archived"], env.memberUpdater!.partialUpdate_request?.unset)
        XCTAssertEqual(nil, env.memberUpdater!.partialUpdate_request?.set)
    }
    
    func test_archive_propagatesErrorFromUpdater() throws {
        client.currentUserId_mock = .unique
        let expectedError = TestError()
        
        env.memberUpdater!.partialUpdate_completion_result = .failure(expectedError)
        let resultingError = try waitFor { done in
            controller.archive { error in
                done(error)
            }
        }
        XCTAssertEqual(expectedError, resultingError as? TestError, resultingError?.localizedDescription ?? "")
        XCTAssertEqual(channelId, env.memberUpdater!.partialUpdate_cid)
        XCTAssertEqual(client.currentUserId, env.memberUpdater!.partialUpdate_userId)
        XCTAssertEqual(nil, env.memberUpdater!.partialUpdate_request?.unset)
        XCTAssertEqual(["archived": .bool(true)], env.memberUpdater!.partialUpdate_request?.set)
    }
    
    func test_unarchive_propagatesErrorFromUpdater() throws {
        client.currentUserId_mock = .unique
        let expectedError = TestError()
        
        env.memberUpdater!.partialUpdate_completion_result = .failure(expectedError)
        let resultingError = try waitFor { done in
            controller.unarchive { error in
                done(error)
            }
        }
        XCTAssertEqual(expectedError, resultingError as? TestError, resultingError?.localizedDescription ?? "")
        XCTAssertEqual(channelId, env.memberUpdater!.partialUpdate_cid)
        XCTAssertEqual(client.currentUserId, env.memberUpdater!.partialUpdate_userId)
        XCTAssertEqual(["archived"], env.memberUpdater!.partialUpdate_request?.unset)
        XCTAssertEqual(nil, env.memberUpdater!.partialUpdate_request?.set)
    }

    // MARK: - Deleting channel

    func test_deleteChannel_failsForNewChannels() throws {
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)

        // Simulate `deleteChannel` call and assert error is returned
        var error: Error? = try waitFor { completion in
            controller.deleteChannel { error in
                completion(error)
            }
        }
        XCTAssert(error is ClientError.ChannelNotCreatedYet)

        // Simulate successful backend channel creation
        env.channelUpdater!.update_onChannelCreated?(query.cid!)

        // Simulate `deleteChannel` call and assert no error is returned
        error = try waitFor { completion in
            env.channelUpdater?.deleteChannel_completion_result = .success(())
            controller.deleteChannel { error in
                completion(error)
            }
            env.channelUpdater!.deleteChannel_completion?(nil)
        }

        XCTAssertNil(error)
    }

    func test_deleteChannel_callsChannelUpdater() {
        // Simulate `deleteChannel` calls and catch the completion
        nonisolated(unsafe) var completionCalled = false
        controller.deleteChannel { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Completion shouldn't be called yet
        XCTAssertFalse(completionCalled)
        XCTAssertEqual(env.channelUpdater?.deleteChannel_cid, channelId)

        // Simulate successful update
        env.channelUpdater?.deleteChannel_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.deleteChannel_completion = nil

        // Completion should be called
        AssertAsync.willBeTrue(completionCalled)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }

    func test_deleteChannel_callsChannelUpdaterWithError() {
        // Simulate `muteChannel` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.deleteChannel {
            completionCalledError = $0
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.deleteChannel_completion?(testError)

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
    }

    // MARK: - Truncating channel

    func test_truncateChannel_failsForNewChannels() throws {
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)

        // Simulate `truncateChannel` call and assert error is returned
        var error: Error? = try waitFor { completion in
            controller.truncateChannel { error in
                completion(error)
            }
        }
        XCTAssert(error is ClientError.ChannelNotCreatedYet)

        // Simulate successful backend channel creation
        env.channelUpdater!.update_onChannelCreated?(query.cid!)

        // Simulate `truncateChannel` call and assert no error is returned
        error = try waitFor { completion in
            controller.truncateChannel { error in
                completion(error)
            }
            env.channelUpdater!.truncateChannel_completion?(nil)
        }

        XCTAssertNil(error)
    }

    func test_truncateChannel_callsChannelUpdater() {
        // Simulate `truncateChannel` calls and catch the completion
        nonisolated(unsafe) var completionCalled = false
        controller.truncateChannel { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Completion shouldn't be called yet
        XCTAssertFalse(completionCalled)
        XCTAssertEqual(env.channelUpdater?.truncateChannel_cid, channelId)

        // Simulate successful update
        env.channelUpdater?.truncateChannel_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.truncateChannel_completion = nil

        // Completion should be called
        AssertAsync.willBeTrue(completionCalled)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }

    func test_truncateChannel_withSystemMessage_passesExtraDataToChannelUpdater() {
        let systemMessage = SystemMessage(text: "Channel truncated", extraData: ["warning": .bool(true)])

        // Simulate `truncateChannel` call with a system message carrying extra data
        controller.truncateChannel(systemMessage: systemMessage) { error in
            XCTAssertNil(error)
        }

        // Assert the system message with its extra data is passed to the updater
        XCTAssertEqual(env.channelUpdater?.truncateChannel_systemMessageModel, systemMessage)
        XCTAssertEqual(env.channelUpdater?.truncateChannel_systemMessageModel?.extraData, ["warning": .bool(true)])

        // Simulate successful update
        env.channelUpdater?.truncateChannel_completion?(nil)
    }

    func test_truncateChannel_callsChannelUpdaterWithError() {
        // Simulate `truncateChannel` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.truncateChannel {
            completionCalledError = $0
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.truncateChannel_completion?(testError)

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
    }

    // MARK: - Hiding channel

    func test_hideChannel_failsForNewChannels() throws {
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)

        // Simulate `hideChannel` call and assert error is returned
        var error: Error? = try waitFor { completion in
            controller.hideChannel { error in
                completion(error)
            }
        }
        XCTAssert(error is ClientError.ChannelNotCreatedYet)

        // Simulate successful backend channel creation
        env.channelUpdater!.update_onChannelCreated?(query.cid!)

        // Simulate `hideChannel` call and assert no error is returned
        error = try waitFor { completion in
            controller.hideChannel { error in
                completion(error)
            }
            env.channelUpdater!.hideChannel_completion?(nil)
        }

        XCTAssertNil(error)
    }

    func test_hideChannel_callsChannelUpdater() {
        // Simulate `hideChannel` calls and catch the completion
        nonisolated(unsafe) var completionCalled = false
        controller.hideChannel(clearHistory: false) { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Completion shouldn't be called yet
        XCTAssertFalse(completionCalled)
        XCTAssertEqual(env.channelUpdater?.hideChannel_cid, channelId)
        XCTAssertEqual(env.channelUpdater?.hideChannel_clearHistory, false)

        // Simulate successful update
        env.channelUpdater?.hideChannel_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.hideChannel_completion = nil

        // Completion should be called
        AssertAsync.willBeTrue(completionCalled)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }

    func test_hideChannel_callsChannelUpdaterWithError() {
        // Simulate `hideChannel` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.hideChannel(clearHistory: false) {
            completionCalledError = $0
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.hideChannel_completion?(testError)

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
    }

    // MARK: - Showing channel

    func test_showChannel_failsForNewChannels() throws {
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)

        // Simulate `showChannel` call and assert error is returned
        var error: Error? = try waitFor { completion in
            controller.showChannel { error in
                completion(error)
            }
        }
        XCTAssert(error is ClientError.ChannelNotCreatedYet)

        // Simulate successful backend channel creation
        env.channelUpdater!.update_onChannelCreated?(query.cid!)

        // Simulate `showChannel` call and assert no error is returned
        error = try waitFor { completion in
            controller.showChannel { error in
                completion(error)
            }
            env.channelUpdater!.showChannel_completion?(nil)
        }

        XCTAssertNil(error)
    }

    func test_showChannel_callsChannelUpdater() {
        // Simulate `showChannel` calls and catch the completion
        nonisolated(unsafe) var completionCalled = false
        controller.showChannel { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Completion shouldn't be called yet
        XCTAssertFalse(completionCalled)
        XCTAssertEqual(env.channelUpdater?.showChannel_cid, channelId)

        // Simulate successful update
        env.channelUpdater?.showChannel_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.showChannel_completion = nil

        // Completion should be called
        AssertAsync.willBeTrue(completionCalled)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }

    func test_showChannel_callsChannelUpdaterWithError() {
        // Simulate `showChannel` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.showChannel {
            completionCalledError = $0
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.showChannel_completion?(testError)

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
    }

    // MARK: - `loadPreviousMessages`

    func test_loadPreviousMessages_callsChannelUpdater() throws {
        let channel = try setupChannel(channelPayload: dummyPayload(with: channelId, numberOfMessages: 1))
        let messageId = channel.messages.first?.id

        nonisolated(unsafe) var completionCalled = false
        controller.loadPreviousMessages(before: messageId, limit: 25) { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Completion shouldn't be called yet
        XCTAssertFalse(completionCalled)
        // Assert correct `MessagesPagination` is created
        XCTAssertEqual(
            env!.channelUpdater?.update_channelQuery?.pagination,
            MessagesPagination(pageSize: 25, parameter: .lessThan(messageId!))
        )

        // Simulate successful update
        let channelPayload = dummyPayload(
            with: .unique,
            numberOfMessages: 5
        )
        env.channelUpdater?.update_completion?(.success(channelPayload))

        // Completion should be called
        AssertAsync.willBeTrue(completionCalled)
    }

    func test_loadPreviousMessages_whenHasLoadedAllPreviousMessages_dontCallChannelUpdater() throws {
        env.channelUpdater?.mockPaginationState.hasLoadedAllPreviousMessages = true

        let exp = expectation(description: "should still call the completion block")
        controller.loadPreviousMessages(before: .unique, limit: 5) { error in
            XCTAssertNil(error)
            exp.fulfill()
        }

        env.channelUpdater?
            .update_completion?(.success(dummyPayload(
                with: .unique,
                numberOfMessages: 1
            )))

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertEqual(env.channelUpdater?.update_callCount, 0)
    }

    func test_loadPreviousMessages_whenIsLoadingPreviousMessages_shouldNotCallChannelUpdater() throws {
        env.channelUpdater?.mockPaginationState.isLoadingPreviousMessages = true

        let exp = expectation(description: "should still call the completion block")
        controller.loadPreviousMessages(before: .unique, limit: 5) { error in
            XCTAssertNil(error)
            exp.fulfill()
        }

        env.channelUpdater?
            .update_completion?(.success(dummyPayload(
                with: .unique,
                numberOfMessages: 1
            )))

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertEqual(env.channelUpdater?.update_callCount, 0)
    }

    func test_loadPreviousMessages_throwsError_on_emptyMessages() throws {
        // Simulate `loadPreviousMessages` call and assert error is returned
        let error: Error? = try waitFor { completion in
            controller.loadPreviousMessages { error in
                completion(error)
            }
        }
        XCTAssert(error is ClientError.ChannelEmptyMessages)
    }

    func test_loadPreviousMessages_callsChannelUpdaterWithError() throws {
        try setupChannel(channelPayload: dummyPayload(with: channelId, numberOfMessages: 1))

        // Simulate `loadPreviousMessages` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.loadPreviousMessages(before: .unique) {
            completionCalledError = $0
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.update_completion?(.failure(testError))

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
    }

    func test_loadPreviousMessages_usesPassedMessageId() throws {
        let expectation = self.expectation(description: "synchronize completes")
        controller.synchronize { error in
            XCTAssertNil(error)
            expectation.fulfill()
        }

        // Generate messages bigger than pageSize (25)
        let messages: [MessagePayload] = MessagePayload.multipleDummies(amount: 30)
        let payload = ChannelPayload.dummy(messages: messages)
        env.channelUpdater?.update_completion?(.success(payload))

        waitForExpectations(timeout: defaultTimeout)

        let expectation2 = self.expectation(description: "loadPreviousMessage completes")
        nonisolated(unsafe) var receivedError: Error?
        controller.loadPreviousMessages(before: "3") { error in
            receivedError = error
            expectation2.fulfill()
        }

        let error = TestError()
        env.channelUpdater!.update_completion?(.failure(error))

        waitForExpectations(timeout: defaultTimeout)

        let paginationParameter = env.channelUpdater?.update_channelQuery?.pagination?.parameter
        guard case let .lessThan(paginationMessageId) = paginationParameter else {
            XCTFail("Missing pagination parameter")
            return
        }
        XCTAssertEqual(paginationMessageId, "3")
        XCTAssertEqual(receivedError, error)
    }

    func test_loadPreviousMessages_usesLastFetchedId() throws {
        let lastFetchedId = MessageId.unique
        env.channelUpdater?.mockPaginationState.oldestFetchedMessage = .dummy(messageId: lastFetchedId)

        let exp = expectation(description: "loadPreviousMessage completes")
        nonisolated(unsafe) var receivedError: Error?
        controller.loadPreviousMessages { error in
            receivedError = error
            exp.fulfill()
        }

        let error = TestError()
        env.channelUpdater!.update_completion?(.failure(error))

        waitForExpectations(timeout: defaultTimeout)

        let paginationParameter = env.channelUpdater?.update_channelQuery?.pagination?.parameter
        guard case let .lessThan(paginationMessageId) = paginationParameter else {
            XCTFail("Missing pagination parameter")
            return
        }
        XCTAssertEqual(paginationMessageId, lastFetchedId)
        XCTAssertEqual(receivedError, error)
    }

    func test_loadPreviousMessages_usesLastLocalId_whenThereIsNot_lastFetchedId() throws {
        // We purposefully don't perform a synchronize. We are trying to simulate a case where a synchronize call fails.
        // We store some messages in the database so those can be used to try to paginate.
        let oldestPendingId = "oldest-pending"
        let newestId = "newest-notpending"
        let messages: [MessagePayload] = [
            .dummy(
                messageId: oldestPendingId,
                authorUserId: "1",
                updatedAt: Date().addingTimeInterval(100)
            ),
            .dummy(
                messageId: newestId,
                authorUserId: "1",
                updatedAt: Date()
            )
        ]
        let payload = dummyPayload(with: channelId, messages: messages)
        writeAndWaitForMessageUpdates(count: 2) { session in
            try session.saveChannel(payload: payload)
            let pendingMessage = session.message(id: oldestPendingId)
            pendingMessage?.localMessageState = .pendingSend
        }

        let error = TestError()
        nonisolated(unsafe) var receivedError: Error?

        let expectation2 = expectation(description: "loadPreviousMessage completes")
        controller.loadPreviousMessages { error in
            receivedError = error
            expectation2.fulfill()
        }

        env.channelUpdater!.update_completion?(.failure(error))

        waitForExpectations(timeout: defaultTimeout)

        let paginationParameter = env.channelUpdater?.update_channelQuery?.pagination?.parameter
        guard case let .lessThan(paginationMessageId) = paginationParameter else {
            XCTFail("Missing pagination parameter")
            return
        }

        // Should use the latest message in database that is also available on the server
        XCTAssertEqual(paginationMessageId, newestId)
        XCTAssertEqual(receivedError, error)
    }

    // MARK: - `loadNextMessages`

    func test_loadNextMessages() throws {
        var messageId: MessageId?

        // Create new channel with message in DB
        let channel = try setupChannel(channelPayload: dummyPayload(
            with: channelId,
            numberOfMessages: 20
        ), withAllNextMessagesLoaded: false)

        messageId = channel.messages.first?.id

        nonisolated(unsafe) var completionCalled = false
        controller.loadNextMessages(after: messageId, limit: 25) { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Completion shouldn't be called yet
        XCTAssertFalse(completionCalled)
        // Assert correct `MessagesPagination` is created
        AssertAsync.willBeEqual(
            env!.channelUpdater?.update_channelQuery?.pagination,
            MessagesPagination(pageSize: 25, parameter: .greaterThan(messageId!))
        )

        // Simulate successful update
        let channelPayload = dummyPayload(with: .unique, numberOfMessages: 5)
        env.channelUpdater?.update_completion?(.success(channelPayload))

        // Completion should be called
        AssertAsync.willBeTrue(completionCalled)
    }

    func test_loadNextMessages_whenEmptyMessages() throws {
        // Simulate `loadNextMessages` call and assert error is returned
        let error: Error? = try waitFor { completion in
            controller.loadNextMessages { error in
                completion(error)
            }
        }
        XCTAssert(error is ClientError.ChannelEmptyMessages)
    }

    func test_loadNextMessages_callsChannelUpdaterWithError() throws {
        try setupChannel(
            channelPayload: dummyPayload(with: channelId, numberOfMessages: 20),
            withAllNextMessagesLoaded: false
        )

        nonisolated(unsafe) var completionCalledError: Error?
        let exp = expectation(description: "load next messages completion called")
        controller.loadNextMessages(after: .unique) {
            completionCalledError = $0
            exp.fulfill()
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater?.update_completion?(.failure(testError))

        waitForExpectations(timeout: defaultTimeout)

        // Completion should be called with the error
        XCTAssertEqual(completionCalledError as? TestError, testError)
    }

    func test_loadNextMessages_whenHasLoadedAllNextMessages_shouldNotCallChannelUpdater() throws {
        // Create new channel
        try setupChannel(
            channelPayload: dummyPayload(with: channelId),
            withAllNextMessagesLoaded: true
        )

        let exp = expectation(description: "should still call the completion block")
        controller.loadNextMessages { error in
            XCTAssertNil(error)
            exp.fulfill()
        }

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertEqual(env.channelUpdater?.update_callCount, 0)
    }

    func test_loadNextMessages_whenIsLoadingNextMessages_shouldNotCallChannelUpdater() throws {
        env.channelUpdater?.mockPaginationState.isLoadingNextMessages = true
        env.channelUpdater?.mockPaginationState.hasLoadedAllNextMessages = false

        let exp = expectation(description: "should still call the completion block")
        controller.loadNextMessages(after: .unique) { error in
            XCTAssertNil(error)
            exp.fulfill()
        }
        waitForExpectations(timeout: defaultTimeout)
        XCTAssertEqual(env.channelUpdater?.update_callCount, 0)
    }

    func test_loadNextMessages_usesPassedMessageId() throws {
        try setupChannel(withAllNextMessagesLoaded: false)

        let exp = expectation(description: "loadNextMessage completes")
        nonisolated(unsafe) var receivedError: Error?
        controller.loadNextMessages(after: "3") { error in
            receivedError = error
            exp.fulfill()
        }

        let error = TestError()
        env.channelUpdater!.update_completion?(.failure(error))

        waitForExpectations(timeout: defaultTimeout)

        let paginationParameter = env.channelUpdater?.update_channelQuery?.pagination?.parameter
        guard case let .greaterThan(paginationMessageId) = paginationParameter else {
            XCTFail("Missing pagination parameter")
            return
        }
        XCTAssertEqual(paginationMessageId, "3")
        XCTAssertEqual(receivedError, error)
    }

    func test_loadNextMessages_usesLastFetchedId() throws {
        try setupChannel(withAllNextMessagesLoaded: false)

        let lastFetchedId = MessageId.unique
        env.channelUpdater?.mockPaginationState.newestFetchedMessage = .dummy(messageId: lastFetchedId)

        let exp = expectation(description: "loadNextMessage completes")
        nonisolated(unsafe) var receivedError: Error?
        controller.loadNextMessages { error in
            receivedError = error
            exp.fulfill()
        }

        let error = TestError()
        env.channelUpdater!.update_completion?(.failure(error))

        waitForExpectations(timeout: defaultTimeout)

        let paginationParameter = env.channelUpdater?.update_channelQuery?.pagination?.parameter
        guard case let .greaterThan(paginationMessageId) = paginationParameter else {
            XCTFail("Missing pagination parameter")
            return
        }
        XCTAssertEqual(paginationMessageId, lastFetchedId)
        XCTAssertEqual(receivedError, error)
    }

    // MARK: - Load messages around given message id.

    func test_loadPageAroundMessageId() throws {
        // Create dummy channel with messages
        let dummyChannel = dummyPayload(
            with: channelId,
            numberOfMessages: 10
        )
        let messageId: MessageId = .unique

        // Simulate new channel creation in DB
        try client.databaseContainer.writeSynchronously { session in
            try session.saveChannel(payload: dummyChannel)
        }

        nonisolated(unsafe) var completionCalled = false
        controller.loadPageAroundMessageId(messageId, limit: 5) { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Simulate successful update
        let expectedMessages: [MessagePayload] = [
            .dummy(),
            .dummy(),
            .dummy(),
            .dummy(),
            .dummy()
        ]
        env.channelUpdater?
            .update_completion?(.success(dummyPayload(
                with: .unique,
                messages: expectedMessages
            )))

        // Assert correct `MessagesPagination` is created
        let pagination = env!.channelUpdater?.update_channelQuery?.pagination
        XCTAssertEqual(pagination?.pageSize, 5)
        XCTAssertEqual(pagination?.parameter?.parameters as! [String: String], ["id_around": messageId])

        AssertAsync.willBeTrue(completionCalled)

        // Should not leak memory
        weak var weakController = controller
        controller = nil
        env.channelUpdater!.update_completion = nil
        AssertAsync.canBeReleased(&weakController)
    }

    func test_loadPageAroundMessageId_whenChannelNotYetCreated() throws {
        controller = ChatChannelController(
            channelQuery: .init(cid: channelId),
            channelListQuery: nil,
            client: client,
            isChannelAlreadyCreated: false
        )
        let exp = expectation(description: "load message around completes")
        controller.loadPageAroundMessageId(.unique, limit: 5) { error in
            XCTAssertNotNil(error)
            exp.fulfill()
        }

        waitForExpectations(timeout: defaultTimeout)
    }

    func test_loadPageAroundMessageId_whenRequestFails() throws {
        // Create dummy channel with messages
        let dummyChannel = dummyPayload(
            with: channelId,
            numberOfMessages: 10
        )
        let messageId: MessageId = .unique

        // Simulate new channel creation in DB
        try client.databaseContainer.writeSynchronously { session in
            try session.saveChannel(payload: dummyChannel)
        }

        let exp = expectation(description: "should complete load messages around")
        controller.loadPageAroundMessageId(messageId, limit: 5) { error in
            XCTAssertNotNil(error)
            exp.fulfill()
        }

        env.channelUpdater?.update_completion?(.failure(ClientError("fake")))

        waitForExpectations(timeout: defaultTimeout)
    }

    func test_loadPageAroundMessageId_whenIsLoadingMessagesAround_shouldNotCallChannelUpdater() throws {
        env.channelUpdater?.mockPaginationState.isLoadingMiddleMessages = true

        let exp = expectation(description: "should still call the completion block")
        controller.loadPageAroundMessageId(.unique) { error in
            XCTAssertNil(error)
            exp.fulfill()
        }
        waitForExpectations(timeout: defaultTimeout)
        XCTAssertEqual(env.channelUpdater?.update_callCount, 0)
    }

    // MARK: - loadFirstPage

    func test_loadFirstPage_shouldCallSynchronize_shouldChangeChannelQueryPagination() throws {
        // Create new channel
        try setupChannel(channelPayload: .dummy())

        let controller = ChatChannelController(
            channelQuery: .init(cid: channelId, paginationParameter: .around(.unique)),
            channelListQuery: nil,
            client: client,
            environment: env.environment
        )

        let exp = expectation(description: "loadFirstPage should complete")
        controller.loadFirstPage { _ in
            exp.fulfill()
        }

        env.channelUpdater?.update_completion?(.success(.dummy()))

        waitForExpectations(timeout: defaultTimeout)

        AssertAsync.willBeEqual(env.channelUpdater?.update_channelQuery?.pagination?.parameter, nil)
        AssertAsync.willBeEqual(env.channelUpdater?.update_callCount, 1)
    }

    // MARK: - Keystroke

    func test_keystroke() throws {
        let payload = dummyPayload(with: channelId, ownCapabilities: [ChannelCapability.sendTypingEvents.rawValue])
        writeAndWaitForMessageUpdates(count: payload.messages.count, channelChanges: true) { session in
            try session.saveChannel(payload: payload)
        }

        controller.sendKeystrokeEvent {
            XCTAssertNil($0)
        }
        wait(for: [env.eventSender!.keystroke_completion_expectation], timeout: defaultTimeout)
        env.eventSender!.keystroke_completion_expectation = XCTestExpectation()

        // Simulate `keystroke` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.sendKeystrokeEvent { completionCalledError = $0 }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Check keystroke cid.
        wait(for: [env.eventSender!.keystroke_completion_expectation], timeout: defaultTimeout)
        XCTAssertEqual(env.eventSender!.keystroke_cid, channelId)

        // Simulate failed update
        let testError = TestError()
        env.eventSender!.keystroke_completion!(testError)
        // Release reference of completion so we can deallocate stuff
        env.eventSender!.keystroke_completion = nil

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }

    func test_keystroke_withParentMessageId() throws {
        let payload = dummyPayload(with: channelId, ownCapabilities: [ChannelCapability.sendTypingEvents.rawValue])
        writeAndWaitForMessageUpdates(count: payload.messages.count, channelChanges: true) { session in
            try session.saveChannel(payload: payload)
        }

        let parentMessageId = MessageId.unique

        // Simulate `keystroke` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.sendKeystrokeEvent(parentMessageId: parentMessageId) { completionCalledError = $0 }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Check keystroke cid and parentMessageId.
        wait(for: [env.eventSender!.keystroke_completion_expectation], timeout: defaultTimeout)
        XCTAssertEqual(env.eventSender!.keystroke_cid, channelId)
        XCTAssertEqual(env.eventSender!.keystroke_parentMessageId, parentMessageId)

        // Simulate failed update
        let testError = TestError()
        env.eventSender!.keystroke_completion!(testError)
        // Release reference of completion so we can deallocate stuff
        env.eventSender!.keystroke_completion = nil

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }

    func test_startTyping() throws {
        let payload = dummyPayload(with: channelId, ownCapabilities: [ChannelCapability.sendTypingEvents.rawValue])
        writeAndWaitForMessageUpdates(count: payload.messages.count, channelChanges: true) { session in
            try session.saveChannel(payload: payload)
        }

        controller.sendStartTypingEvent {
            XCTAssertNil($0)
        }
        wait(for: [env.eventSender!.startTyping_completion_expectation], timeout: defaultTimeout)
        env.eventSender!.startTyping_completion_expectation = XCTestExpectation()

        // Simulate `startTyping` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.sendStartTypingEvent { completionCalledError = $0 }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Check `startTyping` cid.
        wait(for: [env.eventSender!.startTyping_completion_expectation], timeout: defaultTimeout)
        XCTAssertEqual(env.eventSender!.startTyping_cid, channelId)

        // Simulate failed update
        let testError = TestError()
        env.eventSender!.startTyping_completion!(testError)
        // Release reference of completion so we can deallocate stuff
        env.eventSender!.startTyping_completion = nil

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }

    func test_startTyping_withParentMessageId() throws {
        let payload = dummyPayload(with: channelId, ownCapabilities: [ChannelCapability.sendTypingEvents.rawValue])
        writeAndWaitForMessageUpdates(count: payload.messages.count, channelChanges: true) { session in
            try session.saveChannel(payload: payload)
        }

        let parentMessageId = MessageId.unique

        // Simulate `startTyping` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.sendStartTypingEvent(parentMessageId: parentMessageId) { completionCalledError = $0 }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil
        
        // Check `startTyping` cid and parentMessageId.
        wait(for: [env.eventSender!.startTyping_completion_expectation], timeout: defaultTimeout)
        XCTAssertEqual(env.eventSender!.startTyping_cid, channelId)
        XCTAssertEqual(env.eventSender!.startTyping_parentMessageId, parentMessageId)

        // Simulate failed update
        let testError = TestError()
        env.eventSender!.startTyping_completion!(testError)
        // Release reference of completion so we can deallocate stuff
        env.eventSender!.startTyping_completion = nil

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }

    func test_stopTyping() throws {
        let payload = dummyPayload(with: channelId, ownCapabilities: [ChannelCapability.sendTypingEvents.rawValue])
        writeAndWaitForMessageUpdates(count: payload.messages.count, channelChanges: true) { session in
            try session.saveChannel(payload: payload)
        }

        controller.sendStopTypingEvent {
            XCTAssertNil($0)
        }
        wait(for: [env.eventSender!.stopTyping_completion_expectation], timeout: defaultTimeout)
        env.eventSender!.stopTyping_completion_expectation = XCTestExpectation()
        
        // Simulate `stopTyping` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.sendStopTypingEvent { completionCalledError = $0 }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Check `stopTyping` cid.
        wait(for: [env.eventSender!.stopTyping_completion_expectation], timeout: defaultTimeout)
        XCTAssertEqual(env.eventSender!.stopTyping_cid, channelId)

        // Simulate failed update
        let testError = TestError()
        env.eventSender!.stopTyping_completion!(testError)
        // Release reference of completion so we can deallocate stuff
        env.eventSender!.stopTyping_completion = nil

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }

    func test_stopTyping_withParentMessageId() throws {
        let payload = dummyPayload(with: channelId, ownCapabilities: [ChannelCapability.sendTypingEvents.rawValue])
        writeAndWaitForMessageUpdates(count: payload.messages.count, channelChanges: true) { session in
            try session.saveChannel(payload: payload)
        }

        let parentMessageId = MessageId.unique

        // Simulate `stopTyping` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.sendStopTypingEvent(parentMessageId: parentMessageId) { completionCalledError = $0 }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Check `stopTyping` cid and parentMessageId.
        wait(for: [env.eventSender!.stopTyping_completion_expectation], timeout: defaultTimeout)
        XCTAssertEqual(env.eventSender!.stopTyping_cid, channelId)
        XCTAssertEqual(env.eventSender!.stopTyping_parentMessageId, parentMessageId)

        // Simulate failed update
        let testError = TestError()
        env.eventSender!.stopTyping_completion!(testError)
        // Release reference of completion so we can deallocate stuff
        env.eventSender!.stopTyping_completion = nil

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }

    func test_sendKeystrokeEvent_whenTypingEventsAreDisabled_doesNothing() throws {
        let payload = dummyPayload(with: channelId, ownCapabilities: [])
        writeAndWaitForMessageUpdates(count: payload.messages.count, channelChanges: true) { session in
            try session.saveChannel(payload: payload)
        }

        nonisolated(unsafe) var completionCalled = false

        let error: Error? = try waitFor { completion in
            controller.sendKeystrokeEvent {
                completionCalled = true
                completion($0)
            }
        }

        XCTAssertTrue(completionCalled)
        XCTAssertNil(error)
    }

    func test_sendStartTypingEvent_whenTypingEventsAreDisabled_errors() throws {
        let payload = dummyPayload(with: channelId, ownCapabilities: [])
        writeAndWaitForMessageUpdates(count: payload.messages.count, channelChanges: true) { session in
            try session.saveChannel(payload: payload)
        }

        nonisolated(unsafe) var completionCalled = false

        let error: Error? = try waitFor { completion in
            controller.sendStartTypingEvent {
                completionCalled = true
                completion($0)
            }
        }

        XCTAssertTrue(completionCalled)
        XCTAssertNotNil(error)

        guard let channelFeatureError = error as? ClientError.ChannelFeatureDisabled else {
            XCTFail()
            return
        }

        XCTAssertEqual(channelFeatureError.localizedDescription, "Channel feature: typing events is disabled for this channel.")
    }

    func test_sendStopTypingEvent_whenTypingEventsAreDisabled_errors() throws {
        let payload = dummyPayload(with: channelId, ownCapabilities: [])
        writeAndWaitForMessageUpdates(count: payload.messages.count, channelChanges: true) { session in
            try session.saveChannel(payload: payload)
        }

        nonisolated(unsafe) var completionCalled = false

        let error: Error? = try waitFor { completion in
            controller.sendStopTypingEvent {
                completionCalled = true
                completion($0)
            }
        }

        XCTAssertTrue(completionCalled)
        XCTAssertNotNil(error)

        guard let channelFeatureError = error as? ClientError.ChannelFeatureDisabled else {
            XCTFail()
            return
        }

        XCTAssertEqual(channelFeatureError.localizedDescription, "Channel feature: typing events is disabled for this channel.")
    }

    func test_sendKeystrokeEvent_whenChannelIsNotLoaded_doesNotSend() throws {
        // Do not save a channel, so the controller's channel is `nil` and capabilities are unknown.
        nonisolated(unsafe) var completionCalled = false

        let error: Error? = try waitFor { completion in
            controller.sendKeystrokeEvent {
                completionCalled = true
                completion($0)
            }
        }

        XCTAssertTrue(completionCalled)
        XCTAssertNil(error)
        // The event sender is built lazily only when an event is actually sent, so a `nil` sender confirms no send happened.
        XCTAssertNil(env.eventSender?.keystroke_cid)
    }

    func test_sendStartTypingEvent_whenChannelIsNotLoaded_errors() throws {
        // Do not save a channel, so the controller's channel is `nil` and capabilities are unknown.
        nonisolated(unsafe) var completionCalled = false

        let error: Error? = try waitFor { completion in
            controller.sendStartTypingEvent {
                completionCalled = true
                completion($0)
            }
        }

        XCTAssertTrue(completionCalled)
        XCTAssertTrue(error is ClientError.ChannelFeatureDisabled)
        XCTAssertNil(env.eventSender?.startTyping_cid)
    }

    func test_sendStopTypingEvent_whenChannelIsNotLoaded_errors() throws {
        // Do not save a channel, so the controller's channel is `nil` and capabilities are unknown.
        nonisolated(unsafe) var completionCalled = false

        let error: Error? = try waitFor { completion in
            controller.sendStopTypingEvent {
                completionCalled = true
                completion($0)
            }
        }

        XCTAssertTrue(completionCalled)
        XCTAssertTrue(error is ClientError.ChannelFeatureDisabled)
        XCTAssertNil(env.eventSender?.stopTyping_cid)
    }

    func test_keystroke_keepsControllerAlive() throws {
        // Save channel with typing events enabled to database
        writeAndWaitForMessageUpdates(count: 1, channelChanges: true) {
            try $0.saveChannel(
                payload: self.dummyPayload(
                    with: self.channelId,
                    ownCapabilities: [ChannelCapability.sendTypingEvents.rawValue]
                )
            )
        }

        // Simulate `sendKeystrokeEvent` call.
        controller.sendKeystrokeEvent()

        // Create a weak ref and release a controller.
        let weakController = { [weak controller] in controller }
        controller = nil

        // Assert controller is kept alive
        AssertAsync.staysTrue(weakController() != nil)
    }

    func test_startTyping_keepsControllerAlive() throws {
        // Save channel with typing events enabled to database
        writeAndWaitForMessageUpdates(count: 1, channelChanges: true) {
            try $0.saveChannel(
                payload: self.dummyPayload(
                    with: self.channelId,
                    ownCapabilities: [ChannelCapability.sendTypingEvents.rawValue]
                )
            )
        }

        // Simulate `sendStartTypingEvent` call.
        controller.sendStartTypingEvent()

        // Create a weak ref and release a controller.
        let weakController = { [weak controller] in controller }
        controller = nil

        // Assert controller is kept alive
        AssertAsync.staysTrue(weakController() != nil)
    }

    func test_stopTyping_keepsControllerAlive() throws {
        // Save channel with typing events enabled to database
        writeAndWaitForMessageUpdates(count: 1, channelChanges: true) {
            try $0.saveChannel(
                payload: self.dummyPayload(
                    with: self.channelId,
                    ownCapabilities: [ChannelCapability.sendTypingEvents.rawValue]
                )
            )
        }

        // Simulate `sendStopTypingEvent` call.
        controller.sendStopTypingEvent()

        // Create a weak ref and release a controller.
        let weakController = { [weak controller] in controller }
        controller = nil

        // Assert controller is kept alive
        AssertAsync.staysTrue(weakController() != nil)
    }

    // MARK: - Message sending

    func test_createNewMessage_callsChannelUpdater() {
        let newMessage = ChatMessage.mock()

        // New message values
        let text: String = .unique
        let extraData: [String: RawJSON] = [:]
        let attachments: [AnyAttachmentPayload] = [
            .init(payload: TestAttachmentPayload.unique),
            .mockImage,
            .mockFile
        ]
        let quotedMessageId: MessageId = .unique
        let pin = MessagePinning(expirationDate: .unique)
        let skipPush = true
        let skipEnrichUrl = false

        // Simulate `createNewMessage` calls and catch the completion
        nonisolated(unsafe) var completionCalled = false
        controller.createNewMessage(
            text: text,
            pinning: pin,
            attachments: attachments,
            quotedMessageId: quotedMessageId,
            skipPush: skipPush,
            skipEnrichUrl: skipEnrichUrl,
            extraData: extraData
        ) { result in
            AssertResultSuccess(result, newMessage.id)
            completionCalled = true
        }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Completion shouldn't be called yet
        XCTAssertFalse(completionCalled)
        XCTAssertEqual(env.channelUpdater?.createNewMessage_cid, channelId)
        XCTAssertEqual(env.channelUpdater?.createNewMessage_text, text)
        //        XCTAssertEqual(env.channelUpdater?.createNewMessage_command, command)
        //        XCTAssertEqual(env.channelUpdater?.createNewMessage_arguments, arguments)
        XCTAssertEqual(env.channelUpdater?.createNewMessage_extraData, extraData)
        XCTAssertEqual(env.channelUpdater?.createNewMessage_attachments, attachments)
        XCTAssertEqual(env.channelUpdater?.createNewMessage_quotedMessageId, quotedMessageId)
        XCTAssertEqual(env.channelUpdater?.createNewMessage_skipPush, skipPush)
        XCTAssertEqual(env.channelUpdater?.createNewMessage_skipEnrichUrl, skipEnrichUrl)
        XCTAssertEqual(env.channelUpdater?.createNewMessage_pinning?.expirationDate, pin.expirationDate!)

        // Simulate successful update
        env.channelUpdater?.createNewMessage_completion?(.success(newMessage))
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.createNewMessage_completion = nil

        // Completion should be called
        AssertAsync.willBeTrue(completionCalled)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }

    func test_createNewMessage_failsForNewChannels() throws {
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)

        // Simulate `createNewMessage` call and assert error is returned
        let result: Result<MessageId, Error> = try waitFor { completion in
            controller.createNewMessage(
                text: .unique,
//                command: .unique,
//                arguments: .unique,
                extraData: [:]
            ) { result in
                completion(result)
            }
        }

        if case let .failure(error) = result {
            XCTAssert(error is ClientError.ChannelNotCreatedYet)
        } else {
            XCTFail("Expected .failure but received \(result)")
        }
    }

    // MARK: - Deferred Channel Creation

    private func makeDeferredChannelInput(
        name: String? = nil,
        members: Set<UserId> = [.unique, .unique]
    ) -> ChannelInput {
        ChannelInput(
            name: name,
            imageURL: nil,
            team: nil,
            members: members,
            invites: [],
            filterTags: [],
            extraData: [:]
        )
    }

    func test_deferredSynchronize_whenNotStoredLocally_queriesExistingChannelWithoutCreatingOrTracking() throws {
        let query = ChannelQuery(
            type: .messaging,
            id: nil,
            channelInput: makeDeferredChannelInput()
        )
        let deferredController = ChatChannelController(
            channelQuery: query,
            channelListQuery: nil,
            client: client,
            environment: env.environment,
            isChannelAlreadyCreated: false,
            createsChannelOnFirstMessage: true
        )

        let exp = expectation(description: "synchronize completes")
        nonisolated(unsafe) var syncError: Error?
        deferredController.synchronize { error in
            syncError = error
            exp.fulfill()
        }

        XCTAssertEqual(env.channelUpdater?.findExistingChannel_callCount, 1)
        XCTAssertEqual(env.channelUpdater?.update_callCount, 0)
        XCTAssertTrue(client.syncRepository.activeChannelControllers.allObjects.isEmpty)

        env.channelUpdater?.findExistingChannel_completion?(.success(nil))
        waitForExpectations(timeout: defaultTimeout)

        XCTAssertNil(syncError)
        XCTAssertFalse(deferredController.isChannelCreated)
        XCTAssertNil(deferredController.cid)
        XCTAssertEqual(deferredController.state, DataController.State.remoteDataFetched)
        XCTAssertTrue(client.syncRepository.activeChannelControllers.allObjects.isEmpty)
    }

    func test_deferredSynchronize_whenRemoteChannelExists_marksCreatedAndStartsTracking() throws {
        let existingCid = ChannelId(type: .messaging, id: "!members-\(String.unique)")
        let query = ChannelQuery(
            type: .messaging,
            id: nil,
            channelInput: makeDeferredChannelInput()
        )
        let deferredController = ChatChannelController(
            channelQuery: query,
            channelListQuery: nil,
            client: client,
            environment: env.environment,
            isChannelAlreadyCreated: false,
            createsChannelOnFirstMessage: true
        )

        let exp = expectation(description: "synchronize completes")
        deferredController.synchronize { _ in
            exp.fulfill()
        }

        XCTAssertEqual(env.channelUpdater?.findExistingChannel_callCount, 1)
        env.channelUpdater?.findExistingChannel_onChannelFound?(existingCid)
        env.channelUpdater?.findExistingChannel_completion?(.success(.dummy(channel: .dummy(cid: existingCid))))
        waitForExpectations(timeout: defaultTimeout)

        XCTAssertTrue(deferredController.isChannelCreated)
        XCTAssertEqual(deferredController.cid, existingCid)
        XCTAssertEqual(deferredController.state, DataController.State.remoteDataFetched)
        XCTAssertEqual(client.syncRepository.activeChannelControllers.count, 1)
        XCTAssertTrue(client.syncRepository.activeChannelControllers.allObjects.first === deferredController)
    }

    func test_deferredSynchronize_whenStoredLocally_bindsChannelAndSynchronizesWithBackend() throws {
        let memberA: UserId = .unique
        let memberB: UserId = .unique
        let existingCid = ChannelId(type: .messaging, id: "!members-\(String.unique)")
        try client.databaseContainer.writeSynchronously { session in
            try session.saveChannel(
                payload: .dummy(
                    channel: .dummy(cid: existingCid),
                    members: [.dummy(user: .dummy(userId: memberA)), .dummy(user: .dummy(userId: memberB))]
                )
            )
        }

        let query = ChannelQuery(
            type: .messaging,
            id: nil,
            channelInput: makeDeferredChannelInput(members: [memberA, memberB])
        )
        let deferredController = ChatChannelController(
            channelQuery: query,
            channelListQuery: nil,
            client: client,
            environment: env.environment,
            isChannelAlreadyCreated: false,
            createsChannelOnFirstMessage: true
        )

        let exp = expectation(description: "synchronize completes")
        deferredController.synchronize { _ in
            exp.fulfill()
        }

        XCTAssertTrue(deferredController.isChannelCreated)
        XCTAssertEqual(deferredController.cid, existingCid)
        XCTAssertEqual(env.channelUpdater?.findExistingChannel_callCount, 0)
        XCTAssertEqual(env.channelUpdater?.update_callCount, 1)
        XCTAssertEqual(client.syncRepository.activeChannelControllers.count, 1)

        env.channelUpdater?.update_completion?(.success(.dummy(channel: .dummy(cid: existingCid))))
        waitForExpectations(timeout: defaultTimeout)
    }

    func test_deferredSynchronize_whenOffline_failsFastWithConnectionError() throws {
        let webSocketClient = try XCTUnwrap(client.webSocketClient)
        client.webSocketClient(webSocketClient, didUpdateConnectionState: .disconnected(source: .systemInitiated))

        let query = ChannelQuery(
            type: .messaging,
            id: nil,
            channelInput: makeDeferredChannelInput()
        )
        let deferredController = ChatChannelController(
            channelQuery: query,
            channelListQuery: nil,
            client: client,
            environment: env.environment,
            isChannelAlreadyCreated: false,
            createsChannelOnFirstMessage: true
        )

        let exp = expectation(description: "synchronize fails offline")
        nonisolated(unsafe) var syncError: Error?
        deferredController.synchronize { error in
            syncError = error
            exp.fulfill()
        }
        waitForExpectations(timeout: defaultTimeout)

        XCTAssertTrue(syncError is ClientError.ConnectionError)
        XCTAssertEqual(env.channelUpdater?.findExistingChannel_callCount, 0)
        XCTAssertEqual(env.channelUpdater?.update_callCount, 0)
        XCTAssertFalse(deferredController.isChannelCreated)
    }

    func test_deferredCreateNewMessage_createsChannelBeforeSendingMessage() throws {
        let createdCid = ChannelId(type: .messaging, id: "!members-\(String.unique)")
        let expectedMessage = ChatMessage.mock()
        let query = ChannelQuery(
            type: .messaging,
            id: nil,
            channelInput: makeDeferredChannelInput()
        )
        let deferredController = ChatChannelController(
            channelQuery: query,
            channelListQuery: nil,
            client: client,
            environment: env.environment,
            isChannelAlreadyCreated: false,
            createsChannelOnFirstMessage: true
        )

        let exp = expectation(description: "createNewMessage completes")
        nonisolated(unsafe) var receivedResult: Result<MessageId, Error>?
        deferredController.createNewMessage(text: "Hello") { result in
            receivedResult = result
            exp.fulfill()
        }

        XCTAssertEqual(env.channelUpdater?.update_callCount, 1)
        XCTAssertNil(env.channelUpdater?.createNewMessage_cid)

        env.channelUpdater?.update_onChannelCreated?(createdCid)
        env.channelUpdater?.update_completion?(.success(.dummy(channel: .dummy(cid: createdCid))))

        AssertAsync.willBeEqual(env.channelUpdater?.createNewMessage_cid, createdCid)
        XCTAssertEqual(env.channelUpdater?.createNewMessage_text, "Hello")
        XCTAssertTrue(deferredController.isChannelCreated)
        XCTAssertEqual(client.syncRepository.activeChannelControllers.count, 1)

        env.channelUpdater?.createNewMessage_completion?(.success(expectedMessage))
        waitForExpectations(timeout: defaultTimeout)

        AssertResultSuccess(try XCTUnwrap(receivedResult), expectedMessage.id)
    }

    func test_deferredCreateNewMessage_coalescesConcurrentFirstMessagesIntoSingleChannelCreation() {
        let groupCid = ChannelId(type: .messaging, id: .unique)
        let query = ChannelQuery(
            type: groupCid.type,
            id: groupCid.id,
            channelInput: makeDeferredChannelInput(name: "Group")
        )
        let deferredController = ChatChannelController(
            channelQuery: query,
            channelListQuery: nil,
            client: client,
            environment: env.environment,
            isChannelAlreadyCreated: false,
            createsChannelOnFirstMessage: true
        )

        let exp1 = expectation(description: "first message completes")
        let exp2 = expectation(description: "second message completes")
        deferredController.createNewMessage(text: "First") { _ in exp1.fulfill() }
        deferredController.createNewMessage(text: "Second") { _ in exp2.fulfill() }

        XCTAssertEqual(env.channelUpdater?.update_callCount, 1)

        env.channelUpdater?.update_onChannelCreated?(groupCid)
        env.channelUpdater?.update_completion?(.success(.dummy(channel: .dummy(cid: groupCid))))

        AssertAsync.willBeEqual(env.channelUpdater?.createNewMessage_cid, groupCid)
        XCTAssertTrue(deferredController.isChannelCreated)

        env.channelUpdater?.createNewMessage_completion?(.success(.mock()))
        exp1.fulfill()
        wait(for: [exp1, exp2], timeout: defaultTimeout)
        XCTAssertEqual(env.channelUpdater?.update_callCount, 1)
    }

    func test_deferredCreateNewMessage_whenOffline_failsFastWithoutCreatingOrSending() throws {
        let webSocketClient = try XCTUnwrap(client.webSocketClient)
        client.webSocketClient(webSocketClient, didUpdateConnectionState: .disconnected(source: .systemInitiated))

        let query = ChannelQuery(
            type: .messaging,
            id: nil,
            channelInput: makeDeferredChannelInput()
        )
        let deferredController = ChatChannelController(
            channelQuery: query,
            channelListQuery: nil,
            client: client,
            environment: env.environment,
            isChannelAlreadyCreated: false,
            createsChannelOnFirstMessage: true
        )

        let result: Result<MessageId, Error> = try waitFor { completion in
            deferredController.createNewMessage(text: "Offline hello") { completion($0) }
        }

        if case let .failure(error) = result {
            XCTAssertTrue(error is ClientError.ConnectionError)
        } else {
            XCTFail("Expected ClientError.ConnectionError")
        }
        XCTAssertEqual(env.channelUpdater?.update_callCount, 0)
        XCTAssertNil(env.channelUpdater?.createNewMessage_cid)
        XCTAssertFalse(deferredController.isChannelCreated)
    }

    func test_deferredCreateNewMessage_whenCreationFails_doesNotSendAndAllowsRetry() throws {
        let query = ChannelQuery(
            type: .messaging,
            id: nil,
            channelInput: makeDeferredChannelInput()
        )
        let deferredController = ChatChannelController(
            channelQuery: query,
            channelListQuery: nil,
            client: client,
            environment: env.environment,
            isChannelAlreadyCreated: false,
            createsChannelOnFirstMessage: true
        )

        let failExp = expectation(description: "first send fails")
        nonisolated(unsafe) var firstResult: Result<MessageId, Error>?
        deferredController.createNewMessage(text: "Try 1") { result in
            firstResult = result
            failExp.fulfill()
        }

        XCTAssertEqual(env.channelUpdater?.update_callCount, 1)
        env.channelUpdater?.update_completion?(.failure(ClientError.Unknown()))
        wait(for: [failExp], timeout: defaultTimeout)

        if case let .failure(error) = firstResult {
            XCTAssertTrue(error is ClientError.Unknown)
        } else {
            XCTFail("Expected failure")
        }
        XCTAssertFalse(deferredController.isChannelCreated)
        XCTAssertNil(env.channelUpdater?.createNewMessage_cid)

        let createdCid = ChannelId(type: .messaging, id: "!members-\(String.unique)")
        let expectedMessage = ChatMessage.mock()
        let retryExp = expectation(description: "retry succeeds")
        nonisolated(unsafe) var retryResult: Result<MessageId, Error>?
        deferredController.createNewMessage(text: "Try 2") { result in
            retryResult = result
            retryExp.fulfill()
        }

        XCTAssertEqual(env.channelUpdater?.update_callCount, 2)
        env.channelUpdater?.update_onChannelCreated?(createdCid)
        env.channelUpdater?.update_completion?(.success(.dummy(channel: .dummy(cid: createdCid))))

        AssertAsync.willBeEqual(env.channelUpdater?.createNewMessage_cid, createdCid)
        env.channelUpdater?.createNewMessage_completion?(.success(expectedMessage))
        wait(for: [retryExp], timeout: defaultTimeout)

        AssertResultSuccess(try XCTUnwrap(retryResult), expectedMessage.id)
    }

    func test_deferredCreateNewMessage_whileLookupInFlight_whenChannelFound_sendsWithoutCreating() throws {
        let query = ChannelQuery(
            type: .messaging,
            id: nil,
            channelInput: makeDeferredChannelInput()
        )
        let deferredController = ChatChannelController(
            channelQuery: query,
            channelListQuery: nil,
            client: client,
            environment: env.environment,
            isChannelAlreadyCreated: false,
            createsChannelOnFirstMessage: true
        )

        deferredController.synchronize()
        XCTAssertEqual(env.channelUpdater?.findExistingChannel_callCount, 1)

        let sendExp = expectation(description: "message sent to found channel")
        nonisolated(unsafe) var sendResult: Result<MessageId, Error>?
        deferredController.createNewMessage(text: "Hello existing") { result in
            sendResult = result
            sendExp.fulfill()
        }

        XCTAssertEqual(env.channelUpdater?.update_callCount, 0)
        XCTAssertNil(env.channelUpdater?.createNewMessage_cid)

        let existingCid = ChannelId(type: .messaging, id: "!members-\(String.unique)")
        let expectedMessage = ChatMessage.mock()
        env.channelUpdater?.findExistingChannel_onChannelFound?(existingCid)
        env.channelUpdater?.findExistingChannel_completion?(.success(.dummy(channel: .dummy(cid: existingCid))))

        AssertAsync.willBeEqual(env.channelUpdater?.createNewMessage_cid, existingCid)
        XCTAssertEqual(env.channelUpdater?.update_callCount, 0)

        env.channelUpdater?.createNewMessage_completion?(.success(expectedMessage))
        wait(for: [sendExp], timeout: defaultTimeout)
        AssertResultSuccess(try XCTUnwrap(sendResult), expectedMessage.id)
    }

    func test_deferredCreateNewMessage_whileLookupInFlight_whenNotFound_createsOnceAndSendsQueuedMessagesInOrder() throws {
        let query = ChannelQuery(
            type: .messaging,
            id: nil,
            channelInput: makeDeferredChannelInput()
        )
        let deferredController = ChatChannelController(
            channelQuery: query,
            channelListQuery: nil,
            client: client,
            environment: env.environment,
            isChannelAlreadyCreated: false,
            createsChannelOnFirstMessage: true
        )

        deferredController.synchronize()
        XCTAssertEqual(env.channelUpdater?.findExistingChannel_callCount, 1)

        let exp1 = expectation(description: "first queued message")
        let exp2 = expectation(description: "second queued message")

        deferredController.createNewMessage(text: "First") { _ in
            exp1.fulfill()
        }
        deferredController.createNewMessage(text: "Second") { _ in
            exp2.fulfill()
        }

        XCTAssertEqual(env.channelUpdater?.update_callCount, 0)

        env.channelUpdater?.findExistingChannel_completion?(.success(nil))

        AssertAsync.willBeEqual(env.channelUpdater?.update_callCount, 1)

        let createdCid = ChannelId(type: .messaging, id: "!members-\(String.unique)")
        env.channelUpdater?.createNewMessage_completion_result = .success(.mock())
        env.channelUpdater?.update_onChannelCreated?(createdCid)
        env.channelUpdater?.update_completion?(.success(.dummy(channel: .dummy(cid: createdCid))))

        wait(for: [exp1, exp2], timeout: defaultTimeout)
        XCTAssertEqual(env.channelUpdater?.update_callCount, 1)
        XCTAssertEqual(env.channelUpdater?.createNewMessage_texts, ["First", "Second"])
    }

    func test_createNewMessage_sendsNewMessagePendingEvent() throws {
        let exp = expectation(description: "should complete create new message")

        let mockedEventNotificationCenter = EventNotificationCenter_Mock(database: .init(
            kind: .inMemory,
            chatClientConfig: .init(apiKeyString: .unique)
        ))
        client.mockedEventNotificationCenter = mockedEventNotificationCenter

        controller.createNewMessage(
            text: .unique
        ) { _ in
            exp.fulfill()
        }

        env.channelUpdater?.createNewMessage_completion?(.success(.unique))

        wait(for: [exp], timeout: defaultTimeout)

        let event = try XCTUnwrap(mockedEventNotificationCenter.mock_process.calls.first?.0.first)
        XCTAssertTrue(event is NewMessagePendingEvent)
    }

    func test_createNewMessage_whenMessageTransformerIsProvided_callsChannelUpdaterWithTransformedValues() throws {
        class MockTransformer: StreamModelsTransformer, @unchecked Sendable {
            var mockTransformedMessage = NewMessageTransformableInfo(
                text: "transformed",
                attachments: [.mockFile],
                extraData: ["transformed": true]
            )
            func transform(newMessageInfo: NewMessageTransformableInfo) -> NewMessageTransformableInfo {
                mockTransformedMessage
            }
        }

        let transformer = MockTransformer()
        var config = ChatClientConfig(apiKeyString: .unique)
        config.modelsTransformer = transformer
        client = .mock(config: config)
        controller = ChatChannelController(
            channelQuery: .init(cid: channelId),
            channelListQuery: nil,
            client: client,
            environment: env.environment
        )

        let exp = expectation(description: "should complete create new message")

        controller.createNewMessage(
            text: .unique
        ) { _ in
            exp.fulfill()
        }

        env.channelUpdater?.createNewMessage_completion?(.success(.unique))
        wait(for: [exp], timeout: defaultTimeout)

        XCTAssertEqual(env.channelUpdater?.createNewMessage_text, transformer.mockTransformedMessage.text)
        XCTAssertEqual(env.channelUpdater?.createNewMessage_attachments, transformer.mockTransformedMessage.attachments)
        XCTAssertEqual(env.channelUpdater?.createNewMessage_extraData, transformer.mockTransformedMessage.extraData)
    }

    func test_createNewMessage_stopsTypingOnlyIfNeeded() throws {
        let payload = dummyPayload(with: channelId, ownCapabilities: [ChannelCapability.sendTypingEvents.rawValue])
        writeAndWaitForMessageUpdates(count: payload.messages.count, channelChanges: true) { session in
            try session.saveChannel(payload: payload)
        }

        controller.createNewMessage(text: .unique)

        XCTAssertEqual(env.eventSender?.stopTypingIfNeeded_callCount, 1)
    }

    // MARK: - Create system message

    func test_createSystemMessage_callsChannelUpdater() {
        let systemMessage = ChatMessage.mock(type: .system)

        // New message values
        let text: String = .unique

        // Simulate `createNewMessage` calls and catch the completion
        nonisolated(unsafe) var completionCalled = false
        controller.createSystemMessage(
            text: text
        ) { result in
            AssertResultSuccess(result, systemMessage.id)
            completionCalled = true
        }

        XCTAssertFalse(completionCalled)
        XCTAssertEqual(env.channelUpdater?.createNewMessage_cid, channelId)
        XCTAssertEqual(env.channelUpdater?.createNewMessage_text, text)
        XCTAssertEqual(env.channelUpdater?.createNewMessage_isSystem, true)

        // Simulate successful update
        env.channelUpdater?.createNewMessage_completion?(.success(systemMessage))
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.createNewMessage_completion = nil
    }

    // MARK: - Adding members

    func test_addMembers_failsForNewChannels() throws {
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)
        let members: [MemberInfo] = [.init(userId: .unique, extraData: nil)]

        // Simulate `addMembers` call and assert error is returned
        var error: Error? = try waitFor { completion in
            controller.addMembers(members) { error in
                completion(error)
            }
        }
        XCTAssert(error is ClientError.ChannelNotCreatedYet)

        // Simulate successful backend channel creation
        env.channelUpdater!.update_onChannelCreated?(query.cid!)

        // Simulate `addMembers` call and assert no error is returned
        error = try waitFor { completion in
            controller.addMembers(members) { error in
                completion(error)
            }
            env.channelUpdater!.addMembers_completion?(nil)
        }

        XCTAssertNil(error)
    }

    func test_addMembers_callsChannelUpdater() {
        let members: [MemberInfo] = [.init(userId: .unique, extraData: ["is_premium": true])]

        // Simulate `addMembers` call and catch the completion
        nonisolated(unsafe) var completionCalled = false
        controller.addMembers(members) { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Assert cid and members state are passed to `channelUpdater`, completion is not called yet
        XCTAssertEqual(env.channelUpdater!.addMembers_cid, channelId)
        XCTAssertEqual(env.channelUpdater!.addMembers_memberInfos?.map(\.userId), members.map(\.userId))
        XCTAssertFalse(completionCalled)

        // Simulate successful update
        env.channelUpdater!.addMembers_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.addMembers_completion = nil

        // Assert completion is called
        AssertAsync.willBeTrue(completionCalled)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }

    func test_addMembers_propagatesErrorFromUpdater() {
        let members: [MemberInfo] = [.init(userId: .unique, extraData: nil)]

        // Simulate `addMembers` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.addMembers(members) {
            completionCalledError = $0
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.addMembers_completion?(testError)

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
    }
    
    func test_addMembers_withHideHistoryBefore_callsChannelUpdater() {
        let members: [MemberInfo] = [.init(userId: .unique, extraData: nil)]
        let hideHistoryBefore = Date()

        // Simulate `addMembers` call with hideHistoryBefore
        controller.addMembers(
            members,
            hideHistory: false,
            hideHistoryBefore: hideHistoryBefore
        ) { error in
            XCTAssertNil(error)
        }

        // Assert hideHistoryBefore is passed to channelUpdater
        XCTAssertEqual(env.channelUpdater!.addMembers_cid, channelId)
        XCTAssertEqual(env.channelUpdater!.addMembers_memberInfos?.map(\.userId), members.map(\.userId))
        XCTAssertEqual(env.channelUpdater!.addMembers_hideHistory, false)
        XCTAssertEqual(env.channelUpdater!.addMembers_hideHistoryBefore, hideHistoryBefore)

        // Simulate successful update
        env.channelUpdater!.addMembers_completion?(nil)
    }

    func test_addMembers_withSystemMessage_passesExtraDataToChannelUpdater() {
        let members: [MemberInfo] = [.init(userId: .unique, extraData: nil)]
        let systemMessage = SystemMessage(text: "Someone joined", extraData: ["warning": .bool(true)])

        // Simulate `addMembers` call with a system message carrying extra data
        controller.addMembers(members, systemMessage: systemMessage) { error in
            XCTAssertNil(error)
        }

        // Assert the system message with its extra data is passed to the updater
        XCTAssertEqual(env.channelUpdater!.addMembers_systemMessage, systemMessage)
        XCTAssertEqual(env.channelUpdater!.addMembers_systemMessage?.extraData, ["warning": .bool(true)])

        // Simulate successful update
        env.channelUpdater!.addMembers_completion?(nil)
    }

    // MARK: - Inviting members

    func test_inviteMembers_callsChannelUpdater() {
        let members: Set<UserId> = [.unique, .unique]

        // Simulate `inviteMembers` call and catch the completion
        nonisolated(unsafe) var completionCalled = false
        controller.inviteMembers(userIds: members) { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Assert cid and members state are passed to `channelUpdater`, completion is not called yet
        XCTAssertEqual(env.channelUpdater!.inviteMembers_cid, channelId)
        XCTAssertEqual(env.channelUpdater!.inviteMembers_userIds, members)
        XCTAssertFalse(completionCalled)

        // Simulate successful update
        env.channelUpdater!.inviteMembers_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.inviteMembers_completion = nil

        // Assert completion is called
        AssertAsync.willBeTrue(completionCalled)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }

    func test_inviteMembers_propagatesErrorFromUpdater() {
        let members: Set<UserId> = [.unique, .unique]

        // Simulate `inviteMembers` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.inviteMembers(userIds: members) {
            completionCalledError = $0
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.inviteMembers_completion?(testError)

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
        controller = nil
    }

    // MARK: - Accepting invites

    func test_acceptInvite_callsChannelUpdater() {
        // Simulate `acceptInvite` call and catch the completion
        nonisolated(unsafe) var completionCalled = false
        let message = "Hooray"
        controller.acceptInvite(message: message) { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Assert cid and members state are passed to `channelUpdater`, completion is not called yet
        XCTAssertEqual(env.channelUpdater!.acceptInvite_cid, channelId)
        XCTAssertEqual(env.channelUpdater!.acceptInvite_message, message)
        XCTAssertFalse(completionCalled)

        // Simulate successful update
        env.channelUpdater!.acceptInvite_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.acceptInvite_completion = nil

        // Assert completion is called
        AssertAsync.willBeTrue(completionCalled)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }

    func test_acceptInvite_propagatesErrorFromUpdater() {
        // Simulate `inviteMembers` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.acceptInvite(message: "Hooray") {
            completionCalledError = $0
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.acceptInvite_completion?(testError)

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
        controller = nil
    }

    // MARK: - Accepting invites

    func test_rejectInvite_callsChannelUpdater() {
        // Simulate `acceptInvite` call and catch the completion
        nonisolated(unsafe) var completionCalled = false
        controller.rejectInvite { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Assert cid and members state are passed to `channelUpdater`, completion is not called yet
        XCTAssertEqual(env.channelUpdater!.rejectInvite_cid, channelId)
        XCTAssertFalse(completionCalled)

        // Simulate successful update
        env.channelUpdater!.rejectInvite_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.rejectInvite_completion = nil

        // Assert completion is called
        AssertAsync.willBeTrue(completionCalled)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }

    func test_rejectInvite_propagatesErrorFromUpdater() {
        // Simulate `inviteMembers` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.rejectInvite {
            completionCalledError = $0
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.rejectInvite_completion?(testError)

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
        controller = nil
    }

    // MARK: - Removing members

    func test_removeMembers_failsForNewChannels() throws {
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)
        let members: Set<UserId> = [.unique]

        // Simulate `removeMembers` call and assert error is returned
        var error: Error? = try waitFor { completion in
            controller.removeMembers(userIds: members) { error in
                completion(error)
            }
        }
        XCTAssert(error is ClientError.ChannelNotCreatedYet)

        // Simulate successful backend channel creation
        env.channelUpdater!.update_onChannelCreated?(query.cid!)

        // Simulate `removeMembers` call and assert no error is returned
        error = try waitFor { completion in
            controller.removeMembers(userIds: members) { error in
                completion(error)
            }
            env.channelUpdater!.removeMembers_completion?(nil)
        }

        XCTAssertNil(error)
    }

    func test_removeMembers_callsChannelUpdater() {
        let members: Set<UserId> = [.unique]

        // Simulate `removeMembers` call and catch the completion
        nonisolated(unsafe) var completionCalled = false
        controller.removeMembers(userIds: members) { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Assert cid and members state are passed to `channelUpdater`, completion is not called yet
        XCTAssertEqual(env.channelUpdater!.removeMembers_cid, channelId)
        XCTAssertEqual(env.channelUpdater!.removeMembers_userIds, members)
        XCTAssertFalse(completionCalled)

        // Simulate successful update
        env.channelUpdater!.removeMembers_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.removeMembers_completion = nil

        // Assert completion is called
        AssertAsync.willBeTrue(completionCalled)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }

    func test_removeMembers_withSystemMessage_passesExtraDataToChannelUpdater() {
        let members: Set<UserId> = [.unique]
        let systemMessage = SystemMessage(text: "Someone left", extraData: ["warning": .bool(true)])

        // Simulate `removeMembers` call with a system message carrying extra data
        controller.removeMembers(userIds: members, systemMessage: systemMessage) { error in
            XCTAssertNil(error)
        }

        // Assert the system message with its extra data is passed to the updater
        XCTAssertEqual(env.channelUpdater!.removeMembers_systemMessage, systemMessage)
        XCTAssertEqual(env.channelUpdater!.removeMembers_systemMessage?.extraData, ["warning": .bool(true)])

        // Simulate successful update
        env.channelUpdater!.removeMembers_completion?(nil)
    }

    func test_removeMembers_propagatesErrorFromUpdater() {
        let members: Set<UserId> = [.unique]

        // Simulate `removeMembers` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.removeMembers(userIds: members) {
            completionCalledError = $0
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.removeMembers_completion?(testError)

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
    }

    // MARK: - Mark read

    func test_markRead_whenMarkReadCapabilityIsMissing_errors() throws {
        let payload = dummyPayload(with: channelId, ownCapabilities: [ChannelCapability.readEvents.rawValue])
        try client.databaseContainer.writeSynchronously { session in
            try session.saveChannel(payload: payload)
        }

        let error: Error? = try waitFor { completion in
            controller.markRead { error in
                completion(error)
            }
        }

        guard let channelFeatureError = error as? ClientError.ChannelFeatureDisabled else {
            XCTFail()
            return
        }

        XCTAssertEqual(channelFeatureError.localizedDescription, "Channel feature: mark read is disabled for this channel.")
        XCTAssertNil(env.channelUpdater?.markRead_cid)
    }

    func test_markRead_whenLocalUnreadCountEnabled_readEventsDisabled_callsMarkReadLocally() throws {
        // GIVEN
        var config = ChatClient_Mock.defaultMockedConfig
        config.isLocalUnreadCountEnabled = true
        setUp(with: config)

        let lastMessage: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique,
            cid: channelId
        )

        let currentUser: UserPayload = .dummy(userId: .unique, role: .user)

        let channel: ChannelPayload = .dummy(
            channel: .dummy(
                cid: channelId,
                lastMessageAt: lastMessage.createdAt,
                config: .mock(readEventsEnabled: false),
                ownCapabilities: []
            ),
            messages: [lastMessage],
            channelReads: [
                .init(
                    user: currentUser,
                    lastReadAt: lastMessage.createdAt.addingTimeInterval(-1),
                    lastReadMessageId: .unique,
                    unreadMessagesCount: 0
                )
            ]
        )

        try client.databaseContainer.writeSynchronously { session in
            try session.saveCurrentUser(payload: .dummy(userPayload: currentUser))
            try session.saveChannel(payload: channel)
        }

        client.setToken(token: .unique(userId: currentUser.id))

        // WHEN
        nonisolated(unsafe) var completionCalled = false
        controller.markRead { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // THEN: local path is used, not the remote API path
        XCTAssertEqual(env.channelUpdater!.markReadLocally_cid, channelId)
        XCTAssertEqual(env.channelUpdater!.markReadLocally_userId, currentUser.id)
        XCTAssertNil(env.channelUpdater!.markRead_cid)

        env.channelUpdater!.markReadLocally_completion?(nil)
        AssertAsync.willBeTrue(completionCalled)
    }

    func test_markRead_whenChannelIsMissing_throws() throws {
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)

        // Simulate `markRead` call and assert error is returned
        var error: Error? = try waitFor { completion in
            controller.markRead { error in
                completion(error)
            }
        }
        XCTAssert(error is ClientError.ChannelNotCreatedYet)

        // Simulate successful backend channel creation
        try client.databaseContainer.writeSynchronously { session in
            try session.saveChannel(payload: self.dummyPayload(with: query.cid!, ownCapabilities: [ChannelCapability.markRead.rawValue]))
        }
        env.channelUpdater!.update_onChannelCreated?(query.cid!)
        AssertAsync.willBeTrue(controller.channel != nil)

        // Simulate `markRead` call and assert no error is returned
        error = try waitFor { completion in
            controller.markRead { error in
                completion(error)
            }
            env.channelUpdater!.markRead_completion?(nil)
        }

        XCTAssertNil(error)
    }

    func test_markRead_whenCurrentUserIsMissing_doesNothing() throws {
        // GIVEN
        let lastMessage: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique,
            cid: channelId
        )

        let channel: ChannelPayload = .dummy(
            channel: .dummy(
                cid: channelId,
                lastMessageAt: lastMessage.createdAt,
                ownCapabilities: [ChannelCapability.markRead.rawValue]
            ),
            messages: [lastMessage]
        )

        try client.databaseContainer.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }

        // WHEN
        nonisolated(unsafe) var completionCalled = false
        controller.markRead { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // THEN
        AssertAsync {
            Assert.willBeTrue(completionCalled)
            Assert.staysTrue(self.env.channelUpdater?.markRead_cid == nil)
        }
    }

    func test_markRead_whenLastMessageInUnread_callsChannelUpdater() throws {
        // GIVEN
        let lastMessage: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique,
            cid: channelId
        )

        let currentUser: UserPayload = .dummy(userId: .unique, role: .user)

        let channel: ChannelPayload = .dummy(
            channel: .dummy(cid: channelId, lastMessageAt: lastMessage.createdAt, ownCapabilities: [ChannelCapability.markRead.rawValue]),
            messages: [lastMessage],
            channelReads: [
                .init(
                    user: currentUser,
                    lastReadAt: lastMessage.createdAt.addingTimeInterval(-1),
                    lastReadMessageId: .unique,
                    unreadMessagesCount: 0
                )
            ]
        )

        try client.databaseContainer.writeSynchronously { session in
            try session.saveCurrentUser(payload: .dummy(userPayload: currentUser))
            try session.saveChannel(payload: channel)
        }

        client.setToken(token: .unique(userId: currentUser.id))

        // WHEN
        nonisolated(unsafe) var completionCalled = false
        controller.markRead { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // THEN
        XCTAssertEqual(env.channelUpdater!.markRead_cid, channelId)
        XCTAssertEqual(env.channelUpdater!.markRead_userId, currentUser.id)
        env.channelUpdater!.markRead_completion?(nil)

        AssertAsync.willBeTrue(completionCalled)
    }

    func test_markRead_propagatesErrorFromUpdater() throws {
        let payload = dummyPayload(with: channelId, numberOfMessages: 3, ownCapabilities: [ChannelCapability.markRead.rawValue])
        let dummyUserPayload: CurrentUserPayload = .dummy(userId: try XCTUnwrap(payload.read?.first).user.id, role: .user)

        // This is needed to determine if the channel needs to be marked as read
        client.setToken(token: .unique(userId: dummyUserPayload.id))

        writeAndWaitForMessageUpdates(count: 0, channelChanges: true) { session in
            try session.saveCurrentUser(payload: dummyUserPayload)
            try session.saveChannel(payload: payload)
        }

        // Simulate `markRead` call and catch the completion
        let expectation = XCTestExpectation(description: "Mark read")
        nonisolated(unsafe) var completionCalledError: Error?
        controller.markRead {
            completionCalledError = $0
            expectation.fulfill()
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.markRead_completion?(testError)
        wait(for: [expectation], timeout: defaultTimeout)

        // Completion should be called with the error
        XCTAssertEqual(completionCalledError as? TestError, testError, "Received error is \(String(describing: completionCalledError))")
    }

    func test_markRead_keepsControllerAlive() throws {
        // GIVEN
        let channel = dummyPayload(with: channelId, numberOfMessages: 3, ownCapabilities: [ChannelCapability.markRead.rawValue])
        let currentUser: CurrentUserPayload = .dummy(userId: try XCTUnwrap(channel.read?.first).user.id, role: .user)
        client.setToken(token: .unique(userId: currentUser.id))

        writeAndWaitForMessageUpdates(count: 0, channelChanges: true) { session in
            try session.saveCurrentUser(payload: currentUser)
            try session.saveChannel(payload: channel)
        }

        controller.markRead { _ in }

        // WHEN
        let weakController = { [weak controller] in controller }
        controller = nil

        // Assert controller is kept alive
        AssertAsync.staysTrue(weakController() != nil)
    }

    // MARK: - Mark unread

    func test_markUnread_softUnread_whenChannelDoesNotExist() {
        nonisolated(unsafe) var receivedError: Error?
        let expectation = self.expectation(description: "Soft Mark Unread completes")
        controller.markUnread { result in
            receivedError = result.error
            expectation.fulfill()
        }

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertTrue(receivedError is ClientError.ChannelNotCreatedYet)
    }

    func test_markUnread_softUnread_whenMarkReadCapabilityIsMissing() throws {
        let channel: ChannelPayload = .dummy(
            channel: .dummy(cid: channelId, ownCapabilities: [ChannelCapability.readEvents.rawValue])
        )

        writeAndWaitForMessageUpdates(count: 0, channelChanges: true) { session in
            try session.saveChannel(payload: channel)
        }

        nonisolated(unsafe) var receivedError: Error?
        let expectation = self.expectation(description: "Soft Mark Unread completes")
        controller.markUnread { result in
            receivedError = result.error
            expectation.fulfill()
        }

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertTrue(receivedError is ClientError.ChannelFeatureDisabled)
        XCTAssertNil(env.channelUpdater?.markUnread_cid)
    }

    func test_markUnread_softUnread_forwardsEmptyMarkUnreadRequest() throws {
        let channel: ChannelPayload = .dummy(
            channel: .dummy(cid: channelId, ownCapabilities: [ChannelCapability.markRead.rawValue])
        )
        try client.databaseContainer.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }
        client.setToken(token: .unique(userId: .unique))

        let updater = try XCTUnwrap(env.channelUpdater)
        updater.markUnread_completion_result = .success(ChatChannel.mock(cid: channelId, isSoftUnread: true))

        nonisolated(unsafe) var receivedChannel: ChatChannel?
        let expectation = self.expectation(description: "Soft Mark Unread completes")
        controller.markUnread { result in
            receivedChannel = try? result.get()
            expectation.fulfill()
        }

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertEqual(updater.markUnread_cid, channelId)
        XCTAssertEqual(updater.markUnread_request, MarkUnreadRequest())
        XCTAssertNil(updater.markUnread_lastReadMessageId)
        XCTAssertEqual(receivedChannel?.isSoftUnread, true)
    }

    func test_markUnread_softUnread_deliversCompletionWhenControllerIsEphemeral() throws {
        let channel: ChannelPayload = .dummy(
            channel: .dummy(cid: channelId, ownCapabilities: [ChannelCapability.markRead.rawValue])
        )
        try client.databaseContainer.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }
        client.setToken(token: .unique(userId: .unique))

        nonisolated(unsafe) var receivedChannel: ChatChannel?
        weak var weakController: ChatChannelController?
        let expectation = self.expectation(description: "Ephemeral soft Mark Unread completes")
        do {
            let ephemeralController = ChatChannelController(
                channelQuery: .init(cid: channelId),
                channelListQuery: nil,
                client: client,
                environment: env.environment
            )
            weakController = ephemeralController
            ephemeralController.markUnread { result in
                receivedChannel = try? result.get()
                expectation.fulfill()
            }
        }

        let updater = try XCTUnwrap(env.channelUpdater)
        XCTAssertNotNil(weakController)
        do {
            let completion = try XCTUnwrap(updater.markUnread_completion)
            updater.markUnread_completion = nil
            completion(.success(ChatChannel.mock(cid: channelId, isSoftUnread: true)))
        }

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertEqual(receivedChannel?.isSoftUnread, true)
        XCTAssertNil(weakController)
    }

    func test_markUnread_whenChannelDoesNotExist() {
        nonisolated(unsafe) var receivedError: Error?
        let expectation = self.expectation(description: "Mark Unread completes")
        controller.markUnread(from: MessageId.unique) { result in
            receivedError = result.error
            expectation.fulfill()
        }

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertTrue(receivedError is ClientError.ChannelNotCreatedYet)
    }

    func test_markUnread_whenMarkReadCapabilityIsMissing() throws {
        let channel: ChannelPayload = .dummy(
            channel: .dummy(cid: channelId, ownCapabilities: [ChannelCapability.readEvents.rawValue])
        )

        writeAndWaitForMessageUpdates(count: 0, channelChanges: true) { session in
            try session.saveChannel(payload: channel)
        }

        nonisolated(unsafe) var receivedError: Error?
        let expectation = self.expectation(description: "Mark Unread completes")
        controller.markUnread(from: MessageId.unique) { result in
            receivedError = result.error
            expectation.fulfill()
        }

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertTrue(receivedError is ClientError.ChannelFeatureDisabled)
        XCTAssertNil(env.channelUpdater?.markUnread_cid)
    }

    private func simulateMarkingAsRead(userId: UserId) throws {
        let lastMessage: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique,
            cid: channelId
        )

        let currentUser: UserPayload = .dummy(userId: userId, role: .user)

        let channel: ChannelPayload = .dummy(
            channel: .dummy(cid: channelId, lastMessageAt: lastMessage.createdAt, ownCapabilities: [ChannelCapability.markRead.rawValue]),
            messages: [lastMessage],
            channelReads: [
                .init(
                    user: currentUser,
                    lastReadAt: lastMessage.createdAt.addingTimeInterval(-1),
                    lastReadMessageId: nil,
                    unreadMessagesCount: 0
                )
            ]
        )

        try client.databaseContainer.writeSynchronously { session in
            try session.saveCurrentUser(payload: .dummy(userPayload: currentUser))
            try session.saveChannel(payload: channel)
        }

        controller.markRead()
    }

    func test_markUnread_whenIsMarkingAsRead_andCurrentUserIdIsPresent() throws {
        let channel: ChannelPayload = .dummy(
            channel: .dummy(cid: channelId, ownCapabilities: [ChannelCapability.markRead.rawValue])
        )

        try client.databaseContainer.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }

        let currentUserId = UserId.unique
        client.setToken(token: .unique(userId: currentUserId))
        try simulateMarkingAsRead(userId: currentUserId)

        nonisolated(unsafe) var receivedError: Error?
        let expectation = self.expectation(description: "Mark Unread completes")
        controller.markUnread(from: MessageId.unique) { result in
            receivedError = result.error
            expectation.fulfill()
        }

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertNil(receivedError)
    }

    func test_markUnread_whenIsNotMarkingAsRead_andCurrentUserIdIsNotPresent() throws {
        let channel: ChannelPayload = .dummy(
            channel: .dummy(cid: channelId, ownCapabilities: [ChannelCapability.markRead.rawValue])
        )

        writeAndWaitForMessageUpdates(count: 0, channelChanges: true) { session in
            try session.saveChannel(payload: channel)
        }

        nonisolated(unsafe) var receivedError: Error?
        let expectation = self.expectation(description: "Mark Unread completes")
        controller.markUnread(from: MessageId.unique) { result in
            receivedError = result.error
            expectation.fulfill()
        }

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertNil(receivedError)
    }

    func test_markUnread_whenIsNotMarkingAsRead_andCurrentUserIdIsPresent_whenUpdaterFails() throws {
        let channel: ChannelPayload = .dummy(
            channel: .dummy(cid: channelId, ownCapabilities: [ChannelCapability.markRead.rawValue])
        )
        try client.databaseContainer.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }
        client.setToken(token: .unique(userId: .unique))

        let mockedError = TestError()
        env.channelUpdater?.markUnread_completion_result = .failure(mockedError)
        nonisolated(unsafe) var receivedError: Error?
        let expectation = self.expectation(description: "Mark Unread completes")
        controller.markUnread(from: MessageId.unique) { result in
            receivedError = result.error
            expectation.fulfill()
        }
        
        waitForExpectations(timeout: defaultTimeout)
        
        XCTAssertNotNil(receivedError)
    }

    func test_markUnread_whenIsNotMarkingAsRead_andCurrentUserIdIsPresent_whenThereAreNoMessages_whenUpdaterSucceeds() throws {
        let channel: ChannelPayload = .dummy(
            channel: .dummy(cid: channelId, ownCapabilities: [ChannelCapability.markRead.rawValue])
        )
        try client.databaseContainer.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }
        client.setToken(token: .unique(userId: .unique))

        let updater = try XCTUnwrap(env.channelUpdater)
        updater.markUnread_completion_result = .success(ChatChannel.mock(cid: .unique))
        
        nonisolated(unsafe) var receivedError: Error?
        let messageId = MessageId.unique
        let expectation = self.expectation(description: "Mark Unread completes")
        controller.markUnread(from: messageId) { result in
            receivedError = result.error
            expectation.fulfill()
        }

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertNil(receivedError)

        // Because we don't have other messages, we fallback to the passed messageId as lastReadMessageId.
        XCTAssertNil(updater.markUnread_lastReadMessageId)
        XCTAssertEqual(updater.markUnread_request, MarkUnreadRequest(messageId: messageId))
    }

    func test_markUnread_whenIsNotMarkingAsRead_andCurrentUserIdIsPresent_whenThereAreOtherMessages_whenUpdaterSucceeds() throws {
        try XCTSkipIf(
            ProcessInfo().operatingSystemVersion.majorVersion == 13,
            "https://stream-io.atlassian.net/browse/PBE-4812"
        )
        
        let messageId = MessageId.unique
        let previousMessageId = MessageId.unique
        let markedAsUnreadMessage = MessagePayload.dummy(messageId: messageId, createdAt: Date())
        let previousMessage = MessagePayload.dummy(messageId: previousMessageId, createdAt: Date().addingTimeInterval(-10))
        let payload = dummyPayload(with: channelId, messages: [markedAsUnreadMessage, previousMessage], ownCapabilities: [ChannelCapability.markRead.rawValue])
        try client.databaseContainer.writeSynchronously { session in
            try session.saveChannel(payload: payload)
        }
        client.setToken(token: .unique(userId: .unique))

        let updater = try XCTUnwrap(env.channelUpdater)
        updater.markUnread_completion_result = .success(ChatChannel.mock(cid: .unique))
        
        nonisolated(unsafe) var receivedError: Error?
        let expectation = self.expectation(description: "Mark Unread completes")
        controller.markUnread(from: messageId) { result in
            receivedError = result.error
            expectation.fulfill()
        }

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertNil(receivedError)
        XCTAssertEqual(updater.markUnread_lastReadMessageId, previousMessageId)
        XCTAssertEqual(updater.markUnread_request, MarkUnreadRequest(messageId: messageId))
    }

    func test_markUnread_whenChannelDoesNotExist_messageTimestamp() {
        nonisolated(unsafe) var receivedError: Error?
        let expectation = self.expectation(description: "Mark Unread completes")
        controller.markUnread(from: Date()) { result in
            receivedError = result.error
            expectation.fulfill()
        }

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertTrue(receivedError is ClientError.ChannelNotCreatedYet)
    }

    func test_markUnread_whenMarkReadCapabilityIsMissing_messageTimestamp() throws {
        let channel: ChannelPayload = .dummy(
            channel: .dummy(cid: channelId, ownCapabilities: [ChannelCapability.readEvents.rawValue])
        )

        writeAndWaitForMessageUpdates(count: 0, channelChanges: true) { session in
            try session.saveChannel(payload: channel)
        }

        nonisolated(unsafe) var receivedError: Error?
        let expectation = self.expectation(description: "Mark Unread completes")
        controller.markUnread(from: Date()) { result in
            receivedError = result.error
            expectation.fulfill()
        }

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertTrue(receivedError is ClientError.ChannelFeatureDisabled)
        XCTAssertNil(env.channelUpdater?.markUnread_cid)
    }

    func test_markUnread_whenIsMarkingAsRead_andCurrentUserIdIsPresent_messageTimestamp() throws {
        let channel: ChannelPayload = .dummy(
            channel: .dummy(cid: channelId, ownCapabilities: [ChannelCapability.markRead.rawValue])
        )

        try client.databaseContainer.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }

        let currentUserId = UserId.unique
        client.setToken(token: .unique(userId: currentUserId))
        try simulateMarkingAsRead(userId: currentUserId)

        nonisolated(unsafe) var receivedError: Error?
        let expectation = self.expectation(description: "Mark Unread completes")
        controller.markUnread(from: Date()) { result in
            receivedError = result.error
            expectation.fulfill()
        }

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertNil(receivedError)
    }

    func test_markUnread_whenIsNotMarkingAsRead_andCurrentUserIdIsNotPresent_messageTimestamp() throws {
        let channel: ChannelPayload = .dummy(
            channel: .dummy(cid: channelId, ownCapabilities: [ChannelCapability.markRead.rawValue])
        )

        writeAndWaitForMessageUpdates(count: 0, channelChanges: true) { session in
            try session.saveChannel(payload: channel)
        }

        nonisolated(unsafe) var receivedError: Error?
        let expectation = self.expectation(description: "Mark Unread completes")
        controller.markUnread(from: Date()) { result in
            receivedError = result.error
            expectation.fulfill()
        }

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertNil(receivedError)
    }
    
    // MARK: - Load more channel reads
    
    func test_loadChannelReads_failsForNewChannel() throws {
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)

        // Simulate `loadChannelReads` call and assert error is returned
        let error: Error? = try waitFor { completion in
            controller.loadChannelReads { error in
                completion(error)
            }
        }

        // Assert `ClientError.ChannelNotCreatedYet` is propagated to completion
        XCTAssert(error is ClientError.ChannelNotCreatedYet)
    }

    func test_loadChannelReads_callsChannelUpdater() {
        let pageSize = 10
        let pagination = Pagination(pageSize: pageSize)

        // Simulate `loadChannelReads` call
        controller.loadChannelReads(pagination: pagination) { _ in }

        // Assert call is propagated to updater
        XCTAssertEqual(controller.cid, env.channelUpdater!.loadMembersWithReads_cid)
        XCTAssertEqual(pagination, env.channelUpdater!.loadMembersWithReads_pagination)
        XCTAssertEqual([], env.channelUpdater!.loadMembersWithReads_sorting)
    }

    func test_loadChannelReads_propagatesErrorFromUpdater() throws {
        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.loadMembersWithReads_completion_result = .failure(testError)

        // Simulate `loadChannelReads` call and catch the completion
        let completionError = try waitFor { done in
            controller.loadChannelReads {
                done($0)
            }
        }

        // Error is propagated to completion
        XCTAssertEqual(testError, completionError as? TestError)
    }

    func test_loadChannelReads_keepsControllerAlive() {
        // Simulate `loadChannelReads` call
        controller.loadChannelReads { _ in }

        // Keep a weak ref so we can check if it's actually deallocated
        let weakController = { [weak controller] in controller }

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Assert controller is kept alive
        AssertAsync.staysTrue(weakController() != nil)
    }

    // MARK: - Enable slow mode (cooldown)

    func test_enableSlowMode_failsForNewChannels() throws {
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)

        // Simulate `enableSlowMode` call and assert error is returned
        var error: Error? = try waitFor { completion in
            controller.enableSlowMode(cooldownDuration: .random(in: 1...120)) { error in
                completion(error)
            }
        }
        XCTAssert(error is ClientError.ChannelNotCreatedYet)

        // Simulate successful backend channel creation
        env.channelUpdater!.update_onChannelCreated?(query.cid!)

        // Simulate `enableSlowMode` call and assert no error is returned
        error = try waitFor { completion in
            controller.enableSlowMode(cooldownDuration: .random(in: 1...120)) { error in
                completion(error)
            }
            env.channelUpdater!.enableSlowMode_completion?(nil)
        }

        XCTAssertNil(error)
    }

    func test_enableSlowMode_callsChannelUpdater() {
        // Simulate `enableSlowMode` call and catch the completion
        nonisolated(unsafe) var completionCalled = false
        controller.enableSlowMode(cooldownDuration: .random(in: 1...120)) { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Assert cid is passed to `channelUpdater`, completion is not called yet
        XCTAssertEqual(env.channelUpdater!.enableSlowMode_cid, channelId)
        XCTAssertFalse(completionCalled)

        // Simulate successful update
        env.channelUpdater!.enableSlowMode_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.enableSlowMode_completion = nil

        // Assert completion is called
        AssertAsync.willBeTrue(completionCalled)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }

    func test_enableSlowMode_propagatesErrorFromUpdater() {
        // Simulate `enableSlowMode` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.enableSlowMode(cooldownDuration: .random(in: 1...120)) {
            completionCalledError = $0
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.enableSlowMode_completion?(testError)

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
    }

    // MARK: - Disable slow mode (cooldown)

    func test_disableSlowMode_failsForNewChannels() throws {
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)

        // Simulate `disableSlowMode` call and assert error is returned
        var error: Error? = try waitFor { completion in
            controller.disableSlowMode { error in
                completion(error)
            }
        }
        XCTAssert(error is ClientError.ChannelNotCreatedYet)

        // Simulate successful backend channel creation
        env.channelUpdater!.update_onChannelCreated?(query.cid!)

        // Simulate `disableSlowMode` call and assert no error is returned
        error = try waitFor { completion in
            controller.disableSlowMode { error in
                completion(error)
            }
            env.channelUpdater!.disableSlowMode_completion?(nil)
        }

        XCTAssertNil(error)
    }

    func test_disableSlowMode_callsChannelUpdater() {
        // Simulate `disableSlowMode` call and catch the completion
        nonisolated(unsafe) var completionCalled = false
        controller.disableSlowMode { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Assert cid is passed to `channelUpdater`, completion is not called yet
        XCTAssertEqual(env.channelUpdater!.disableSlowMode_cid, channelId)
        XCTAssertFalse(completionCalled)

        // Simulate successful update
        env.channelUpdater!.disableSlowMode_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.disableSlowMode_completion = nil

        // Assert completion is called
        AssertAsync.willBeTrue(completionCalled)
        // `weakController` should be deallocated too
        AssertAsync.canBeReleased(&weakController)
    }

    func test_disableSlowMode_propagatesErrorFromUpdater() {
        // Simulate `disableSlowMode` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.disableSlowMode {
            completionCalledError = $0
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.disableSlowMode_completion?(testError)

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
    }

    func test_currentCooldownTime_whenSlowModeIsActive_andLastMessageFromCurrentUserExists_thenCooldownTimeIsGreaterThanZero(
    ) throws {
        // GIVEN
        let user: UserPayload = dummyCurrentUser
        let message: MessagePayload = .dummy(messageId: .unique, authorUserId: user.id, createdAt: Date())
        let channelPayload = dummyPayload(with: channelId, messages: [message], cooldownDuration: 5)

        try client.databaseContainer.createCurrentUser(id: user.id)

        try client.databaseContainer.writeSynchronously { session in
            try session.saveChannel(payload: channelPayload)
        }

        // WHEN
        let currentCooldownTime = controller.currentCooldownTime()

        // THEN
        XCTAssertGreaterThan(currentCooldownTime, 0)
    }

    func test_currentCooldownTime_whenSlowModeIsNotActive_thenCooldownTimeIsZero() throws {
        // GIVEN
        let user: UserPayload = dummyCurrentUser
        let channelPayload = dummyPayload(with: channelId, cooldownDuration: 0)

        try client.databaseContainer.createCurrentUser(id: user.id)

        try client.databaseContainer.writeSynchronously { session in
            try session.saveChannel(payload: channelPayload)
        }

        // WHEN
        let currentCooldownTime = controller.currentCooldownTime()

        // THEN
        XCTAssertEqual(currentCooldownTime, 0)
    }

    func test_currentCooldownTime_doesNotReturnNegativeValues() throws {
        // GIVEN
        let user: UserPayload = dummyCurrentUser

        let message: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: user.id,
            createdAt: Date().addingTimeInterval(-20)
        )

        let channelPayload = dummyPayload(
            with: channelId,
            messages: [message],
            cooldownDuration: 5
        )

        try client.databaseContainer.createCurrentUser(id: user.id)

        try client.databaseContainer.writeSynchronously { session in
            try session.saveChannel(payload: channelPayload)
        }

        // WHEN
        let currentCooldownTime = controller.currentCooldownTime()

        // THEN
        XCTAssertEqual(currentCooldownTime, 0)
    }

    // MARK: - Start watching

    func test_startWatching_failsForNewChannels() throws {
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)

        // Simulate `startWatching` call and assert error is returned
        var error: Error? = try waitFor { completion in
            controller.startWatching(isInRecoveryMode: false) { error in
                completion(error)
            }
        }
        XCTAssert(error is ClientError.ChannelNotCreatedYet)

        // Simulate successful backend channel creation
        env.channelUpdater!.update_onChannelCreated?(query.cid!)

        // Simulate `startWatching` call and assert no error is returned
        error = try waitFor { completion in
            controller.startWatching(isInRecoveryMode: false) { error in
                completion(error)
            }
            env.channelUpdater!.startWatching_completion?(nil)
        }

        XCTAssertNil(error)
    }

    func test_startWatching_callsChannelUpdater() {
        // Simulate `startWatching` call and catch the completion
        nonisolated(unsafe) var completionCalled = false
        controller.startWatching(isInRecoveryMode: false) { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Assert cid is passed to `channelUpdater`, completion is not called yet
        XCTAssertEqual(env.channelUpdater!.startWatching_cid, channelId)
        XCTAssertFalse(completionCalled)

        // Simulate successful update
        env.channelUpdater!.startWatching_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.startWatching_completion = nil

        AssertAsync {
            // Assert completion is called
            Assert.willBeTrue(completionCalled)
            // `weakController` should be deallocated too
            Assert.canBeReleased(&weakController)
        }
    }

    func test_startWatching_tracksActiveChannelController() {
        let client = ChatClient.mock
        let channelQuery = ChannelQuery(cid: channelId)
        let channelListQuery = ChannelListQuery(filter: .containMembers(userIds: [.unique]))
        let controller = ChatChannelController(
            channelQuery: channelQuery,
            channelListQuery: channelListQuery,
            client: client
        )
        XCTAssert(client.syncRepository.activeChannelControllers.allObjects.isEmpty)

        controller.startWatching(isInRecoveryMode: false)
        XCTAssert(controller.client === client)
        XCTAssert(client.syncRepository.activeChannelControllers.count == 1)
        XCTAssert(client.syncRepository.activeChannelControllers.allObjects.first === controller)
    }

    func test_startWatching_propagatesErrorFromUpdater() {
        // Simulate `startWatching` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.startWatching(isInRecoveryMode: false) {
            completionCalledError = $0
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.startWatching_completion?(testError)

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
    }

    func test_watchActiveChannelWithoutCidAlreadyCreated() {
        let receivedError = watchActiveChannelAndWait(
            channelQuery: ChannelQuery(type: .messaging, id: nil, channelInput: ChannelInput()),
            isChannelAlreadyCreated: true,
            requestBlock: { channelUpdater in
                channelUpdater?.update_completion?(.success(dummyPayload(with: .unique)))
            }
        )

        XCTAssertNil(receivedError)
        XCTAssertNil(env.channelUpdater?.startWatching_cid)
        XCTAssertEqual(env.channelUpdater?.update_callCount, 1)
    }

    func test_watchActiveChannelWithCidNotAlreadyCreated() {
        let receivedError = watchActiveChannelAndWait(isChannelAlreadyCreated: false, requestBlock: { channelUpdater in
            channelUpdater?.update_completion?(.success(dummyPayload(with: .unique)))
        })

        XCTAssertNil(receivedError)
        XCTAssertNil(env.channelUpdater?.startWatching_cid)
        XCTAssertEqual(env.channelUpdater?.update_callCount, 1)
    }

    func test_watchActiveChannelWithCidAlreadyCreated() {
        let receivedError = watchActiveChannelAndWait(isChannelAlreadyCreated: true, requestBlock: { channelUpdater in
            channelUpdater?.startWatching_completion?(nil)
        })

        XCTAssertNil(receivedError)
        XCTAssertEqual(env.channelUpdater?.startWatching_cid, channelId)
        XCTAssertEqual(env.channelUpdater?.update_callCount, 0)
    }

    private func watchActiveChannelAndWait(
        channelQuery: ChannelQuery? = nil,
        isChannelAlreadyCreated: Bool,
        requestBlock: (ChannelUpdater_Mock?) -> Void
    ) -> Error? {
        controller = ChatChannelController(
            channelQuery: channelQuery ?? .init(cid: channelId),
            channelListQuery: nil,
            client: client,
            environment: env.environment,
            isChannelAlreadyCreated: isChannelAlreadyCreated
        )

        env.channelUpdater?.cleanUp()

        nonisolated(unsafe) var receivedError: Error?
        let expectation = self.expectation(description: "watchActiveChannel completion")
        controller.recoverWatchedChannel(recovery: true) { error in
            receivedError = error
            expectation.fulfill()
        }

        requestBlock(env.channelUpdater)

        waitForExpectations(timeout: defaultTimeout, handler: nil)
        return receivedError
    }

    // MARK: - Stop watching

    func test_stopWatching_failsForNewChannels() throws {
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)

        // Simulate `stopWatching` call and assert error is returned
        var error: Error? = try waitFor { completion in
            controller.stopWatching { error in
                completion(error)
            }
        }
        XCTAssert(error is ClientError.ChannelNotCreatedYet)

        // Simulate successful backend channel creation
        env.channelUpdater!.update_onChannelCreated?(query.cid!)

        // Simulate `stopWatching` call and assert no error is returned
        error = try waitFor { completion in
            controller.stopWatching { error in
                completion(error)
            }
            env.channelUpdater!.stopWatching_completion?(nil)
        }

        XCTAssertNil(error)
    }

    func test_stopWatching_callsChannelUpdater() {
        // Simulate `stopWatching` call and catch the completion
        nonisolated(unsafe) var completionCalled = false
        controller.stopWatching { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Assert cid is passed to `channelUpdater`, completion is not called yet
        XCTAssertEqual(env.channelUpdater!.stopWatching_cid, channelId)
        XCTAssertFalse(completionCalled)

        // Simulate successful update
        env.channelUpdater!.stopWatching_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.stopWatching_completion = nil

        AssertAsync {
            // Assert completion is called
            Assert.willBeTrue(completionCalled)
            // `weakController` should be deallocated too
            Assert.canBeReleased(&weakController)
        }
    }

    func test_stopWatching_propagatesErrorFromUpdater() {
        // Simulate `stopWatching` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.stopWatching {
            completionCalledError = $0
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.stopWatching_completion?(testError)

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
    }

    func test_stopWatching_removesActiveChannelController() {
        let client = ChatClient.mock
        let channelQuery = ChannelQuery(cid: channelId)
        let channelListQuery = ChannelListQuery(filter: .containMembers(userIds: [.unique]))
        let controller = ChatChannelController(
            channelQuery: channelQuery,
            channelListQuery: channelListQuery,
            client: client
        )
        controller.synchronize()
        XCTAssert(client.syncRepository.activeChannelControllers.count == 1)

        controller.stopWatching()
        XCTAssert(client.syncRepository.activeChannelControllers.allObjects.isEmpty == true)
    }

    // MARK: - Freeze channel

    func test_freezeChannel_failsForNewChannels() throws {
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)

        // Simulate `freezeChannel` call and assert error is returned
        var error: Error? = try waitFor { completion in
            controller.freezeChannel { error in
                completion(error)
            }
        }
        XCTAssert(error is ClientError.ChannelNotCreatedYet)

        // Simulate successful backend channel creation
        env.channelUpdater!.update_onChannelCreated?(query.cid!)

        // Simulate `freezeChannel` call and assert no error is returned
        error = try waitFor { completion in
            controller.freezeChannel { error in
                completion(error)
            }
            env.channelUpdater!.freezeChannel_completion?(nil)
        }

        XCTAssertNil(error)
    }

    func test_freezeChannel_callsChannelUpdater() {
        // Simulate `freezeChannel` call and catch the completion
        nonisolated(unsafe) var completionCalled = false
        controller.freezeChannel { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Assert cid is passed to `channelUpdater`, completion is not called yet
        XCTAssertEqual(env.channelUpdater!.freezeChannel_cid, channelId)
        XCTAssertFalse(completionCalled)

        // Assert that `frozen: true` is passed as payload
        XCTAssertEqual(env.channelUpdater!.freezeChannel_freeze, true)

        // Simulate successful update
        env.channelUpdater!.freezeChannel_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.freezeChannel_completion = nil

        AssertAsync {
            // Assert completion is called
            Assert.willBeTrue(completionCalled)
            // `weakController` should be deallocated too
            Assert.canBeReleased(&weakController)
        }
    }

    func test_freezeChannel_propagatesErrorFromUpdater() {
        // Simulate `freezeChannel` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.freezeChannel {
            completionCalledError = $0
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.freezeChannel_completion?(testError)

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
    }

    // MARK: - Unfreeze channel

    func test_unfreezeChannel_failsForNewChannels() throws {
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)

        // Simulate `unfreezeChannel` call and assert error is returned
        var error: Error? = try waitFor { completion in
            controller.unfreezeChannel { error in
                completion(error)
            }
        }
        XCTAssert(error is ClientError.ChannelNotCreatedYet)

        // Simulate successful backend channel creation
        env.channelUpdater!.update_onChannelCreated?(query.cid!)

        // Simulate `unfreezeChannel` call and assert no error is returned
        error = try waitFor { completion in
            controller.unfreezeChannel { error in
                completion(error)
            }
            env.channelUpdater!.freezeChannel_completion?(nil)
        }

        XCTAssertNil(error)
    }

    func test_unfreezeChannel_callsChannelUpdater() {
        // Simulate `unfreezeChannel` call and catch the completion
        nonisolated(unsafe) var completionCalled = false
        controller.unfreezeChannel { error in
            XCTAssertNil(error)
            completionCalled = true
        }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Assert cid is passed to `channelUpdater`, completion is not called yet
        XCTAssertEqual(env.channelUpdater!.freezeChannel_cid, channelId)
        XCTAssertFalse(completionCalled)

        // Assert that `frozen: false` is passed as payload
        XCTAssertEqual(env.channelUpdater!.freezeChannel_freeze, false)

        // Simulate successful update
        env.channelUpdater!.freezeChannel_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.freezeChannel_completion = nil

        AssertAsync {
            // Assert completion is called
            Assert.willBeTrue(completionCalled)
            // `weakController` should be deallocated too
            Assert.canBeReleased(&weakController)
        }
    }

    func test_unfreezeChannel_propagatesErrorFromUpdater() {
        // Simulate `freezeChannel` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.unfreezeChannel {
            completionCalledError = $0
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.freezeChannel_completion?(testError)

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
    }
    
    // MARK: - Pinning and Unpinning Channels
    
    func test_pin_callsChannelUpdater() throws {
        let currentUserId = UserId.unique
        client.currentUserId_mock = currentUserId
        
        env.memberUpdater!.partialUpdate_completion_result = .success(
            ChatChannelMember.mock(
                id: currentUserId,
                pinnedAt: .unique
            )
        )
        let resultingError = try waitFor { done in
            controller.pin { error in
                done(error)
            }
        }
        XCTAssertNil(resultingError)
        XCTAssertEqual(channelId, env.memberUpdater!.partialUpdate_cid)
        XCTAssertEqual(currentUserId, env.memberUpdater!.partialUpdate_userId)
        XCTAssertEqual(nil, env.memberUpdater!.partialUpdate_request?.unset)
        XCTAssertEqual(["pinned": .bool(true)], env.memberUpdater!.partialUpdate_request?.set)
    }
    
    func test_unpin_callsChannelUpdater() throws {
        let currentUserId = UserId.unique
        client.currentUserId_mock = currentUserId
        
        env.memberUpdater!.partialUpdate_completion_result = .success(
            ChatChannelMember.mock(
                id: currentUserId,
                pinnedAt: .unique
            )
        )
        let resultingError = try waitFor { done in
            controller.unpin { error in
                done(error)
            }
        }
        XCTAssertNil(resultingError)
        XCTAssertEqual(channelId, env.memberUpdater!.partialUpdate_cid)
        XCTAssertEqual(currentUserId, env.memberUpdater!.partialUpdate_userId)
        XCTAssertEqual(["pinned"], env.memberUpdater!.partialUpdate_request?.unset)
        XCTAssertEqual(nil, env.memberUpdater!.partialUpdate_request?.set)
    }
    
    func test_pin_propagatesErrorFromUpdater() throws {
        client.currentUserId_mock = .unique
        let expectedError = TestError()
        
        env.memberUpdater!.partialUpdate_completion_result = .failure(expectedError)
        let resultingError = try waitFor { done in
            controller.pin { error in
                done(error)
            }
        }
        XCTAssertEqual(expectedError, resultingError as? TestError, resultingError?.localizedDescription ?? "")
        XCTAssertEqual(channelId, env.memberUpdater!.partialUpdate_cid)
        XCTAssertEqual(client.currentUserId, env.memberUpdater!.partialUpdate_userId)
        XCTAssertEqual(nil, env.memberUpdater!.partialUpdate_request?.unset)
        XCTAssertEqual(["pinned": .bool(true)], env.memberUpdater!.partialUpdate_request?.set)
    }
    
    func test_unpin_propagatesErrorFromUpdater() throws {
        client.currentUserId_mock = .unique
        let expectedError = TestError()
        
        env.memberUpdater!.partialUpdate_completion_result = .failure(expectedError)
        let resultingError = try waitFor { done in
            controller.unpin { error in
                done(error)
            }
        }
        XCTAssertEqual(expectedError, resultingError as? TestError, resultingError?.localizedDescription ?? "")
        XCTAssertEqual(channelId, env.memberUpdater!.partialUpdate_cid)
        XCTAssertEqual(client.currentUserId, env.memberUpdater!.partialUpdate_userId)
        XCTAssertEqual(["pinned"], env.memberUpdater!.partialUpdate_request?.unset)
        XCTAssertEqual(nil, env.memberUpdater!.partialUpdate_request?.set)
    }

    // MARK: - UploadAttachment

    func test_uploadAttachment_failsForNewChannels() throws {
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)

        // Simulate `uploadFile` call and assert error is returned
        let error: Error? = try waitFor { completion in
            controller.uploadAttachment(localFileURL: .localYodaImage, type: .image) { result in
                completion(result.error)
            }
        }
        XCTAssert(error is ClientError.ChannelNotCreatedYet)
    }

    func test_uploadAttachment_callsChannelUpdater() {
        // Simulate `uploadFile` call and catch the completion
        nonisolated(unsafe) var completionCalled = false
        controller.uploadAttachment(localFileURL: .localYodaImage, type: .image) { result in
            XCTAssertNil(result.error)
            completionCalled = true
        }

        // Keep a weak ref so we can check if it's actually deallocated
        weak var weakController = controller

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Assert cid is passed to `channelUpdater`, completion is not called yet
        XCTAssertEqual(env.channelUpdater!.uploadFile_cid, channelId)
        // Assert correct type is passed
        XCTAssertEqual(env.channelUpdater?.uploadFile_type, .image)
        XCTAssertFalse(completionCalled)

        // Simulate successful update
        env.channelUpdater!.uploadFile_completion?(.success(.dummy()))
        // Release reference of completion so we can deallocate stuff
        env.channelUpdater!.uploadFile_completion = nil

        AssertAsync {
            // Assert completion is called
            Assert.willBeTrue(completionCalled)
            // `weakController` should be deallocated too
            Assert.canBeReleased(&weakController)
        }
    }

    func test_uploadAttachment_propagatesErrorFromUpdater() {
        // Simulate `uploadFile` call and catch the completion
        nonisolated(unsafe) var completionCalledError: Error?
        controller.uploadAttachment(localFileURL: .localYodaImage, type: .image) {
            completionCalledError = $0.error
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.uploadFile_completion?(.failure(testError))

        // Completion should be called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
    }

    // MARK: - enrichUrl

    func test_enrichUrl_callsChannelUpdater() {
        let url = URL(string: "www.google.com")!
        let exp = expectation(description: "enrichUrl completes")
        controller.enrichUrl(url) { result in
            XCTAssertEqual(result.value?.originalURL, url)
            exp.fulfill()
        }

        env.channelUpdater!.enrichUrl_completion?(.success(.init(originalURL: url)))

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertEqual(env.channelUpdater!.enrichUrl_url, url)
        XCTAssertEqual(env.channelUpdater!.enrichUrl_callCount, 1)
    }

    func test_enrichUrl_propagatesErrorFromUpdater() {
        let url = URL(string: "www.google.com")!
        let exp = expectation(description: "enrichUrl completes")
        controller.enrichUrl(url) { result in
            XCTAssertNotNil(result.error)
            exp.fulfill()
        }

        env.channelUpdater!.enrichUrl_completion?(.failure(ClientError()))

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertEqual(env.channelUpdater!.enrichUrl_url, url)
        XCTAssertEqual(env.channelUpdater!.enrichUrl_callCount, 1)
    }

    // MARK: - Load pinned messages

    func test_loadPinnedMessages_failsForNewChannel() throws {
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)

        // Simulate `loadPinnedMessages` call and assert error is returned
        let error: Error? = try waitFor { completion in
            controller.loadPinnedMessages { result in
                completion(result.error)
            }
        }

        // Assert `ClientError.ChannelNotCreatedYet` is propagated to completion
        XCTAssert(error is ClientError.ChannelNotCreatedYet)
    }

    func test_loadPinnedMessages_callsChannelUpdater() {
        let pageSize = 10
        let pagination = PinnedMessagesPagination.aroundMessage(.unique)

        // Simulate `loadPinnedMessages` call
        controller.loadPinnedMessages(pageSize: pageSize, pagination: pagination) { _ in }

        // Assert call is propagated to updater
        XCTAssertEqual(env.channelUpdater!.loadPinnedMessages_cid, controller.cid)
        XCTAssertEqual(env.channelUpdater!.loadPinnedMessages_query, .init(pageSize: pageSize, pagination: pagination))
    }

    func test_loadPinnedMessages_propagatesErrorFromUpdater() {
        // Simulate `loadPinnedMessages` call and catch the completion
        nonisolated(unsafe) var completionError: Error?
        controller.loadPinnedMessages {
            completionError = $0.error
        }

        // Simulate failed update
        let testError = TestError()
        env.channelUpdater!.loadPinnedMessages_completion!(.failure(testError))

        // Error is propagated to completion
        AssertAsync.willBeEqual(completionError as? TestError, testError)
    }

    func test_loadPinnedMessages_keepsControllerAlive() {
        // Simulate `loadPinnedMessages` call
        controller.loadPinnedMessages { _ in }

        // Keep a weak ref so we can check if it's actually deallocated
        let weakController = { [weak controller] in controller }

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Assert controller is kept alive
        AssertAsync.staysTrue(weakController() != nil)
    }

    // MARK: - Query banned users

    func test_queryBannedUsers_failsForNewChannel() throws {
        //  Create `ChannelController` for new channel
        let query = ChannelQuery(type: .messaging, id: .unique, channelInput: .unique)
        setupControllerForNewChannel(query: query)

        // Simulate `queryBannedUsers` call and assert error is returned
        let error: Error? = try waitFor { completion in
            controller.queryBannedUsers { result in
                completion(result.error)
            }
        }

        // Assert `ClientError.ChannelNotCreatedYet` is propagated to completion
        XCTAssert(error is ClientError.ChannelNotCreatedYet)
    }

    func test_queryBannedUsers_callsMemberUpdaterWithChannelScopedQuery() throws {
        // Simulate `queryBannedUsers` call
        controller.queryBannedUsers(
            with: BannedUserListQuery(
                filter: .equal(.bannedById, to: "leia"),
                sort: [.init(key: .createdAt, isAscending: true)],
                pagination: Pagination(pageSize: 10, offset: 20),
                excludeExpiredBans: true
            )
        ) { _ in }

        // Assert call is propagated to updater with the channel filter applied
        let query = try XCTUnwrap(env.memberUpdater!.queryBannedUsers_query)
        XCTAssertEqual(10, query.pagination.pageSize)
        XCTAssertEqual(20, query.pagination.offset)
        XCTAssertEqual(true, query.excludeExpiredBans)
        XCTAssertEqual([Sorting(key: BannedUserListSortingKey.createdAt, isAscending: true)], query.sort)
        let expectedFilter: [String: Any] = [
            "$and": [
                ["channel_cid": ["$eq": channelId.rawValue]],
                ["banned_by_id": ["$eq": "leia"]]
            ]
        ]
        AssertJSONEqual(
            try JSONEncoder.default.encode(XCTUnwrap(query.filter)),
            try JSONSerialization.data(withJSONObject: expectedFilter, options: [])
        )
    }

    func test_queryBannedUsers_whenNoFilterIsGiven_thenQueryIsScopedToTheChannel() throws {
        // Simulate `queryBannedUsers` call
        controller.queryBannedUsers { _ in }

        // Assert only the channel filter is sent
        let query = try XCTUnwrap(env.memberUpdater!.queryBannedUsers_query)
        XCTAssertEqual(Int.bannedUsersPageSize, query.pagination.pageSize)
        XCTAssertEqual(0, query.pagination.offset)
        XCTAssertEqual(false, query.excludeExpiredBans)
        XCTAssertTrue(query.sort.isEmpty)
        AssertJSONEqual(
            try JSONEncoder.default.encode(XCTUnwrap(query.filter)),
            ["channel_cid": ["$eq": channelId.rawValue]]
        )
    }

    func test_queryBannedUsers_propagatesResultFromUpdater() {
        let expectedBans: [BannedUser] = [.mock(user: .mock(id: "1"), cid: channelId)]

        // Simulate `queryBannedUsers` call and catch the completion
        nonisolated(unsafe) var completionBans: [BannedUser]?
        controller.queryBannedUsers {
            completionBans = $0.value
        }

        // Simulate successful update
        env.memberUpdater!.queryBannedUsers_completion!(.success(expectedBans))

        // Result is propagated to completion
        AssertAsync.willBeEqual(completionBans?.map(\.user.id), expectedBans.map(\.user.id))
    }

    func test_queryBannedUsers_propagatesErrorFromUpdater() {
        // Simulate `queryBannedUsers` call and catch the completion
        nonisolated(unsafe) var completionError: Error?
        controller.queryBannedUsers {
            completionError = $0.error
        }

        // Simulate failed update
        let testError = TestError()
        env.memberUpdater!.queryBannedUsers_completion!(.failure(testError))

        // Error is propagated to completion
        AssertAsync.willBeEqual(completionError as? TestError, testError)
    }

    func test_queryBannedUsers_keepsControllerAlive() {
        // Simulate `queryBannedUsers` call
        controller.queryBannedUsers { _ in }

        // Keep a weak ref so we can check if it's actually deallocated
        let weakController = { [weak controller] in controller }

        // (Try to) deallocate the controller
        // by not keeping any references to it
        controller = nil

        // Assert controller is kept alive
        AssertAsync.staysTrue(weakController() != nil)
    }

    // MARK: Synchronize registers active controller

    func test_synchronize_shouldRegistersActiveController() {
        let client = ChatClient.mock
        let channelQuery = ChannelQuery(cid: channelId)
        let channelListQuery = ChannelListQuery(filter: .containMembers(userIds: [.unique]))

        let controller = ChatChannelController(
            channelQuery: channelQuery,
            channelListQuery: channelListQuery,
            client: client
        )

        controller.synchronize()

        XCTAssert(controller.client === client)
        XCTAssert(client.syncRepository.activeChannelControllers.count == 1)
        XCTAssert(client.syncRepository.activeChannelControllers.allObjects.first === controller)
    }

    // MARK: shouldSendTypingEvents

    func test_shouldSendTypingEvents_default() throws {
        let userId = UserId.unique
        try client.databaseContainer.writeSynchronously {
            try $0.saveCurrentUser(payload: .dummy(userId: userId, privacySettings: nil))
        }

        let isEnabled = try waitFor { controller.shouldSendTypingEvents(completion: $0) }
        XCTAssertEqual(isEnabled, false)
    }

    func test_shouldSendTypingEvents_whenChannelEnabled_whenUserEnabled() throws {
        let userId = UserId.unique
        try client.databaseContainer.writeSynchronously {
            try $0.saveCurrentUser(payload: .dummy(
                userId: userId,
                privacySettings: .init(
                    typingIndicators: .init(enabled: true), readReceipts: nil
                )
            ))
        }

        writeAndWaitForMessageUpdates(count: 0, channelChanges: true) { session in
            try session.saveChannel(payload: .dummy(channel: .dummy(
                cid: self.channelId, ownCapabilities: [ChannelCapability.sendTypingEvents.rawValue]
            )))
        }

        let isEnabled = try waitFor { controller.shouldSendTypingEvents(completion: $0) }
        XCTAssertEqual(isEnabled, true)
    }

    func test_shouldSendTypingEvents_whenChannelDisabled_whenUserEnabled() throws {
        let userId = UserId.unique
        try client.databaseContainer.writeSynchronously {
            try $0.saveCurrentUser(payload: .dummy(
                userId: userId,
                privacySettings: .init(
                    typingIndicators: .init(enabled: true), readReceipts: nil
                )
            ))
        }

        writeAndWaitForMessageUpdates(count: 0, channelChanges: true) { session in
            try session.saveChannel(payload: .dummy(channel: .dummy(
                cid: self.channelId, ownCapabilities: []
            )))
        }
        
        let isEnabled = try waitFor { controller.shouldSendTypingEvents(completion: $0) }
        XCTAssertEqual(isEnabled, false)
    }

    func test_shouldSendTypingEvents_whenChannelEnabled_whenUserDisabled() throws {
        let userId = UserId.unique
        try client.databaseContainer.writeSynchronously {
            try $0.saveCurrentUser(payload: .dummy(
                userId: userId,
                privacySettings: .init(
                    typingIndicators: .init(enabled: false), readReceipts: nil
                )
            ))
        }

        writeAndWaitForMessageUpdates(count: 0, channelChanges: true) { session in
            try session.saveChannel(payload: .dummy(channel: .dummy(
                cid: self.channelId, ownCapabilities: [ChannelCapability.sendTypingEvents.rawValue]
            )))
        }

        let isEnabled = try waitFor { controller.shouldSendTypingEvents(completion: $0) }
        XCTAssertEqual(isEnabled, false)
    }

    func test_shouldSendTypingEvents_whenChannelDisabled_whenUserDisabled() throws {
        let userId = UserId.unique
        try client.databaseContainer.writeSynchronously {
            try $0.saveCurrentUser(payload: .dummy(
                userId: userId,
                privacySettings: .init(
                    typingIndicators: .init(enabled: false), readReceipts: nil
                )
            ))
        }

        writeAndWaitForMessageUpdates(count: 0, channelChanges: true) { session in
            try session.saveChannel(payload: .dummy(channel: .dummy(
                cid: self.channelId, ownCapabilities: []
            )))
        }

        let isEnabled = try waitFor { controller.shouldSendTypingEvents(completion: $0) }
        XCTAssertEqual(isEnabled, false)
    }

    // MARK: deinit

    func test_deinit_whenIsJumpingToMessage_doesNotDeleteAnyMessage() throws {
        // GIVEN
        controller = ChatChannelController(
            channelQuery: .init(cid: channelId),
            channelListQuery: nil,
            client: client,
            environment: env.environment
        )
        let messages: [MessagePayload] = [.dummy(), .dummy(), .dummy(), .dummy()]
        try setupChannel(
            channelPayload: .dummy(
                channel: .dummy(cid: channelId),
                messages: messages
            )
        )

        try client.mockDatabaseContainer.readSynchronously { session in
            let dto = try XCTUnwrap(session.channel(cid: self.channelId))
            XCTAssertEqual(dto.messages.count, messages.count)
        }

        // WHEN
        // Mid-page jump state must not wipe the cache on deinit, otherwise
        // `channel.latestMessages` (used for the channel list preview) would be lost.
        env.channelUpdater?.mockPaginationState.hasLoadedAllNextMessages = false

        // THEN
        env.channelUpdater?.cleanUp()
        controller = nil

        try client.mockDatabaseContainer.readSynchronously { session in
            let dto = try XCTUnwrap(session.channel(cid: self.channelId))
            XCTAssertEqual(messages.count, dto.messages.count)
        }
    }

    func test_deinit_whenIsNotJumpingToMessage_doesNotDeleteAnyMessage() throws {
        // GIVEN
        controller = ChatChannelController(
            channelQuery: .init(cid: channelId),
            channelListQuery: nil,
            client: client,
            environment: env.environment
        )
        let messages: [MessagePayload] = [.dummy(), .dummy(), .dummy(), .dummy()]
        try setupChannel(
            channelPayload: .dummy(
                channel: .dummy(cid: channelId),
                messages: messages
            )
        )

        try client.mockDatabaseContainer.readSynchronously { session in
            let dto = try XCTUnwrap(session.channel(cid: self.channelId))
            XCTAssertEqual(dto.messages.count, messages.count)
        }

        // WHEN
        XCTAssertEqual(controller.isJumpingToMessage, false)

        // THEN
        env.channelUpdater?.cleanUp()
        controller = nil
        try client.mockDatabaseContainer.readSynchronously { session in
            let dto = try XCTUnwrap(session.channel(cid: self.channelId))
            XCTAssertEqual(4, dto.messages.count)
        }
    }
    
    // MARK: - Delete Poll
    
    func test_deletePoll_callsPollsRepository_withSuccess() throws {
        // Prepare test values
        let pollId = String.unique
        
        // Simulate `deletePoll` call and capture error
        nonisolated(unsafe) var receivedError: Error?
        let error: Error? = try waitFor { completion in
            controller.deletePoll(pollId: pollId) { error in
                receivedError = error
                completion(error)
            }
            
            // Simulate successful response
            client.mockPollsRepository.deletePoll_completion?(nil)
        }
        
        // Assert
        XCTAssertNil(error)
        XCTAssertNil(receivedError)
    }
    
    func test_deletePoll_callsPollsRepository_withError() throws {
        // Prepare test values
        let pollId = String.unique
        let testError = TestError()
        
        // Simulate `deletePoll` call and capture error
        nonisolated(unsafe) var receivedError: Error?
        let error: Error? = try waitFor { completion in
            controller.deletePoll(pollId: pollId) { error in
                receivedError = error
                completion(error)
            }
            
            // Simulate error response
            client.mockPollsRepository.deletePoll_completion?(testError)
        }
        
        // Assert
        XCTAssertNotNil(error)
        XCTAssertNotNil(receivedError)
        XCTAssertEqual(receivedError as? TestError, testError)
    }
    
    // MARK: - Logout
    
    func test_channels_afterLogout() throws {
        controller = ChatChannelController(
            channelQuery: .init(cid: channelId),
            channelListQuery: nil,
            client: client,
            environment: env.environment
        )
        
        let messages: [MessagePayload] = [.dummy(), .dummy(), .dummy(), .dummy()]
        try setupChannel(
            channelPayload: .dummy(
                channel: .dummy(cid: channelId),
                messages: messages
            )
        )
        
        XCTAssertEqual(channelId, controller.cid)
        XCTAssertEqual(4, controller.messages.count)
        
        let expectation = XCTestExpectation(description: "Remove")
        client.databaseContainer.removeAllData { error in
            XCTAssertNil(error)
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: defaultTimeout)
        
        XCTAssertEqual(channelId, controller.cid)
        XCTAssertEqual(0, controller.messages.count)
    }

    // MARK: - Location Tests

    func test_sendStaticLocation_callsChannelUpdater() throws {
        // Given
        let location = LocationInfo(latitude: 123.45, longitude: 67.89)
        let messageId = MessageId.unique
        let text = "Custom message"
        let extraData: [String: RawJSON] = ["key": .string("value")]
        let quotedMessageId = MessageId.unique
        
        try client.databaseContainer.createChannel(cid: channelId)
        
        // When
        let exp = expectation(description: "sendStaticLocation")
        controller.sendStaticLocation(
            location,
            text: text,
            messageId: messageId,
            quotedMessageId: quotedMessageId,
            extraData: extraData
        ) { _ in
            exp.fulfill()
        }

        env.channelUpdater?.createNewMessage_completion?(.success(.mock()))

        wait(for: [exp], timeout: defaultTimeout)

        // Then
        XCTAssertEqual(env.channelUpdater?.createNewMessage_cid, channelId)
        XCTAssertEqual(env.channelUpdater?.createNewMessage_text, text)
        XCTAssertEqual(env.channelUpdater?.createNewMessage_isSilent, false)
        XCTAssertEqual(env.channelUpdater?.createNewMessage_quotedMessageId, quotedMessageId)
        XCTAssertEqual(env.channelUpdater?.createNewMessage_extraData, extraData)

        let messageLocation = env.channelUpdater?.createNewMessage_location
        XCTAssertEqual(messageLocation?.latitude, location.latitude)
        XCTAssertEqual(messageLocation?.longitude, location.longitude)
    }

    func test_startLiveLocationSharing_whenActiveLiveLocationExists_shouldStopActiveLocation() throws {
        // Given
        let location = LocationInfo(latitude: 123.45, longitude: 67.89)
        let existingMessageId = MessageId.unique
        try client.databaseContainer.createChannel(cid: channelId)
        let userId: UserId = .unique
        try client.databaseContainer.createCurrentUser(id: userId)

        // Simulate existing live location message
        try client.databaseContainer.writeSynchronously {
            try $0.saveMessage(
                payload: .dummy(
                    messageId: existingMessageId,
                    authorUserId: userId,
                    cid: self.channelId,
                    sharedLocation: .dummy(
                        channelId: self.channelId,
                        endAt: .distantFuture,
                        latitude: location.latitude,
                        longitude: location.longitude,
                        messageId: existingMessageId
                    )
                ),
                syncOwnReactions: false,
                cache: nil
            )
        }

        var existingMessage: MessageDTO? {
            client.databaseContainer.viewContext.message(id: existingMessageId)
        }

        XCTAssertEqual(existingMessage?.isActiveLiveLocation, true)

        // When
        let exp = expectation(description: "startLiveLocationSharing")
        controller.startLiveLocationSharing(location, endDate: .distantFuture) { result in
            XCTAssertNil(result.error)
            exp.fulfill()
        }

        env.channelUpdater?.createNewMessage_completion?(.success(.mock()))

        wait(for: [exp], timeout: defaultTimeout)

        // Then
        AssertAsync {
            Assert.willBeEqual(existingMessage?.isActiveLiveLocation, false)
        }
    }

    func test_startLiveLocationSharing_whenNoActiveLiveLocation_callsChannelUpdater() throws {
        // Given
        let location = LocationInfo(latitude: 123.45, longitude: 67.89)
        let text = "Custom message"
        let extraData: [String: RawJSON] = ["key": .string("value")]
        try client.databaseContainer.createChannel(cid: channelId)
        let userId: UserId = .unique
        try client.databaseContainer.createCurrentUser(id: userId)

        // When
        let exp = expectation(description: "startLiveLocationSharing")
        controller.startLiveLocationSharing(
            location,
            endDate: .distantFuture,
            text: text,
            extraData: extraData
        ) { _ in
            exp.fulfill()
        }

        env.channelUpdater?.createNewMessage_completion_result = .success(.mock())
        env.channelUpdater?.createNewMessage_completion?(.success(.mock()))

        wait(for: [exp], timeout: defaultTimeout)

        // Then
        XCTAssertEqual(env.channelUpdater?.createNewMessage_cid, channelId)
        XCTAssertEqual(env.channelUpdater?.createNewMessage_text, text)
        XCTAssertEqual(env.channelUpdater?.createNewMessage_extraData, extraData)
        
        let messageLocation = env.channelUpdater?.createNewMessage_location
        XCTAssertEqual(messageLocation?.latitude, location.latitude)
        XCTAssertEqual(messageLocation?.longitude, location.longitude)
    }

    // MARK: - setPushPreference

    func test_setPushPreference_callsUpdaterWithCorrectParameters() {
        // GIVEN
        let cid: ChannelId = channelId
        let level: PushPreferenceLevel = .directMentions
        let expectedPreference = PushPreferenceInput(
            channelCid: cid.rawValue,
            chatLevel: .directMentions,
            removeDisable: true
        )

        // WHEN
        controller.setPushPreference(level: level)

        // THEN
        XCTAssertEqual(env.channelUpdater?.setPushPreference_preference, expectedPreference)
        XCTAssertEqual(env.channelUpdater?.setPushPreference_cid, cid)
    }

    func test_setPushPreference_propagatesSuccess() {
        // GIVEN
        let level: PushPreferenceLevel = .all
        let expectedPreference = PushPreference(
            level: .all,
            disabledUntil: nil
        )

        // WHEN
        nonisolated(unsafe) var completionResult: Result<PushPreference, Error>?
        controller.setPushPreference(level: level) { result in
            completionResult = result
        }

        env.channelUpdater?.setPushPreference_completion_result = .success(expectedPreference)
        env.channelUpdater?.setPushPreference_completion_result?.invoke(with: env.channelUpdater?.setPushPreference_completion)

        // THEN
        AssertAsync.willBeEqual(completionResult?.value, expectedPreference)
    }

    func test_setPushPreference_propagatesError() {
        // GIVEN
        let level: PushPreferenceLevel = .directMentions
        let expectedError = TestError()

        // WHEN
        nonisolated(unsafe) var completionResult: Result<PushPreference, Error>?
        controller.setPushPreference(level: level) { result in
            completionResult = result
        }

        env.channelUpdater?.setPushPreference_completion_result = .failure(expectedError)
        env.channelUpdater?.setPushPreference_completion_result?.invoke(with: env.channelUpdater?.setPushPreference_completion)

        // THEN
        AssertAsync.willBeEqual(completionResult?.error as? TestError, expectedError)
    }

    // MARK: - snoozePushNotifications

    func test_snoozePushNotifications_callsUpdaterWithCorrectParameters() {
        // GIVEN
        let cid: ChannelId = channelId
        let date = Date().addingTimeInterval(3600)
        let expectedPreference = PushPreferenceInput(
            channelCid: cid.rawValue,
            chatLevel: .all,
            disabledUntil: date
        )

        // WHEN
        controller.snoozePushNotifications(until: date)

        // THEN
        XCTAssertEqual(env.channelUpdater?.setPushPreference_preference, expectedPreference)
        XCTAssertEqual(env.channelUpdater?.setPushPreference_cid, cid)
    }

    func test_snoozePushNotifications_propagatesSuccess() {
        // GIVEN
        let date = Date().addingTimeInterval(3600)
        let expectedPreference = PushPreference(
            level: .all,
            disabledUntil: date
        )

        // WHEN
        nonisolated(unsafe) var completionResult: Result<PushPreference, Error>?
        controller.snoozePushNotifications(until: date) { result in
            completionResult = result
        }

        env.channelUpdater?.setPushPreference_completion_result = .success(expectedPreference)
        env.channelUpdater?.setPushPreference_completion_result?.invoke(with: env.channelUpdater?.setPushPreference_completion)

        // THEN
        AssertAsync.willBeEqual(completionResult?.value, expectedPreference)
    }

    func test_snoozePushNotifications_propagatesError() {
        // GIVEN
        let date = Date().addingTimeInterval(3600)
        let expectedError = TestError()

        // WHEN
        nonisolated(unsafe) var completionResult: Result<PushPreference, Error>?
        controller.snoozePushNotifications(until: date) { result in
            completionResult = result
        }

        env.channelUpdater?.setPushPreference_completion_result = .failure(expectedError)
        env.channelUpdater?.setPushPreference_completion_result?.invoke(with: env.channelUpdater?.setPushPreference_completion)

        // THEN
        AssertAsync.willBeEqual(completionResult?.error as? TestError, expectedError)
    }

    // MARK: - Scheduled Messages

    func test_scheduleMessage_savesTheMentionsSilentAndSkipPush() throws {
        try client.databaseContainer.createCurrentUser()

        let scheduledMessage = try waitFor {
            controller.scheduleMessage(
                messageId: "scheduled-id",
                text: "Later",
                silent: true,
                mentionedUserIds: ["user-id"],
                mentionedHere: true,
                mentionedChannel: true,
                mentionedGroupIds: ["group-id"],
                mentionedRoles: ["admin"],
                skipPush: true,
                scheduledAt: Date().addingTimeInterval(3600),
                completion: $0
            )
        }.get()

        XCTAssertEqual(scheduledMessage.cid, channelId)
        XCTAssertEqual(scheduledMessage.message.text, "Later")
        XCTAssertNil(scheduledMessage.message.parentMessageId)
        XCTAssertTrue(scheduledMessage.message.isSilent)
        XCTAssertTrue(scheduledMessage.message.mentionedHere)
        XCTAssertTrue(scheduledMessage.message.mentionedChannel)
        XCTAssertEqual(scheduledMessage.message.mentionedRoles, ["admin"])
        let stored = try client.databaseContainer.readSynchronously { session in
            let message = session.scheduledMessage(id: "scheduled-id")?.message
            return [message?.mentionedUserIds == ["user-id"], message?.mentionedGroupIds == ["group-id"], message?.skipPush == true]
        }
        XCTAssertEqual(stored, [true, true, true])
    }

    func test_updateScheduledMessage_savesTheMentionsAndSilent() throws {
        try client.databaseContainer.createCurrentUser()
        _ = try waitFor {
            controller.scheduleMessage(messageId: "scheduled-id", text: "Later", scheduledAt: Date().addingTimeInterval(3600), completion: $0)
        }.get()

        let updated = try waitFor {
            controller.updateScheduledMessage(
                id: "scheduled-id",
                text: "Edited",
                silent: true,
                mentionedHere: true,
                mentionedChannel: true,
                mentionedGroupIds: ["group-id"],
                mentionedRoles: ["admin"],
                completion: $0
            )
        }.get()

        XCTAssertEqual(updated.message.text, "Edited")
        XCTAssertTrue(updated.message.isSilent)
        XCTAssertTrue(updated.message.mentionedHere)
        XCTAssertTrue(updated.message.mentionedChannel)
        XCTAssertEqual(updated.message.mentionedRoles, ["admin"])
        let groupIds = try client.databaseContainer.readSynchronously { $0.scheduledMessage(id: "scheduled-id")?.message?.mentionedGroupIds }
        XCTAssertEqual(groupIds, ["group-id"])
    }

    func test_scheduledMessagesUsage_whenTheChannelIsNotCreatedYet_fails() throws {
        controller = ChatChannelController(
            channelQuery: ChannelQuery(type: .messaging, id: nil, channelInput: ChannelInput()),
            channelListQuery: nil,
            client: client,
            isChannelAlreadyCreated: false
        )

        let result = try waitFor { controller.scheduledMessagesUsage(completion: $0) }

        XCTAssertTrue(result.error is ClientError.ChannelNotCreatedYet, "\(String(describing: result.error))")
    }

    func test_scheduledMessagesUsage_returnsTheCountsAndLimits() throws {
        let config = ChannelConfig.mock(scheduledMessagesMaxPerChannel: 1, scheduledMessagesMaxPerUser: 5)
        try client.databaseContainer.createCurrentUser()
        try client.databaseContainer.writeSynchronously { [channelId] session in
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: channelId!, config: config)))
        }
        _ = try waitFor {
            controller.scheduleMessage(text: "Later", scheduledAt: Date().addingTimeInterval(3600), completion: $0)
        }.get()

        let usage = try waitFor { controller.scheduledMessagesUsage(completion: $0) }.get()

        XCTAssertEqual(usage, ScheduledMessagesUsage(channelCount: 1, channelLimit: 1, userCount: 1, userLimit: 5))
    }

    func test_startWatching_whenTheQueryIncludesScheduledMessages_includesThemInTheRequest() {
        var query = ChannelQuery(cid: channelId)
        query.includeScheduledMessages = true
        controller = ChatChannelController(channelQuery: query, channelListQuery: nil, client: client, environment: env.environment)
        controller.startWatching(isInRecoveryMode: false)
        XCTAssertEqual(env.channelUpdater?.startWatching_includeScheduledMessages, true)
    }
}

// MARK: Test Helpers

extension ChannelController_Tests {
    // MARK: - Helpers

    func setupControllerForNewDirectMessageChannel(
        currentUserId: UserId,
        otherUserId: UserId,
        channelListQuery: ChannelListQuery? = nil
    ) {
        let channelInput = ChannelInput(
            name: nil,
            imageURL: nil,
            team: nil,
            members: [currentUserId, otherUserId],
            invites: [],
            filterTags: [],
            extraData: [:]
        )

        controller = ChatChannelController(
            channelQuery: .init(type: .messaging, id: nil, channelInput: channelInput),
            channelListQuery: channelListQuery,
            client: client,
            environment: env.environment,
            isChannelAlreadyCreated: false
        )
    }

    func setupControllerForNewChannel(
        query: ChannelQuery,
        channelListQuery: ChannelListQuery? = nil
    ) {
        controller = ChatChannelController(
            channelQuery: query,
            channelListQuery: channelListQuery,
            client: client,
            environment: env.environment,
            isChannelAlreadyCreated: false
        )
        controller.synchronize()
    }

    func setupControllerForNewMessageChannel(
        cid: ChannelId,
        channelListQuery: ChannelListQuery? = nil
    ) {
        controller = ChatChannelController(
            channelQuery: .init(type: cid.type, id: cid.id, channelInput: ChannelInput()),
            channelListQuery: channelListQuery,
            client: client,
            environment: env.environment,
            isChannelAlreadyCreated: false
        )
    }

    @discardableResult
    func setupChannel(
        channelPayload: ChannelPayload? = nil,
        withAllNextMessagesLoaded: Bool = true
    ) throws -> ChannelPayload {
        let channelPayload = channelPayload ?? dummyPayload(with: channelId, numberOfMessages: 1)

        let error: Error? = try waitFor { done in
            var returnedError: Error?
            waitForInitialMessagesUpdate(count: 0)
            guard !channelPayload.messages.isEmpty else { return done(nil) }

            waitForMessagesUpdate(count: channelPayload.messages.count) {
                do {
                    try client.databaseContainer.writeSynchronously { session in
                        // Create a channel with the provided payload
                        let dummyUserPayload: CurrentUserPayload = .dummy(userId: .unique, role: .user)
                        try session.saveCurrentUser(payload: dummyUserPayload)
                        try session.saveChannel(payload: channelPayload)
                        self.env?.channelUpdater?.mockPaginationState.hasLoadedAllNextMessages = withAllNextMessagesLoaded
                    }
                    returnedError = nil
                } catch {
                    returnedError = error
                }
            }
            done(returnedError)
        }

        if let error = error {
            throw error
        }

        return channelPayload
    }

    private func waitForInitialMessagesUpdate(count: Int, file: StaticString = #file, line: UInt = #line) {
        waitForMessagesUpdate(count: count) {}
    }

    private func writeAndWaitForMessageUpdates(
        count: Int,
        channelChanges: Bool = false,
        _ actions: @escaping @Sendable (DatabaseSession) throws -> Void,
        file: StaticString = #file,
        line: UInt = #line
    ) {
        waitForMessagesUpdate(count: count, channelChanges: channelChanges, file: file, line: line) {
            do {
                try client.databaseContainer.writeSynchronously(actions)
            } catch {
                XCTFail(error.localizedDescription)
            }
        }
    }

    private func createChannel(oldestMessageId: MessageId, newestMessageId: MessageId, channelReads: [ChannelReadPayload] = []) {
        let oldestMessage = MessagePayload.dummy(messageId: oldestMessageId, createdAt: Date().addingTimeInterval(-1000))
        let newestMessage = MessagePayload.dummy(messageId: newestMessageId, createdAt: Date().addingTimeInterval(1000))

        createChannel(messages: [oldestMessage, newestMessage], channelReads: channelReads)
    }

    private func createChannel(messages: [MessagePayload], channelReads: [ChannelReadPayload] = []) {
        let payload = dummyPayload(with: channelId, messages: messages, channelReads: channelReads)
        writeAndWaitForMessageUpdates(count: messages.count) {
            try $0.saveChannel(payload: payload, query: nil, cache: nil)
        }
    }

    private func mockHasLoadedAllPreviousMessages(_ value: Bool) throws {
        var pagination = try XCTUnwrap(env.channelUpdater?.mockPaginationState)
        pagination.hasLoadedAllPreviousMessages = value
        env.channelUpdater?.mockPaginationState = pagination
    }

    private func AssertFirstUnreadMessageIsOldestRegularMessageId(
        oldestMessageType: MessageType,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let userId = UserId.unique
        let channelRead = ChannelReadPayload(
            user: .dummy(userId: userId),
            lastReadAt: .unique,
            lastReadMessageId: nil,
            unreadMessagesCount: 3
        )
        let token = Token(rawValue: "", userId: userId, expiration: nil)
        controller.client.authenticationRepository.setMockToken(token)

        try client.databaseContainer.writeSynchronously {
            try $0.saveCurrentUser(payload: .dummy(userId: userId, role: .user))
        }

        let oldestMessageId = MessageId.unique
        let newestMessageId = MessageId.unique
        let newestMessage = MessagePayload.dummy(
            messageId: newestMessageId,
            text: "new",
            createdAt: Date().addingTimeInterval(1000)
        )

        let oldestMessage = MessagePayload.dummy(
            type: oldestMessageType,
            messageId: oldestMessageId,
            text: "old",
            createdAt: Date().addingTimeInterval(-1000)
        )
        let oldestRegularMessage = MessagePayload.dummy(
            type: .regular,
            messageId: .unique,
            text: "old regular",
            createdAt: Date().addingTimeInterval(-500)
        )

        createChannel(messages: [oldestMessage, oldestRegularMessage, newestMessage], channelReads: [channelRead])

        XCTAssertEqual(controller.firstUnreadMessageId, oldestRegularMessage.id, file: file, line: line)
    }

    private func waitForMessagesUpdate(count: Int, channelChanges: Bool = false, file: StaticString = #file, line: UInt = #line, block: () throws -> Void) {
        let messagesExpectation = expectation(description: "Messages update")
        let channelExpectation = channelChanges ? expectation(description: "Channel update") : nil
        StreamConcurrency.onMain {
            controller.delegate = ControllerUpdateWaiter(
                messagesCount: count,
                messagesExpectation: messagesExpectation,
                channelExpectation: channelExpectation
            )
        }
        do {
            try block()
        } catch {
            XCTFail(error.localizedDescription)
        }
        wait(
            for: [messagesExpectation, channelExpectation].compactMap { $0 },
            timeout: defaultTimeout
        )
    }
}

private class ControllerUpdateWaiter: ChatChannelControllerDelegate {
    @Atomic var messagesExpectation: XCTestExpectation?
    @Atomic private var expectedMessagesCount: Int

    @Atomic var didUpdateChannel: ChatChannel?
    @Atomic var didUpdateMessagesCount: Int?
    @Atomic var channelExpectation: XCTestExpectation?

    init(messagesCount: Int, messagesExpectation: XCTestExpectation?, channelExpectation: XCTestExpectation?) {
        expectedMessagesCount = messagesCount
        self.channelExpectation = channelExpectation
        self.messagesExpectation = messagesExpectation
    }

    func channelController(_ channelController: ChatChannelController, didUpdateMessages changes: [ListChange<ChatMessage>]) {
        DispatchQueue.main.async {
            self.didUpdateMessagesCount = channelController.messages.count
            if self.expectedMessagesCount == channelController.messages.count {
                self.messagesExpectation?.fulfill()
                self.messagesExpectation = nil
            }
        }
    }

    func channelController(_ channelController: ChatChannelController, didUpdateChannel channel: EntityChange<ChatChannel>) {
        DispatchQueue.main.async {
            self.didUpdateChannel = channel.item
            self.channelExpectation?.fulfill()
        }
    }
}

private class TestEnvironment {
    var channelUpdater: ChannelUpdater_Mock?
    var memberUpdater: ChannelMemberUpdater_Mock?
    var eventSender: TypingEventsSender_Mock?

    lazy var environment: ChatChannelController.Environment = .init(
        channelUpdaterBuilder: { [unowned self] in
            self.channelUpdater = ChannelUpdater_Mock(
                channelRepository: $0,
                messageRepository: $1,
                paginationStateHandler: $2,
                database: $3,
                apiClient: $4
            )
            return self.channelUpdater!
        },
        memberUpdaterBuilder: { [unowned self] in
            self.memberUpdater = ChannelMemberUpdater_Mock(database: $0, apiClient: $1)
            return self.memberUpdater!
        },
        eventSenderBuilder: { [unowned self] in
            self.eventSender = TypingEventsSender_Mock(database: $0, apiClient: $1)
            return self.eventSender!
        }
    )
}
