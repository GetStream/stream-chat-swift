//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class SyncOperations_Tests: XCTestCase {
    var client: ChatClient_Mock!
    var syncRepository: SyncRepository_Mock!
    var database: DatabaseContainer_Spy!

    override func setUp() {
        super.setUp()
        client = ChatClient_Mock(config: ChatClientConfig(apiKeyString: .unique))
        database = client.mockDatabaseContainer
        syncRepository = client.mockSyncRepository
    }

    override func tearDown() {
        super.tearDown()
        client = nil
        syncRepository = nil
        database = nil
    }

    // MARK: - SyncEventsOperation

    func test_SyncEventsOperation_pendingDate_syncFailure_shouldRetry() throws {
        let context = SyncContext(lastSyncAt: .init())
        context.localChannelIds = [ChannelId.unique]
        try database.createCurrentUser()
        let originalDate = Date().addingTimeInterval(-3600)
        try database.writeSynchronously { session in
            session.currentUser?.lastSynchedEventDate = originalDate.bridgeDate
        }
        let operation = SyncEventsOperation(syncRepository: syncRepository, context: context, recovery: false)
        syncRepository.syncMissingEventsResult = .failure(.syncEndpointFailed(ClientError("")))

        operation.startAndWaitForCompletion()

        XCTAssertEqual(context.synchedChannelIds.count, 0)
        XCTAssertNearlySameDate(database.viewContext.currentUser?.lastSynchedEventDate?.bridgeDate, originalDate)
        XCTAssertCall(
            "syncChannelsEvents(channelIds:lastSyncAt:isRecovery:watch:alreadySyncedChannelIds:completion:)",
            on: syncRepository,
            times: 3
        )
    }

    func test_SyncEventsOperation_pendingDate_syncSuccess_shouldUpdateLastPendingConnectionDate() throws {
        let context = SyncContext(lastSyncAt: .init())
        context.localChannelIds = [ChannelId.unique]
        try database.createCurrentUser()
        try database.writeSynchronously { session in
            session.currentUser?.lastSynchedEventDate = DBDate().addingTimeInterval(-3600)
        }

        let operation = SyncEventsOperation(syncRepository: syncRepository, context: context, recovery: false)
        syncRepository.syncMissingEventsResult = .success([.unique, .unique])

        operation.startAndWaitForCompletion()

        XCTAssertEqual(context.synchedChannelIds.count, 2)
        XCTAssertCall(
            "syncChannelsEvents(channelIds:lastSyncAt:isRecovery:watch:alreadySyncedChannelIds:completion:)",
            on: syncRepository,
            times: 1
        )
    }
    
    func test_SyncEventsOperation_limitChannelIdsTo100() throws {
        let context = SyncContext(lastSyncAt: .init())
        context.localChannelIds = Set((0..<255).map { ChannelId(type: .messaging, id: "\($0)") })
        try database.createCurrentUser()
        try database.writeSynchronously { session in
            session.currentUser?.lastSynchedEventDate = DBDate().addingTimeInterval(-3600)
        }

        let operation = SyncEventsOperation(syncRepository: syncRepository, context: context, recovery: false)
        syncRepository.syncMissingEventsResult = .success([.unique])

        operation.startAndWaitForCompletion()

        XCTAssertEqual(syncRepository.syncMissingEvents_syncChannels?.count, 100)
        XCTAssertCall(
            "syncChannelsEvents(channelIds:lastSyncAt:isRecovery:watch:alreadySyncedChannelIds:completion:)",
            on: syncRepository,
            times: 1
        )
    }

    func test_SyncEventsOperation_whenOverTheLimit_syncsGroupedChannelListsChannelsFirst() throws {
        let context = SyncContext(lastSyncAt: .init())
        let groupedChannelIds = Set((0..<10).map { _ in ChannelId.unique })
        context.localChannelIds = Set((0..<120).map { _ in ChannelId.unique }).union(groupedChannelIds)
        context.groupedChannelIds = ["all": groupedChannelIds]
        try database.createCurrentUser()
        try database.writeSynchronously { session in
            session.currentUser?.lastSynchedEventDate = DBDate().addingTimeInterval(-3600)
        }

        let operation = SyncEventsOperation(syncRepository: syncRepository, context: context, recovery: false)
        syncRepository.syncMissingEventsResult = .success([])

        operation.startAndWaitForCompletion()

        let syncedChannelIds = Set(syncRepository.syncMissingEvents_syncChannels ?? [])
        XCTAssertEqual(100, syncedChannelIds.count)
        XCTAssertTrue(groupedChannelIds.isSubset(of: syncedChannelIds))
    }

    func test_SyncEventsOperation_whenGroupExceedsTheLimit_syncsSmallerGroupsAndOtherChannelsFirst() throws {
        let context = SyncContext(lastSyncAt: .init())
        let largeGroupChannelIds = Set((0..<130).map { _ in ChannelId.unique })
        let smallGroupChannelIds = Set((0..<20).map { _ in ChannelId.unique })
        let controllerChannelId = ChannelId.unique
        context.localChannelIds = largeGroupChannelIds.union(smallGroupChannelIds).union([controllerChannelId])
        context.groupedChannelIds = ["large": largeGroupChannelIds, "small": smallGroupChannelIds]
        try database.createCurrentUser()
        try database.writeSynchronously { session in
            session.currentUser?.lastSynchedEventDate = DBDate().addingTimeInterval(-3600)
        }

        let operation = SyncEventsOperation(syncRepository: syncRepository, context: context, recovery: false)
        syncRepository.syncMissingEventsResult = .success([])

        operation.startAndWaitForCompletion()

        let syncedChannelIds = Set(syncRepository.syncMissingEvents_syncChannels ?? [])
        XCTAssertEqual(100, syncedChannelIds.count)
        XCTAssertTrue(smallGroupChannelIds.isSubset(of: syncedChannelIds))
        XCTAssertTrue(syncedChannelIds.contains(controllerChannelId))
    }

    func test_SyncEventsOperation_whenGroupWasResetToFirstPage_doesNotPrioritizeItsChannels() throws {
        let context = SyncContext(lastSyncAt: .init())
        let resetGroupChannelIds = Set((0..<50).map { _ in ChannelId.unique })
        let keptGroupChannelIds = Set((0..<60).map { _ in ChannelId.unique })
        context.localChannelIds = Set((0..<120).map { _ in ChannelId.unique }).union(resetGroupChannelIds).union(keptGroupChannelIds)
        context.groupedChannelIds = ["reset": resetGroupChannelIds, "kept": keptGroupChannelIds]
        context.refreshedChannelGroups = [ChannelGroup(groupKey: "reset", channels: [], unreadChannels: 0)]
        try database.createCurrentUser()
        try database.writeSynchronously { session in
            session.currentUser?.lastSynchedEventDate = DBDate().addingTimeInterval(-3600)
        }

        let operation = SyncEventsOperation(syncRepository: syncRepository, context: context, recovery: false)
        syncRepository.syncMissingEventsResult = .success([])

        operation.startAndWaitForCompletion()

        let syncedChannelIds = Set(syncRepository.syncMissingEvents_syncChannels ?? [])
        XCTAssertEqual(100, syncedChannelIds.count)
        XCTAssertTrue(keptGroupChannelIds.isSubset(of: syncedChannelIds))
    }

    // MARK: - WatchChannelOperation

    func test_WatchChannelOperation_notAvailableOnRemote() {
        let context = SyncContext(lastSyncAt: .init())
        let controller = ChatChannelController_Spy(client: client)
        controller.state = .initialized
        syncRepository.startTrackingChannelController(controller)
        let operation = WatchChannelOperation(controller: controller, context: context, recovery: true, syncRepository: syncRepository)

        operation.startAndWaitForCompletion()

        XCTAssertEqual(context.watchedAndSynchedChannelIds.count, 0)
        XCTAssertNotCall("recoverWatchedChannel(recovery:completion:)", on: controller)
    }

    func test_WatchChannelOperation_whenControllerUntrackedBeforeExecution_doesNotWatch() {
        let context = SyncContext(lastSyncAt: .init())
        let controller = ChatChannelController_Spy(client: client)
        controller.state = .remoteDataFetched
        syncRepository.startTrackingChannelController(controller)
        let operation = WatchChannelOperation(controller: controller, context: context, recovery: true, syncRepository: syncRepository)

        syncRepository.stopTrackingChannelController(controller)
        operation.startAndWaitForCompletion()

        XCTAssertEqual(context.watchedAndSynchedChannelIds.count, 0)
        XCTAssertNotCall("recoverWatchedChannel(recovery:completion:)", on: controller)
    }

    func test_WatchChannelOperation_availableOnRemote_alreadySynched() {
        let context = SyncContext(lastSyncAt: .init())
        let controller = ChatChannelController_Spy(client: client)
        controller.state = .remoteDataFetched
        syncRepository.startTrackingChannelController(controller)
        context.synchedChannelIds.insert(controller.cid!)

        let operation = WatchChannelOperation(controller: controller, context: context, recovery: true, syncRepository: syncRepository)

        operation.startAndWaitForCompletion()

        XCTAssertEqual(context.watchedAndSynchedChannelIds.count, 1)
        XCTAssertCall("recoverWatchedChannel(recovery:completion:)", on: controller)
    }

    func test_WatchChannelOperation_availableOnRemote_notSynched() {
        let context = SyncContext(lastSyncAt: .init())
        let controller = ChatChannelController_Spy(client: client)
        controller.state = .remoteDataFetched
        syncRepository.startTrackingChannelController(controller)

        let operation = WatchChannelOperation(controller: controller, context: context, recovery: true, syncRepository: syncRepository)

        operation.startAndWaitForCompletion()

        XCTAssertEqual(context.watchedAndSynchedChannelIds.count, 1)
        XCTAssertEqual(context.synchedChannelIds.count, 0)
        XCTAssertCall("recoverWatchedChannel(recovery:completion:)", on: controller)
    }

    func test_WatchChannelOperation_availableOnRemote_notSynched_watchFailure_shouldRetry() {
        let context = SyncContext(lastSyncAt: .init())
        let controller = ChatChannelController_Spy(client: client)
        controller.state = .remoteDataFetched
        controller.watchActiveChannelError = ClientError("")
        syncRepository.startTrackingChannelController(controller)

        let operation = WatchChannelOperation(controller: controller, context: context, recovery: true, syncRepository: syncRepository)

        operation.startAndWaitForCompletion()

        XCTAssertEqual(context.watchedAndSynchedChannelIds.count, 0)
        XCTAssertCall("recoverWatchedChannel(recovery:completion:)", on: controller, times: 3)
    }

    func test_WatchChannelOperation_availableOnRemote_notSynched_watchSuccess() {
        let context = SyncContext(lastSyncAt: .init())
        let controller = ChatChannelController_Spy(client: client)
        controller.state = .remoteDataFetched
        controller.watchActiveChannelError = nil
        syncRepository.startTrackingChannelController(controller)

        let operation = WatchChannelOperation(controller: controller, context: context, recovery: true, syncRepository: syncRepository)

        operation.startAndWaitForCompletion()

        XCTAssertEqual(context.watchedAndSynchedChannelIds.count, 1)
        XCTAssertCall("recoverWatchedChannel(recovery:completion:)", on: controller, times: 1)
    }

    func test_WatchChannelOperation_chat_whenUntrackedBeforeExecution_doesNotWatch() {
        let context = SyncContext(lastSyncAt: .init())
        let chat = Chat_Spy(
            chatClient: client,
            channelQuery: .init(cid: Chat_Mock.cid),
            channelListQuery: nil
        )
        syncRepository.startTrackingChat(chat)
        let operation = WatchChannelOperation(chat: chat, context: context, syncRepository: syncRepository)

        syncRepository.stopTrackingChat(chat)
        operation.startAndWaitForCompletion()

        XCTAssertEqual(context.watchedAndSynchedChannelIds.count, 0)
        XCTAssertNotCall("watch()", on: chat)
    }

    // MARK: - WatchChannelOperation with LivestreamChannelController

    func test_WatchChannelOperation_livestreamController_nilController() {
        let context = SyncContext(lastSyncAt: .init())
        weak var weakController: LivestreamChannelController_Spy?
        var operation: WatchChannelOperation!
        
        do {
            let controller = LivestreamChannelController_Spy(client: client)
            weakController = controller
            syncRepository.startTrackingLivestreamController(controller)
            operation = WatchChannelOperation(livestreamController: controller, context: context, recovery: true, syncRepository: syncRepository)
            // Let controller be released
        }
        
        XCTAssertNil(weakController)
        
        operation.startAndWaitForCompletion()
        
        XCTAssertEqual(context.watchedAndSynchedChannelIds.count, 0)
    }

    func test_WatchChannelOperation_livestreamController_whenUntrackedBeforeExecution_doesNotWatch() {
        let context = SyncContext(lastSyncAt: .init())
        let controller = LivestreamChannelController_Spy(client: client)
        syncRepository.startTrackingLivestreamController(controller)
        let operation = WatchChannelOperation(livestreamController: controller, context: context, recovery: true, syncRepository: syncRepository)

        syncRepository.stopTrackingLivestreamController(controller)
        operation.startAndWaitForCompletion()

        XCTAssertEqual(context.watchedAndSynchedChannelIds.count, 0)
        XCTAssertNotCall("startWatching(isInRecoveryMode:completion:)", on: controller)
    }
    
    func test_WatchChannelOperation_livestreamController_startWatchingSuccess() {
        let context = SyncContext(lastSyncAt: .init())
        let controller = LivestreamChannelController_Spy(client: client)
        controller.startWatchingError = nil
        syncRepository.startTrackingLivestreamController(controller)
        
        let operation = WatchChannelOperation(livestreamController: controller, context: context, recovery: true, syncRepository: syncRepository)
        
        operation.startAndWaitForCompletion()
        
        XCTAssertEqual(context.watchedAndSynchedChannelIds.count, 1)
        XCTAssertTrue(context.watchedAndSynchedChannelIds.contains(controller.cid!))
        XCTAssertCall("startWatching(isInRecoveryMode:completion:)", on: controller)
    }
    
    func test_WatchChannelOperation_livestreamController_startWatchingFailure_shouldRetry() {
        let context = SyncContext(lastSyncAt: .init())
        let controller = LivestreamChannelController_Spy(client: client)
        controller.startWatchingError = ClientError("Watch failed")
        syncRepository.startTrackingLivestreamController(controller)
        
        let operation = WatchChannelOperation(livestreamController: controller, context: context, recovery: false, syncRepository: syncRepository)
        
        operation.startAndWaitForCompletion()
        
        XCTAssertEqual(context.watchedAndSynchedChannelIds.count, 0)
        XCTAssertCall("startWatching(isInRecoveryMode:completion:)", on: controller, times: 3)
    }

    private func allChannels() throws -> [ChannelDTO] {
        try database.viewContext.fetch(ChannelDTO.allChannelsFetchRequest)
    }

    private func addChannel(with cid: ChannelId, numberOfMessages: Int) throws {
        try database.writeSynchronously { session in
            try session.saveChannel(payload: self.dummyPayload(with: cid, numberOfMessages: numberOfMessages))
        }
        database.writeSessionCounter = 0
    }
}

extension Operation {
    fileprivate func startAndWaitForCompletion() {
        start()
        waitUntilFinished()
    }
}
