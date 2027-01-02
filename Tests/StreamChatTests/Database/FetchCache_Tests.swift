//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

import CoreData
@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class FetchCache_Tests: XCTestCase {
    func test_canBeAccessedFromMultipleThreads_sameRequest_sameInstance_shouldOnlyKeepOne() throws {
        let cache = FetchCache()
        let request = createRequest()

        DispatchQueue.concurrentPerform(iterations: 10) { _ in
            let objectIDs = tenIds
            cache.set(request, objectIds: objectIDs)
        }

        XCTAssertEqual(cache.cacheEntriesCount, 1)
    }

    func test_fetchRequestWrapper_sameRequest_differentInstance_shouldOnlyKeepOne() {
        let cache = FetchCache()

        DispatchQueue.concurrentPerform(iterations: 10) { _ in
            let objectIDs = tenIds
            let request = createRequest()

            XCTAssertTrue(!(request.entityName ?? "").isEmpty)

            cache.set(request, objectIds: objectIDs)
        }

        XCTAssertEqual(cache.cacheEntriesCount, 1)
    }

    func test_get_whenDispatchWorkerPoolIsSaturated_shouldStillReturn() {
        let cache = FetchCache()
        let request = createRequest()

        // Occupy the libdispatch worker pool with blocked tasks, mirroring many Core Data contexts
        // stuck in `performAndWait` at once. A barrier write enqueued now cannot find a free worker.
        let unblockWorkers = DispatchSemaphore(value: 0)
        let workerCount = 128
        for _ in 0..<workerCount {
            DispatchQueue.global(qos: .userInitiated).async { unblockWorkers.wait() }
        }
        Thread.sleep(forTimeInterval: 0.2)

        cache.set(request, objectIds: tenIds)

        // The reader runs on a non-dispatch thread, like a Core Data context thread inside
        // `performAndWait`. It must not depend on a dispatch worker becoming available.
        let getReturned = expectation(description: "get returned")
        let reader = Thread {
            _ = cache.get(request)
            getReturned.fulfill()
        }
        reader.start()

        wait(for: [getReturned], timeout: 5)
        (0..<workerCount).forEach { _ in unblockWorkers.signal() }
    }

    func test_fetchRequestWrapper_sameRequest_differentSortDescriptorOrder_shouldHaveDifferentHashValue() {
        let cache = FetchCache()
        let objectIDs = tenIds
        let request = createRequest(sortDescriptors: [
            NSSortDescriptor(keyPath: \QueuedRequestDTO.date, ascending: false),
            NSSortDescriptor(keyPath: \QueuedRequestDTO.date, ascending: true)
        ])
        let request2 = createRequest(sortDescriptors: [
            NSSortDescriptor(keyPath: \QueuedRequestDTO.date, ascending: true),
            NSSortDescriptor(keyPath: \QueuedRequestDTO.date, ascending: false)
        ])
        let request3 = createRequest(sortDescriptors: [
            NSSortDescriptor(keyPath: \QueuedRequestDTO.date, ascending: true)
        ])

        cache.set(request, objectIds: objectIDs)
        cache.set(request2, objectIds: objectIDs)
        cache.set(request3, objectIds: objectIDs)

        XCTAssertEqual(cache.cacheEntriesCount, 3)
    }

    func test_fetchRequestWrapper_distinguishesOffsetPendingChangesFaultsAndPrefetching() {
        let cache = FetchCache()

        let base = createRequest()
        let differentOffset = createRequest()
        differentOffset.fetchOffset = 5

        let differentPending = createRequest()
        differentPending.includesPendingChanges = false

        let differentFaults = createRequest()
        differentFaults.returnsObjectsAsFaults = false

        let differentPrefetch = createRequest()
        differentPrefetch.relationshipKeyPathsForPrefetching = ["channel"]

        cache.set(base, objectIds: tenIds)
        cache.set(differentOffset, objectIds: tenIds)
        cache.set(differentPending, objectIds: tenIds)
        cache.set(differentFaults, objectIds: tenIds)
        cache.set(differentPrefetch, objectIds: tenIds)

        XCTAssertEqual(cache.cacheEntriesCount, 5)
    }

    func test_fetchCache_isIsolatedAcrossDatabaseContainers() throws {
        let firstContainer = DatabaseContainer_Spy(kind: .inMemory)
        let secondContainer = DatabaseContainer_Spy(kind: .inMemory)
        let userId = UserId.unique

        try firstContainer.createUser(id: userId)
        try secondContainer.createUser(id: userId)

        let firstUser = try firstContainer.readSynchronously { $0.user(id: userId)?.id }
        let secondUser = try secondContainer.readSynchronously { $0.user(id: userId)?.id }

        XCTAssertEqual(firstUser, userId)
        XCTAssertEqual(secondUser, userId)
    }

    func test_fetchCache_bypassesCacheWhenMatchingEntityHasPendingUpdate() throws {
        let container = DatabaseContainer_Spy(kind: .inMemory)
        let userId = UserId.unique
        try container.writeSynchronously { session in
            try session.saveUser(payload: UserPayload.dummy(userId: userId, isOnline: false))
        }

        try container.writeSynchronously { session in
            let context = try XCTUnwrap(session as? NSManagedObjectContext)
            let onlineRequest = NSFetchRequest<UserDTO>(entityName: UserDTO.entityName)
            onlineRequest.predicate = NSPredicate(format: "id == %@ AND isOnline == YES", userId)

            XCTAssertTrue(UserDTO.load(by: onlineRequest, context: context).isEmpty)

            let user = try XCTUnwrap(session.user(id: userId))
            user.isOnline = true

            XCTAssertEqual(UserDTO.load(by: onlineRequest, context: context).map(\.id), [userId])
        }
    }
    
    func test_fetchCache_usesCacheForIdentifierLookup_whenMatchingEntityHasPendingUpdate() throws {
        let container = DatabaseContainer_Spy(kind: .inMemory)
        let userId = UserId.unique
        let otherUserId = UserId.unique
        try container.createUser(id: userId)
        try container.createUser(id: otherUserId)

        try container.writeSynchronously { session in
            let context = try XCTUnwrap(session as? NSManagedObjectContext)
            let user = try XCTUnwrap(session.user(id: userId))
            let otherUser = try XCTUnwrap(session.user(id: otherUserId))
            let request = UserDTO.fetchRequest(id: userId)
            user.isOnline.toggle()

            // A cached result that differs from the stored one shows which of the two is returned.
            container.fetchCache.set(request, objectIds: [otherUser.objectID])

            XCTAssertEqual(UserDTO.load(by: request, context: context).map(\.id), [otherUserId])
        }
    }

    // MARK: - Test Data

    private var tenIds: [TestId] {
        (1...10).map { _ in TestId() }
    }

    private func createRequest(sortDescriptors: [NSSortDescriptor]? = nil) -> NSFetchRequest<QueuedRequestDTO> {
        let request = NSFetchRequest<QueuedRequestDTO>(entityName: QueuedRequestDTO.entityName)
        request.sortDescriptors = sortDescriptors ?? [
            NSSortDescriptor(keyPath: \QueuedRequestDTO.date, ascending: false),
            NSSortDescriptor(keyPath: \QueuedRequestDTO.date, ascending: true)
        ]
        request.predicate = NSPredicate(format: "id == 1")
        request.fetchLimit = 3
        return request
    }
}

class TestId: NSManagedObjectID, @unchecked Sendable {
    override func uriRepresentation() -> URL {
        URL(string: "file://a")!
    }
}
