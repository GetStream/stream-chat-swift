//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import CoreData
@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class DatabaseContainer_Tests: XCTestCase {
    func test_databaseContainer_isInitialized_withInMemoryPreset() {
        _ = DatabaseContainer(kind: .inMemory)
    }

    func test_databaseContainer_isInitialized_withOnDiskPreset() {
        let dbURL = URL.newTemporaryFileURL()
        _ = DatabaseContainer(kind: .onDisk(databaseFileURL: dbURL))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dbURL.path))
    }

    func test_databaseContainer_switchesToInMemory_whenInitializedWithIncorrectURL() {
        let dbURL = URL(fileURLWithPath: "/") // This URL is not writable
        let db = DatabaseContainer(kind: .onDisk(databaseFileURL: dbURL))
        // Assert that we've switched to in-memory type
        XCTAssertEqual(db.persistentStoreDescriptions.first?.url, URL(fileURLWithPath: "/dev/null"))
    }

    func test_writeCompletionBlockIsCalled() throws {
        let container = DatabaseContainer(kind: .inMemory)
        let goldenPathExpectation = expectation(description: "gold")

        // Write a valid entity to DB and wait for the completion block to be called
        try container.writeSynchronously { session in
            container.write({ session in
                let context = session as! NSManagedObjectContext
                let userDTO = NSEntityDescription.insertNewObject(forEntityName: "UserDTO", into: context) as! UserDTO
                userDTO.id = .unique
                userDTO.extraData = "{}".data(using: .utf8)!
                userDTO.isOnline = false
                userDTO.userCreatedAt = .init()
                userDTO.userUpdatedAt = .init()
                userDTO.userRoleRaw = "user"
                userDTO.teams = []
            }, completion: { error in
                XCTAssertNil(error)
                goldenPathExpectation.fulfill()
            })
        }

        wait(for: [goldenPathExpectation], timeout: defaultTimeout)
        let errorPathExpectation = expectation(description: "error")

        // Write an invalid entity to DB and wait for the completion block to be called with error
        container.write({ session in
            let context = session as! NSManagedObjectContext
            NSEntityDescription.insertNewObject(forEntityName: "UserDTO", into: context)
            // Team id is not set, this should produce an error
        }, completion: { error in
            XCTAssertNotNil(error)
            errorPathExpectation.fulfill()
        })

        wait(for: [errorPathExpectation], timeout: defaultTimeout)
    }
    
    func test_removingAllData() throws {
        let container = DatabaseContainer(kind: .inMemory)

        // Create dummy local download
        let localDownload = URL.streamAttachmentLocalStorageURL(forRelativePath: "mypath")
        try FileManager.default.createDirectory(at: localDownload.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "1".write(to: localDownload, atomically: false, encoding: .utf8)
        
        // Create data for all our entities in the DB
        try writeDataForAllEntities(to: container)

        // Fetch the data from all out entities
        let totalEntities = container.managedObjectModel.entities.count
        var entitiesWithData: [String] = []
        var entitiesWithoutData: [String] = []
        container.managedObjectModel.entities.forEach { entityDescription in
            let entityName = entityDescription.name ?? ""
            let fetchRequest = NSFetchRequest<NSManagedObject>(entityName: entityName)
            do {
                let fetchedObjects = try container.viewContext.fetch(fetchRequest)
                if fetchedObjects.isEmpty {
                    entitiesWithoutData.append(entityName)
                } else {
                    entitiesWithData.append(entityName)
                }
            } catch {
                XCTFail(error.localizedDescription)
            }
        }

        // Here we test that we inserted all DB Entities that we have.
        // Whenever we create a new entities, we will need to add to the random data
        // generator to make sure there are no issues when removing all data.
        XCTAssertEqual(entitiesWithData.count, totalEntities)
        XCTAssertTrue(entitiesWithoutData.isEmpty, "The following entities were not added \(entitiesWithoutData)")

        // Delete the data
        let expectation = expectation(description: "removeAllData completion")
        container.removeAllData { error in
            if let error = error {
                XCTFail("removeAllData failed with \(error)")
            }
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: defaultTimeout)

        // Assert the DB is empty by trying to fetch all possible entities
        try container.managedObjectModel.entities.forEach { entityDescription in
            let fetchRequrest = NSFetchRequest<NSManagedObject>(entityName: entityDescription.name!)
            let fetchedObjects = try container.viewContext.fetch(fetchRequrest)
            XCTAssertTrue(fetchedObjects.isEmpty)
        }

        // Assert that currentUser cache has been deleted
        container.allContext.forEach { context in
            context.performAndWait {
                XCTAssertNil(context.currentUser)
            }
        }
        
        // Assert that local downloads were removed
        XCTAssertEqual(false, FileManager.default.fileExists(atPath: URL.streamAttachmentDownloadsDirectory().path))
    }
    
    func test_removingAllData_whileAnotherWrite() throws {
        let container = DatabaseContainer(kind: .inMemory)
        try writeDataForAllEntities(to: container)
        
        // Schedule saving just before removing it all
        container.write { session in
            try session.saveChannel(payload: self.dummyPayload(with: .unique), query: nil, cache: nil)
        }
        
        let expectation = XCTestExpectation(description: "Remove")
        container.removeAllData { error in
            XCTAssertNil(error)
            expectation.fulfill()
        }
        
        wait(for: [expectation], timeout: defaultTimeout)
        
        let counts = try container.readSynchronously { session in
            guard let context = session as? NSManagedObjectContext else { return [String: Int]() }
            var counts = [String: Int]()
            let requests = container.managedObjectModel.entities
                .compactMap(\.name)
                .map { NSFetchRequest<NSManagedObject>(entityName: $0) }
            for request in requests {
                let count = try context.count(for: request)
                counts[request.entityName!] = count
            }
            return counts
        }
        for count in counts {
            XCTAssertEqual(0, count.value, count.key)
        }
    }

    func test_removingAllData_whenMainContextIsBusy_doesNotBlockWriter() throws {
        let container = DatabaseContainer(kind: .inMemory)
        try container.createCurrentUser()
        let writer = container.writableContext
        let writerBlockFinished = DispatchSemaphore(value: 0)
        let removalFinished = DispatchSemaphore(value: 0)
        let error: Error? = try waitFor { completion in
            container.viewContext.performAndWait {
                XCTAssertTrue(Thread.isMainThread)
                _ = container.viewContext.currentUser
                container.removeAllData { error in
                    removalFinished.signal()
                    completion(error)
                }
                writer.perform {
                    writerBlockFinished.signal()
                }

                // Bound the main queue's wait so a writer waiting for main fails without hanging the runner.
                XCTAssertEqual(
                    writerBlockFinished.wait(timeout: .now() + waitForTimeout),
                    .success,
                    "Writer timed out while logout waited for the main context"
                )
                XCTAssertEqual(
                    removalFinished.wait(timeout: .now()),
                    .timedOut,
                    "Logout completed before the main context was cleaned"
                )
            }
        }

        XCTAssertNil(error)
        XCTAssertNil(container.viewContext.currentUser)
        let currentUserId = try container.readSynchronously { $0.currentUser?.user.id }
        XCTAssertNil(currentUserId)
    }

    func test_databaseContainer_removesAllData_whenShouldFlushOnStartIsTrue() throws {
        // Create a new on-disc database with the test data model
        let dbURL = URL.newTemporaryFileURL()
        var database: DatabaseContainer_Spy? = DatabaseContainer_Spy(
            kind: .onDisk(databaseFileURL: dbURL),
            modelName: "TestDataModel",
            bundle: .testTools
        )
        database?.shouldCleanUpTempDBFiles = false

        // Insert a new object
        try database!.writeSynchronously {
            _ = TestManagedObject(context: $0 as! NSManagedObjectContext)
        }

        // Assert object is saved
        var testObject = try database!.viewContext.fetch(NSFetchRequest<TestManagedObject>(entityName: "TestManagedObject")).first
        XCTAssertNotNil(testObject)

        // Create a new database with the same underlying SQLite store and shouldFlushOnStart config
        database = DatabaseContainer_Spy(
            kind: .onDisk(databaseFileURL: dbURL),
            shouldFlushOnStart: true,
            modelName: "TestDataModel",
            bundle: .testTools
        )

        testObject = try database!.viewContext.fetch(NSFetchRequest<TestManagedObject>(entityName: "TestManagedObject")).first
        XCTAssertNil(testObject)
    }

    func test_databaseContainer_createsNewDatabase_whenPersistentStoreFailsToLoad() throws {
        // Create a new on-disc database with the test data model
        let dbURL = URL.newTemporaryFileURL()
        _ = DatabaseContainer_Spy(
            kind: .onDisk(databaseFileURL: dbURL),
            modelName: "TestDataModel",
            bundle: .testTools
        )

        // Create a new database with the same url but totally different models
        // Should re-create the database
        _ = DatabaseContainer_Spy(
            kind: .onDisk(databaseFileURL: dbURL),
            modelName: "TestDataModel2",
            bundle: .testTools
        )
    }

    func test_databaseContainer_hasDefinedBehaviorForInMemoryStore_whenShouldFlushOnStartIsTrue() throws {
        // Create a new in-memory database that should flush on start and assert no error is thrown
        _ = DatabaseContainer_Spy(
            kind: .inMemory,
            shouldFlushOnStart: true,
            modelName: "TestDataModel",
            bundle: .testTools
        )
    }

    func test_channelConfig_isStoredInAllContexts() {
        var cachingSettings = ChatClientConfig.LocalCaching()
        cachingSettings.chatChannel.lastActiveMembersLimit = .unique
        cachingSettings.chatChannel.lastActiveWatchersLimit = .unique

        let database = DatabaseContainer_Spy(localCachingSettings: cachingSettings)

        XCTAssertEqual(database.viewContext.localCachingSettings, cachingSettings)

        database.writableContext.performAndWait {
            XCTAssertEqual(database.writableContext.localCachingSettings, cachingSettings)
        }

        database.backgroundReadOnlyContext.performAndWait {
            XCTAssertEqual(database.backgroundReadOnlyContext.localCachingSettings, cachingSettings)
        }
    }

    func test_shouldShowShadowedMessages_isStoredInAllContexts() {
        let shouldShowShadowedMessages = Bool.random()

        let database = DatabaseContainer_Spy(kind: .inMemory, shouldShowShadowedMessages: shouldShowShadowedMessages)

        XCTAssertEqual(database.viewContext.shouldShowShadowedMessages, shouldShowShadowedMessages)

        database.writableContext.performAndWait {
            XCTAssertEqual(database.writableContext.shouldShowShadowedMessages, shouldShowShadowedMessages)
        }

        database.backgroundReadOnlyContext.performAndWait {
            XCTAssertEqual(database.backgroundReadOnlyContext.shouldShowShadowedMessages, shouldShowShadowedMessages)
        }
    }
    
    func test_storingMicrosecondsDate() throws {
        let expectedCreatedAt = Date(timeIntervalSinceReferenceDate: 0.000123123)
        let currentUserId = String.unique
        let container = DatabaseContainer_Spy(kind: .inMemory)
        try container.writeSynchronously { session in
            try session.saveCurrentUser(
                payload: .dummy(
                    userId: currentUserId,
                    createdAt: expectedCreatedAt,
                    role: .admin
                )
            )
        }
        let user = try container.readSynchronously { session in
            try XCTUnwrap(session.currentUser).asModel()
        }
        // Note! Date limits precision to 0.000_000_1
        XCTAssertEqual(978_307_200.000_123_1, user.userCreatedAt.timeIntervalSince1970, "Microseconds date is not stored correctly")
    }
    
    // MARK: - Reset Ephemeral Values
    
    func test_resetEphemeralValues_inDTOs() throws {
        let container = DatabaseContainer_Spy(kind: .inMemory)
        let cid = ChannelId.unique
        let messageId = MessageId.unique
        let userId = UserId.unique
        let watcherId = UserId.unique
        let attachmentId = AttachmentId(cid: cid, messageId: messageId, index: 0)
        try container.createCurrentUser()
        try container.writeSynchronously { session in
            let user = try session.saveUser(
                payload: UserPayload.dummy(
                    userId: userId,
                    isOnline: true
                )
            )
            let channelDTO = try session.saveChannel(
                payload: .dummy(
                    channel: .dummy(cid: cid),
                    watchers: [.dummy(userId: watcherId)],
                    messages: [.dummy(messageId: messageId)]
                )
            )
            channelDTO.currentlyTypingUsers = [user]
            let attachmentDTO = try session.saveAttachment(
                payload: .image(),
                id: attachmentId
            )
            attachmentDTO.localDownloadState = .downloadingFailed
            attachmentDTO.localURL = .localYodaImage
            attachmentDTO.localRelativePath = URL.localYodaImage.lastPathComponent
            attachmentDTO.localState = .uploaded
        }
        try container.readSynchronously { session in
            let userDTO = try XCTUnwrap(session.user(id: userId))
            XCTAssertEqual(true, userDTO.isOnline)
            let channelDTO = try XCTUnwrap(session.channel(cid: cid))
            XCTAssertEqual([userId], channelDTO.currentlyTypingUsers.map(\.id))
            XCTAssertEqual([watcherId], channelDTO.watchers.map(\.id))
            XCTAssertEqual(1, channelDTO.watcherCount)
            let attachmentDTO = try XCTUnwrap(session.attachment(id: attachmentId))
            XCTAssertEqual(LocalAttachmentDownloadState.downloadingFailed, attachmentDTO.localDownloadState)
            XCTAssertEqual(URL.localYodaImage, attachmentDTO.localURL)
            XCTAssertEqual(URL.localYodaImage.lastPathComponent, attachmentDTO.localRelativePath)
            XCTAssertEqual(LocalAttachmentState.uploaded, attachmentDTO.localState)
        }
        container.resetEphemeralValues()
        try container.readSynchronously { session in
            let userDTO = try XCTUnwrap(session.user(id: userId))
            XCTAssertEqual(false, userDTO.isOnline)
            let channelDTO = try XCTUnwrap(session.channel(cid: cid))
            XCTAssertEqual([], channelDTO.currentlyTypingUsers.map(\.id))
            XCTAssertEqual([], channelDTO.watchers.map(\.id))
            XCTAssertEqual(0, channelDTO.watcherCount)
            let attachmentDTO = try XCTUnwrap(session.attachment(id: attachmentId))
            XCTAssertEqual(nil, attachmentDTO.localDownloadState)
            XCTAssertEqual(nil, attachmentDTO.localURL)
            XCTAssertEqual(nil, attachmentDTO.localRelativePath)
            XCTAssertEqual(nil, attachmentDTO.localState)
        }
    }

    func test_resetEphemeralValues_keepsDownloadedAttachments_whenDownloadsFolderExists() throws {
        let container = DatabaseContainer_Spy(kind: .inMemory)
        let cid = ChannelId.unique
        let messageId = MessageId.unique
        let existingFileAttachmentId = AttachmentId(cid: cid, messageId: messageId, index: 0)
        let existingFilePath = "\(String.unique)-file.txt"
        let existingFileURL = URL.streamAttachmentLocalStorageURL(forRelativePath: existingFilePath)
        try FileManager.default.createDirectory(at: existingFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try UUID().uuidString.write(to: existingFileURL, atomically: false, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: existingFileURL) }
        try container.createCurrentUser()
        try container.writeSynchronously { session in
            try session.saveChannel(
                payload: .dummy(
                    channel: .dummy(cid: cid),
                    messages: [.dummy(messageId: messageId)]
                )
            )
            let existingFileDTO = try session.saveAttachment(payload: .image(), id: existingFileAttachmentId)
            existingFileDTO.localDownloadState = .downloaded
            existingFileDTO.localRelativePath = existingFilePath
        }

        container.resetEphemeralValues()

        try container.readSynchronously { session in
            let existingFileDTO = try XCTUnwrap(session.attachment(id: existingFileAttachmentId))
            XCTAssertEqual(LocalAttachmentDownloadState.downloaded, existingFileDTO.localDownloadState)
            XCTAssertEqual(existingFilePath, existingFileDTO.localRelativePath)
        }
    }

    func test_resetEphemeralValues_clearsAllDownloadedAttachments_whenDownloadsFolderIsMissing() throws {
        var config = ChatClientConfig(apiKeyString: .unique)
        config.localAttachmentDownloadsFolderURL = URL.newTemporaryDirectoryURL()
        let container = DatabaseContainer_Spy(kind: .inMemory, chatClientConfig: config)
        let cid = ChannelId.unique
        let messageId = MessageId.unique
        let firstAttachmentId = AttachmentId(cid: cid, messageId: messageId, index: 0)
        let secondAttachmentId = AttachmentId(cid: cid, messageId: messageId, index: 1)
        try container.createCurrentUser()
        try container.writeSynchronously { session in
            try session.saveChannel(
                payload: .dummy(
                    channel: .dummy(cid: cid),
                    messages: [.dummy(messageId: messageId)]
                )
            )
            let firstDTO = try session.saveAttachment(payload: .image(), id: firstAttachmentId)
            firstDTO.localDownloadState = .downloaded
            firstDTO.localRelativePath = "\(String.unique)-file.txt"
            let secondDTO = try session.saveAttachment(payload: .image(), id: secondAttachmentId)
            secondDTO.localDownloadState = .downloaded
            secondDTO.localRelativePath = "\(String.unique)-file.txt"
        }

        container.resetEphemeralValues()

        try container.readSynchronously { session in
            let firstDTO = try XCTUnwrap(session.attachment(id: firstAttachmentId))
            XCTAssertEqual(nil, firstDTO.localDownloadState)
            XCTAssertEqual(nil, firstDTO.localRelativePath)
            let secondDTO = try XCTUnwrap(session.attachment(id: secondAttachmentId))
            XCTAssertEqual(nil, secondDTO.localDownloadState)
            XCTAssertEqual(nil, secondDTO.localRelativePath)
        }
    }

    func test_databaseContainer_doesntCallsResetEphemeralValues_whenFlagIsSetToFalse() {
        // Create a new on-disk database with the test data model
        let dbURL = URL.newTemporaryFileURL()
        let database = DatabaseContainer_Spy(
            kind: .onDisk(databaseFileURL: dbURL),
            shouldResetEphemeralValuesOnStart: false,
            modelName: "TestDataModel",
            bundle: .testTools
        )

        // Assert `resetEphemeralValues` is not called on DatabaseContainer
        XCTAssertFalse(database.resetEphemeralValues_called)
    }

    func test_messageEntity_hasFetchIndexesForLocalStates() throws {
        let container = DatabaseContainer(kind: .inMemory)
        let entity = try XCTUnwrap(container.managedObjectModel.entitiesByName[MessageDTO.entityName])
        let indexes = entity.indexes

        XCTAssertTrue(
            indexes.contains {
                $0.name == "localMessageStateRaw"
                    && $0.elements.map(\.propertyName) == ["localMessageStateRaw"]
                    && $0.partialIndexPredicate == NSPredicate(format: "localMessageStateRaw != nil")
            },
            "\(indexes)"
        )
        XCTAssertTrue(
            indexes.contains {
                $0.name == "isActiveLiveLocation"
                    && $0.elements.map(\.propertyName) == ["isActiveLiveLocation"]
                    && $0.partialIndexPredicate == nil
            },
            "\(indexes)"
        )
    }

    func test_attachmentEntity_hasFetchIndexForLocalState() throws {
        let container = DatabaseContainer(kind: .inMemory)
        let entity = try XCTUnwrap(container.managedObjectModel.entitiesByName[AttachmentDTO.entityName])
        let indexes = entity.indexes

        XCTAssertTrue(
            indexes.contains {
                $0.name == "localStateRaw"
                    && $0.elements.map(\.propertyName) == ["localStateRaw"]
                    && $0.partialIndexPredicate == NSPredicate(format: "localStateRaw != nil")
            },
            "\(indexes)"
        )
    }
    
    // MARK: -
    
    private func writeDataForAllEntities(to container: DatabaseContainer) throws {
        try container.writeSynchronously { session in
            let cid = ChannelId.unique
            let currentUserId = UserId.unique
            try session.saveChannel(
                payload: self.dummyPayload(with: cid, filterTags: ["premium"]),
                query: .init(filter: .nonEmpty),
                cache: nil
            )
            try session.saveChannel(payload: self.dummyPayload(with: .unique), query: nil, cache: nil)
            try session.saveChannel(payload: self.dummyPayload(with: .unique), query: nil, cache: nil)
            try session.saveMember(payload: .dummy(), channelId: cid, query: .init(cid: cid), cache: nil)
            try session.saveCurrentUser(payload: .dummy(userId: currentUserId, role: .admin))
            session.saveMemberInfo(
                payload: MemberInfoPayload(extraData: ["is_premium": .bool(true)]),
                userId: currentUserId,
                cid: cid,
                cache: nil
            )
            try session.saveLocation(payload: SharedLocation.dummy(latitude: 10, longitude: 10), cache: nil)
            try session.saveCurrentDevice("123")
            try session.saveChannelMute(payload: .init(
                mutedChannel: .dummy(cid: cid),
                user: .dummy(userId: currentUserId),
                createdAt: .unique,
                updatedAt: .unique
            ))
            let mutedUserId = UserId.unique
            let mutedUserDTO = try session.saveUser(payload: UserPayload.dummy(userId: mutedUserId))
            session.currentUser?.mutedUsers = Set([mutedUserDTO])
            try session.savePushPreference(id: "currentUserId", payload: .init(level: "mentions", disabledUntil: nil))
            try session.saveUserGroup(payload: .dummy(members: [.dummy()]))
            session.saveThreadList(
                payload: ThreadListPayload(
                    threads: [
                        self.dummyThreadPayload(
                            threadParticipants: [self.dummyThreadParticipantPayload(), self.dummyThreadParticipantPayload()],
                            read: [self.dummyThreadReadPayload(), self.dummyThreadReadPayload()]
                        ),
                        self.dummyThreadPayload()
                    ],
                    next: nil
                )
            )
            try session.saveUser(payload: UserPayload.dummy(userId: .unique), query: .user(withID: currentUserId), cache: nil)
            try session.saveUser(payload: UserPayload.dummy(userId: .unique))
            let messages: [MessagePayload] = [
                .dummy(
                    cid: cid,
                    reactionGroups: [
                        "like": MessageReactionGroupPayload(
                            count: 1,
                            firstReactionAt: .unique,
                            lastReactionAt: .unique,
                            sumScores: 1
                        )
                    ],
                    moderation: .dummy(originalText: "yo", action: "spam")
                ),
                .dummy(
                    cid: cid,
                    poll: self.dummyPollPayload(
                        createdById: currentUserId,
                        id: "pollId",
                        options: [self.dummyPollOptionPayload(id: "test")],
                        latestVotesByOption: ["test": [self.dummyPollVotePayload(pollId: "pollId")]],
                        user: .dummy(userId: currentUserId)
                    )
                ),
                .dummy(cid: cid, mentionedGroups: [.dummy()]),
                .dummy(cid: cid),
                .dummy(cid: cid)
            ]
            try messages.forEach {
                let message = try session.saveMessage(payload: $0, syncOwnReactions: true, cache: nil)
                try session.saveReaction(
                    payload: .dummy(messageId: message.id, user: .dummy(userId: currentUserId)),
                    query: .init(messageId: message.id, filter: .equal(.authorId, to: currentUserId)),
                    cache: nil
                )
                try session.saveReminder(
                    payload: .init(
                        channelCid: cid,
                        messageId: message.id,
                        remindAt: .unique,
                        createdAt: .unique,
                        updatedAt: .unique
                    ),
                    cache: nil
                )
            }
            try session.saveMessage(
                payload: .dummy(cid: cid, channel: .dummy(cid: cid)),
                for: MessageSearchQuery(channelFilter: .noTeam, messageFilter: .withoutAttachments),
                cache: nil
            )
            try session.savePollVote(
                payload: self.dummyPollVotePayload(pollId: "pollId"),
                query: .init(pollId: "pollId", filter: .contains(.pollId, value: "pollId")),
                cache: nil
            )
            session.savePolls(payload: QueryPollsResponse(polls: [self.dummyPollPayload()]), query: .init())
            
            try session.saveScheduledMessage(payload: .dummy(cid: cid))

            QueuedRequestDTO.createRequest(date: .unique, endpoint: Data(), context: container.writableContext)
        }
    }
}

private extension DatabaseContainer {
    convenience init(kind: DatabaseContainer.Kind = .inMemory) {
        self.init(kind: kind, chatClientConfig: .init(apiKeyString: .unique))
    }
}

private extension NSManagedObjectContext {
    var shouldShowShadowedMessages: Bool {
        chatClientConfig?.shouldShowShadowedMessages ?? false
    }

    var localCachingSettings: ChatClientConfig.LocalCaching {
        chatClientConfig?.localCaching ?? .init()
    }
}
