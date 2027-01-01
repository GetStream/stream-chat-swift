//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

import CoreData
@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class ChannelReadDTO_Tests: XCTestCase {
    var database: DatabaseContainer_Spy!

    override func setUp() {
        super.setUp()

        database = DatabaseContainer_Spy()
    }

    override func tearDown() {
        database = nil

        super.tearDown()
    }

    // MARK: - saveChannelRead

    func test_saveChannelReadPayload() throws {
        // GIVEN
        let userId = UserId.unique
        let lastReadAt = Date.unique
        let lastReadMessageId = MessageId.unique
        let unreadMessagesCount = 8
        let channelId = ChannelId.unique
        let payload = ChannelReadPayload(
            user: dummyUser(id: userId),
            lastReadAt: lastReadAt,
            lastReadMessageId: lastReadMessageId,
            unreadMessagesCount: unreadMessagesCount,
            lastDeliveredAt: .unique,
            lastDeliveredMessageId: .unique
        )

        // WHEN
        _ = try database.viewContext.saveChannelRead(payload: payload, for: channelId, cache: nil)

        // THEN
        let readDTO = try XCTUnwrap(ChannelReadDTO.load(cid: channelId, userId: payload.user.id, context: database.viewContext))
        XCTAssertEqual(readDTO.unreadMessageCount, Int32(unreadMessagesCount))
        XCTAssertEqual(readDTO.user.id, userId)
        XCTAssertEqual(readDTO.lastReadMessageId, lastReadMessageId)
        XCTAssertEqual(readDTO.lastReadAt.description, lastReadAt.description)
        XCTAssertEqual(readDTO.lastDeliveredAt, payload.lastDeliveredAt?.bridgeDate)
        XCTAssertEqual(readDTO.lastDeliveredMessageId, payload.lastDeliveredMessageId)
    }

    // MARK: - saveChannelRead local tracking

    func test_saveChannelRead_whenLocalTrackingEnabled_readEventsDisabled_existingDTO_preservesLocalCount() throws {
        // Local tracking is on and the server has read events disabled. An existing ChannelReadDTO
        // with a locally-incremented count must not be overwritten by the server payload.
        let userId = UserId.unique
        let cid = ChannelId.unique

        var config = ChatClientConfig(apiKeyString: .unique)
        config.isLocalUnreadCountEnabled = true
        let database = DatabaseContainer_Spy(kind: .inMemory, chatClientConfig: config)

        // Seed the channel with a properly-populated read so the user DTO exists in the store.
        let initialRead = ChannelReadPayload(
            user: dummyUser(id: userId),
            lastReadAt: Date.distantPast,
            lastReadMessageId: nil,
            unreadMessagesCount: 0
        )
        let channelPayload = ChannelPayload.dummy(
            channel: .dummy(cid: cid, config: .mock(readEventsEnabled: false)),
            channelReads: [initialRead]
        )
        try database.writeSynchronously { session in
            try session.saveChannel(payload: channelPayload)
        }

        // Simulate a locally-incremented count (e.g. via ChannelReadUpdaterMiddleware).
        try database.writeSynchronously { session in
            let read = session.loadChannelRead(cid: cid, userId: userId)
            read?.unreadMessageCount = 3
        }

        // Server sends a sync payload with unreadMessagesCount = 0.
        let serverPayload = ChannelReadPayload(
            user: dummyUser(id: userId),
            lastReadAt: Date(),
            lastReadMessageId: MessageId.unique,
            unreadMessagesCount: 0,
            lastDeliveredAt: nil,
            lastDeliveredMessageId: nil
        )
        try database.writeSynchronously { session in
            _ = try session.saveChannelRead(payload: serverPayload, for: cid, cache: nil)
        }

        // The locally-incremented count must be preserved.
        let readDTO = try XCTUnwrap(database.viewContext.loadChannelRead(cid: cid, userId: userId))
        XCTAssertEqual(readDTO.unreadMessageCount, 3)
    }

    func test_saveChannelRead_whenLocalTrackingEnabled_readEventsDisabled_newDTO_usesServerCount() throws {
        // When there is no existing DTO (first channel load), the server value is authoritative.
        let userId = UserId.unique
        let cid = ChannelId.unique

        var config = ChatClientConfig(apiKeyString: .unique)
        config.isLocalUnreadCountEnabled = true
        let database = DatabaseContainer_Spy(kind: .inMemory, chatClientConfig: config)

        let channelPayload = ChannelPayload.dummy(
            channel: .dummy(cid: cid, config: .mock(readEventsEnabled: false)),
            channelReads: []
        )
        try database.writeSynchronously { session in
            try session.saveChannel(payload: channelPayload)
        }

        let serverPayload = ChannelReadPayload(
            user: dummyUser(id: userId),
            lastReadAt: Date(),
            lastReadMessageId: MessageId.unique,
            unreadMessagesCount: 5,
            lastDeliveredAt: nil,
            lastDeliveredMessageId: nil
        )
        try database.writeSynchronously { session in
            _ = try session.saveChannelRead(payload: serverPayload, for: cid, cache: nil)
        }

        let readDTO = try XCTUnwrap(database.viewContext.loadChannelRead(cid: cid, userId: userId))
        XCTAssertEqual(readDTO.unreadMessageCount, 5)
    }

    func test_saveChannelRead_whenLocalTrackingDisabled_existingDTO_serverCountOverwrites() throws {
        // When the flag is off, the server payload always overwrites the local count.
        let userId = UserId.unique
        let cid = ChannelId.unique

        var config = ChatClientConfig(apiKeyString: .unique)
        config.isLocalUnreadCountEnabled = false
        let database = DatabaseContainer_Spy(kind: .inMemory, chatClientConfig: config)

        let initialRead = ChannelReadPayload(
            user: dummyUser(id: userId),
            lastReadAt: Date.distantPast,
            lastReadMessageId: nil,
            unreadMessagesCount: 0
        )
        let channelPayload = ChannelPayload.dummy(
            channel: .dummy(cid: cid, config: .mock(readEventsEnabled: false)),
            channelReads: [initialRead]
        )
        try database.writeSynchronously { session in
            try session.saveChannel(payload: channelPayload)
        }

        try database.writeSynchronously { session in
            let read = session.loadChannelRead(cid: cid, userId: userId)
            read?.unreadMessageCount = 7
        }

        let serverPayload = ChannelReadPayload(
            user: dummyUser(id: userId),
            lastReadAt: Date(),
            lastReadMessageId: MessageId.unique,
            unreadMessagesCount: 0,
            lastDeliveredAt: nil,
            lastDeliveredMessageId: nil
        )
        try database.writeSynchronously { session in
            _ = try session.saveChannelRead(payload: serverPayload, for: cid, cache: nil)
        }

        let readDTO = try XCTUnwrap(database.viewContext.loadChannelRead(cid: cid, userId: userId))
        XCTAssertEqual(readDTO.unreadMessageCount, 0)
    }

    func test_saveChannelRead_whenLocalTrackingEnabled_readEventsEnabled_existingDTO_serverCountOverwrites() throws {
        // Even with the flag on, if the channel has readEventsEnabled the server count is authoritative.
        let userId = UserId.unique
        let cid = ChannelId.unique

        var config = ChatClientConfig(apiKeyString: .unique)
        config.isLocalUnreadCountEnabled = true
        let database = DatabaseContainer_Spy(kind: .inMemory, chatClientConfig: config)

        let initialRead = ChannelReadPayload(
            user: dummyUser(id: userId),
            lastReadAt: Date.distantPast,
            lastReadMessageId: nil,
            unreadMessagesCount: 0
        )
        let channelPayload = ChannelPayload.dummy(
            channel: .dummy(cid: cid, config: .mock(readEventsEnabled: true)),
            channelReads: [initialRead]
        )
        try database.writeSynchronously { session in
            try session.saveChannel(payload: channelPayload)
        }

        try database.writeSynchronously { session in
            let read = session.loadChannelRead(cid: cid, userId: userId)
            read?.unreadMessageCount = 9
        }

        let serverPayload = ChannelReadPayload(
            user: dummyUser(id: userId),
            lastReadAt: Date(),
            lastReadMessageId: MessageId.unique,
            unreadMessagesCount: 1,
            lastDeliveredAt: nil,
            lastDeliveredMessageId: nil
        )
        try database.writeSynchronously { session in
            _ = try session.saveChannelRead(payload: serverPayload, for: cid, cache: nil)
        }

        let readDTO = try XCTUnwrap(database.viewContext.loadChannelRead(cid: cid, userId: userId))
        XCTAssertEqual(readDTO.unreadMessageCount, 1)
    }

    // MARK: - markChannelAsRead

    func test_markChannelAsRead_whenReadExists_isIsUpdated() throws {
        // GIVEN
        let read = ChannelReadPayload(
            user: .dummy(userId: .unique),
            lastReadAt: .init(),
            lastReadMessageId: .unique,
            unreadMessagesCount: 10,
            lastDeliveredAt: nil,
            lastDeliveredMessageId: nil
        )

        let channel: ChannelPayload = .dummy(
            members: [.dummy(user: read.user)],
            channelReads: [read]
        )

        try database.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }

        // WHEN
        let newLastReadAt = read.lastRead.addingTimeInterval(10)
        database.viewContext.markChannelAsRead(
            cid: channel.channel.cid,
            userId: read.user.id,
            at: newLastReadAt
        )

        // THEN
        let readDTO = try XCTUnwrap(
            ChannelReadDTO.load(cid: channel.channel.cid, userId: read.user.id, context: database.viewContext)
        )
        XCTAssertNearlySameDate(readDTO.lastReadAt.bridgeDate, newLastReadAt)
        XCTAssertEqual(readDTO.unreadMessageCount, 0)
    }

    func test_markChannelAsRead_whenReadDoesNotExistButCanBeCreated_isIsCreated() throws {
        // GIVEN
        let memberId: UserId = .unique
        let member: MemberPayload = .dummy(user: .dummy(userId: memberId))
        let channel: ChannelPayload = .dummy(
            members: [member],
            channelReads: []
        )

        try database.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }

        // WHEN
        let readAt = Date()
        database.viewContext.markChannelAsRead(
            cid: channel.channel.cid,
            userId: memberId,
            at: readAt
        )

        // THEN
        let createdReadDTO = try XCTUnwrap(
            ChannelReadDTO.load(cid: channel.channel.cid, userId: memberId, context: database.viewContext)
        )
        XCTAssertNearlySameDate(createdReadDTO.lastReadAt.bridgeDate, readAt)
        XCTAssertEqual(createdReadDTO.unreadMessageCount, 0)
    }

    func test_markChannelAsRead_whenReadDoesNotExistAndCanNotBeCreated_doesNothing() throws {
        // GIVEN
        let memberId: UserId = .unique
        let member: MemberPayload = .dummy(user: .dummy(userId: memberId))
        let channel: ChannelPayload = .dummy(
            members: [member],
            channelReads: []
        )

        try database.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }

        // WHEN
        let unknownMemberId: UserId = .unique
        database.viewContext.markChannelAsRead(
            cid: channel.channel.cid,
            userId: unknownMemberId,
            at: .init()
        )

        // THEN
        let readDTO = ChannelReadDTO.load(cid: channel.channel.cid, userId: memberId, context: database.viewContext)
        XCTAssertNil(readDTO)
    }

    func test_markChannelAsRead_whenMemberReadExists_ownMessagesFromPreviousReadAreUpdated() throws {
        // GIVEN
        let anotherUser: UserPayload = .dummy(userId: .unique)
        let anotherUserMember: MemberPayload = .dummy(user: anotherUser)
        let anotherUserMessage: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: anotherUser.id,
            createdAt: .init()
        )
        let anotherUserRead = ChannelReadPayload(
            user: anotherUser,
            lastReadAt: anotherUserMessage.createdAt.addingTimeInterval(-1),
            lastReadMessageId: .unique,
            unreadMessagesCount: 0,
            lastDeliveredAt: nil,
            lastDeliveredMessageId: nil
        )

        let currentUser: CurrentUserPayload = .dummy(userId: .unique, role: .user)
        let currentUserMember: MemberPayload = .dummy(user: .dummy(userId: currentUser.id))
        let ownMessageReadByAnotherUser: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: currentUser.id,
            createdAt: anotherUserRead.lastRead.addingTimeInterval(-5)
        )
        let ownMessageUnreadByAnotherUser: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: currentUser.id,
            createdAt: anotherUserRead.lastRead.addingTimeInterval(5)
        )

        let channel: ChannelPayload = .dummy(
            members: [anotherUserMember, currentUserMember],
            membership: currentUserMember,
            messages: [
                ownMessageReadByAnotherUser,
                ownMessageUnreadByAnotherUser
            ],
            channelReads: [
                anotherUserRead
            ]
        )

        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)
            try session.saveChannel(payload: channel)
        }

        let observer = MessageListObserver(cid: channel.channel.cid, context: database.viewContext)

        // WHEN
        try database.writeSynchronously { session in
            session.markChannelAsRead(
                cid: channel.channel.cid,
                userId: anotherUser.id,
                at: ownMessageUnreadByAnotherUser.createdAt
            )
        }

        // THEN
        XCTAssertEqual(observer.updatedMessageDTOs.map(\.id), [ownMessageUnreadByAnotherUser.id])
    }

    func test_markChannelAsRead_whenMemberReadDoesNotExist_allOwnMessagesAreUpdated() throws {
        // GIVEN
        let anotherUser: UserPayload = .dummy(userId: .unique)
        let anotherUserMember: MemberPayload = .dummy(user: anotherUser)

        let currentUser: CurrentUserPayload = .dummy(userId: .unique, role: .user)
        let currentUserMember: MemberPayload = .dummy(user: .dummy(userId: currentUser.id))

        let messageFromAnotherUser: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: anotherUser.id,
            createdAt: Date().addingTimeInterval(-3)
        )
        let ownMessage1: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: currentUser.id,
            createdAt: Date().addingTimeInterval(-2)
        )
        let ownMessage2: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: currentUser.id,
            createdAt: Date().addingTimeInterval(-1)
        )

        let channel: ChannelPayload = .dummy(
            members: [anotherUserMember, currentUserMember],
            membership: currentUserMember,
            messages: [messageFromAnotherUser, ownMessage1, ownMessage2]
        )

        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)
            try session.saveChannel(payload: channel)
        }

        let observer = MessageListObserver(cid: channel.channel.cid, context: database.viewContext)

        // WHEN
        let anotherUserReadDate = Date()
        try database.writeSynchronously { session in
            session.markChannelAsRead(
                cid: channel.channel.cid,
                userId: anotherUser.id,
                at: anotherUserReadDate
            )
        }

        // THEN
        let messageDTOsThatContainReads = observer.updatedMessageDTOs.filter { !$0.reads.isEmpty }.map(\.id)
        XCTAssertEqual(Set(messageDTOsThatContainReads), Set([ownMessage1.id, ownMessage2.id]))
    }

    func test_markChannelAsRead_ownRead_doesNotTriggerOwnMessagesUpdate() throws {
        // GIVEN
        let anotherUser: UserPayload = .dummy(userId: .unique)
        let anotherUserMember: MemberPayload = .dummy(user: anotherUser)

        let currentUser: CurrentUserPayload = .dummy(userId: .unique, role: .user)
        let currentUserMember: MemberPayload = .dummy(user: .dummy(userId: currentUser.id))

        let messageFromAnotherUser: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: anotherUser.id,
            createdAt: Date().addingTimeInterval(-3)
        )
        let ownMessage1: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: currentUser.id,
            createdAt: Date().addingTimeInterval(-2)
        )
        let ownMessage2: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: currentUser.id,
            createdAt: Date().addingTimeInterval(-1)
        )

        let channel: ChannelPayload = .dummy(
            members: [anotherUserMember, currentUserMember],
            membership: currentUserMember,
            messages: [messageFromAnotherUser, ownMessage1, ownMessage2]
        )

        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)
            try session.saveChannel(payload: channel)
        }

        let observer = MessageListObserver(cid: channel.channel.cid, context: database.viewContext)

        // WHEN
        let currentUserReadDate = Date()
        try database.writeSynchronously { session in
            session.markChannelAsRead(
                cid: channel.channel.cid,
                userId: currentUser.id,
                at: currentUserReadDate
            )
        }

        // THEN
        let messageDTOsThatContainReads = observer.updatedMessageDTOs.filter { !$0.reads.isEmpty }.map(\.id)
        XCTAssertTrue(messageDTOsThatContainReads.isEmpty)
    }

    // MARK: - markChannelAsUnread - partial

    func test_markChannelAsUnreadPartial_whenReadDoesNotExist() throws {
        // GIVEN
        let cid = ChannelId.unique
        let userId = UserId.unique
        let messageId = MessageId.unique

        // WHEN
        try database.writeSynchronously { session in
            session.markChannelAsUnread(for: cid, userId: userId, from: .init(messageId: messageId), lastReadMessageId: .unique, lastReadAt: nil, unreadMessagesCount: nil)
        }

        // THEN
        XCTAssertEqual(database.writeSessionCounter, 1)
        XCTAssertNil(readDTO(cid: cid, userId: userId))
    }
    
    func test_markChannelAsUnreadPartial_whenReadDoesNotExist_messageTimestamp() throws {
        // GIVEN
        let cid = ChannelId.unique
        let userId = UserId.unique
        let messageDate = Date()

        // WHEN
        try database.writeSynchronously { session in
            session.markChannelAsUnread(for: cid, userId: userId, from: .init(messageTimestamp: messageDate), lastReadMessageId: .unique, lastReadAt: nil, unreadMessagesCount: nil)
        }

        // THEN
        XCTAssertEqual(database.writeSessionCounter, 1)
        XCTAssertNil(readDTO(cid: cid, userId: userId))
    }

    func test_markChannelAsUnreadPartial_whenMessageDoesNotExist() throws {
        // GIVEN
        let cid = ChannelId.unique
        let userId = UserId.unique
        let messageId = MessageId.unique

        let member: MemberPayload = .dummy(user: .dummy(userId: userId))
        let read = ChannelReadPayload(
            user: member.user!,
            lastReadAt: .init(),
            lastReadMessageId: .unique,
            unreadMessagesCount: 10,
            lastDeliveredAt: nil,
            lastDeliveredMessageId: nil
        )

        let channel: ChannelPayload = .dummy(
            channel: .dummy(cid: cid),
            members: [member],
            channelReads: [read]
        )

        try database.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }

        database.writeSessionCounter = 0

        // WHEN
        try database.writeSynchronously { session in
            session.markChannelAsUnread(for: cid, userId: userId, from: .init(messageId: messageId), lastReadMessageId: .unique, lastReadAt: nil, unreadMessagesCount: nil)
        }

        // THEN
        XCTAssertEqual(database.writeSessionCounter, 1)
        XCTAssertNotNil(readDTO(cid: cid, userId: userId))
        XCTAssertNil(database.viewContext.message(id: messageId))
    }
    
    func test_markChannelAsUnreadPartial_whenMessageDoesNotExist_messageTimestamp() throws {
        // GIVEN
        let cid = ChannelId.unique
        let userId = UserId.unique
        let messageDate = Date()

        let member: MemberPayload = .dummy(user: .dummy(userId: userId))
        let read = ChannelReadPayload(
            user: member.user!,
            lastReadAt: .init(),
            lastReadMessageId: .unique,
            unreadMessagesCount: 10,
            lastDeliveredAt: nil,
            lastDeliveredMessageId: nil
        )

        let channel: ChannelPayload = .dummy(
            channel: .dummy(cid: cid),
            members: [member],
            channelReads: [read]
        )

        try database.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }

        database.writeSessionCounter = 0

        // WHEN
        try database.writeSynchronously { session in
            session.markChannelAsUnread(for: cid, userId: userId, from: .init(messageTimestamp: messageDate), lastReadMessageId: .unique, lastReadAt: nil, unreadMessagesCount: nil)
        }

        // THEN
        XCTAssertEqual(database.writeSessionCounter, 1)
        XCTAssertNotNil(readDTO(cid: cid, userId: userId))
    }

    func test_markChannelAsUnreadPartial_whenMessagesExist_shouldUpdateReads() throws {
        // GIVEN
        let cid = ChannelId.unique
        let userId = UserId.unique
        let messageId = MessageId.unique
        let lastReadMessageId = MessageId.unique

        let member: MemberPayload = .dummy(user: .dummy(userId: userId))
        let read = ChannelReadPayload(
            user: member.user!,
            lastReadAt: .init(),
            lastReadMessageId: .unique,
            unreadMessagesCount: 10,
            lastDeliveredAt: nil,
            lastDeliveredMessageId: nil
        )
        let firstMessageDate = Date()
        let messages: [MessagePayload] = [messageId, .unique, .unique].enumerated().map { index, id in
            MessagePayload.dummy(messageId: id, authorUserId: .unique, createdAt: firstMessageDate.addingTimeInterval(TimeInterval(index)))
        }

        let channel: ChannelPayload = .dummy(
            channel: .dummy(cid: cid),
            members: [member],
            messages: messages,
            channelReads: [read]
        )

        try database.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }

        database.writeSessionCounter = 0

        // WHEN
        try database.writeSynchronously { session in
            session.markChannelAsUnread(for: cid, userId: userId, from: .init(messageId: messageId), lastReadMessageId: lastReadMessageId, lastReadAt: nil, unreadMessagesCount: nil)
        }

        // THEN
        XCTAssertEqual(database.writeSessionCounter, 1)
        let readDTO = try XCTUnwrap(readDTO(cid: cid, userId: userId))
        XCTAssertNearlySameDate(readDTO.lastReadAt.bridgeDate, firstMessageDate)
        XCTAssertEqual(readDTO.unreadMessageCount, 3)
        XCTAssertEqual(readDTO.lastReadMessageId, lastReadMessageId)
        XCTAssertNotNil(database.viewContext.message(id: messageId))
    }
    
    func test_markChannelAsUnreadPartial_whenMessagesExist_shouldUpdateReads_messageTimestamp() throws {
        // GIVEN
        let cid = ChannelId.unique
        let userId = UserId.unique
        let lastReadMessageId = MessageId.unique

        let member: MemberPayload = .dummy(user: .dummy(userId: userId))
        let read = ChannelReadPayload(
            user: member.user!,
            lastReadAt: .init(),
            lastReadMessageId: .unique,
            unreadMessagesCount: 10,
            lastDeliveredAt: nil,
            lastDeliveredMessageId: nil
        )
        let firstMessageDate = Date()
        let messages: [MessagePayload] = [.unique, .unique, .unique].enumerated().map { index, id in
            MessagePayload.dummy(messageId: id, authorUserId: .unique, createdAt: firstMessageDate.addingTimeInterval(TimeInterval(index)))
        }

        let channel: ChannelPayload = .dummy(
            channel: .dummy(cid: cid),
            members: [member],
            messages: messages,
            channelReads: [read]
        )

        try database.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }

        database.writeSessionCounter = 0

        // WHEN - Use the first message's timestamp
        try database.writeSynchronously { session in
            session.markChannelAsUnread(for: cid, userId: userId, from: .init(messageTimestamp: firstMessageDate), lastReadMessageId: lastReadMessageId, lastReadAt: nil, unreadMessagesCount: nil)
        }

        // THEN
        XCTAssertEqual(database.writeSessionCounter, 1)
        let readDTO = try XCTUnwrap(readDTO(cid: cid, userId: userId))
        XCTAssertNearlySameDate(readDTO.lastReadAt.bridgeDate, firstMessageDate)
        XCTAssertEqual(readDTO.unreadMessageCount, 2)
        XCTAssertEqual(readDTO.lastReadMessageId, lastReadMessageId)
    }

    func test_markChannelAsUnreadPartial_whenMessagesExist_lastReadAndUnreadMessagesAreSent_shouldUpdateWithArgumentValue() throws {
        // GIVEN
        let cid = ChannelId.unique
        let userId = UserId.unique
        let messageId = MessageId.unique
        let lastReadMessageId = MessageId.unique

        let member: MemberPayload = .dummy(user: .dummy(userId: userId))
        let read = ChannelReadPayload(
            user: member.user!,
            lastReadAt: .init(),
            lastReadMessageId: .unique,
            unreadMessagesCount: 10,
            lastDeliveredAt: nil,
            lastDeliveredMessageId: nil
        )
        let firstMessageDate = Date()
        let messages: [MessagePayload] = [messageId, .unique, .unique].enumerated().map { index, id in
            MessagePayload.dummy(messageId: id, authorUserId: .unique, createdAt: firstMessageDate.addingTimeInterval(TimeInterval(index)))
        }

        let channel: ChannelPayload = .dummy(
            channel: .dummy(cid: cid),
            members: [member],
            messages: messages,
            channelReads: [read]
        )

        try database.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }

        database.writeSessionCounter = 0

        let passedLastReadAt = Date().addingTimeInterval(-1000)
        let passedUnreadMessagesCount = 100

        // WHEN
        try database.writeSynchronously { session in
            session.markChannelAsUnread(
                for: cid,
                userId: userId,
                from: .init(messageId: messageId),
                lastReadMessageId: lastReadMessageId,
                lastReadAt: passedLastReadAt,
                unreadMessagesCount: passedUnreadMessagesCount
            )
        }

        // THEN
        XCTAssertEqual(database.writeSessionCounter, 1)
        let readDTO = try XCTUnwrap(readDTO(cid: cid, userId: userId))

        // Assert pre-calculated values are overridden by argument values
        XCTAssertNotEqual(readDTO.lastReadAt.bridgeDate, firstMessageDate)
        XCTAssertNotEqual(readDTO.unreadMessageCount, 3)

        // Assert passed values take precedence
        XCTAssertNearlySameDate(readDTO.lastReadAt.bridgeDate, passedLastReadAt)
        XCTAssertEqual(readDTO.unreadMessageCount, Int32(passedUnreadMessagesCount))
        XCTAssertEqual(readDTO.lastReadMessageId, lastReadMessageId)

        XCTAssertNotNil(database.viewContext.message(id: messageId))
    }
    
    func test_markChannelAsUnreadPartial_whenMessagesExist_lastReadAndUnreadMessagesAreSent_shouldUpdateWithArgumentValue_messageTimestamp() throws {
        // GIVEN
        let cid = ChannelId.unique
        let userId = UserId.unique
        let lastReadMessageId = MessageId.unique

        let member: MemberPayload = .dummy(user: .dummy(userId: userId))
        let read = ChannelReadPayload(
            user: member.user!,
            lastReadAt: .init(),
            lastReadMessageId: .unique,
            unreadMessagesCount: 10,
            lastDeliveredAt: nil,
            lastDeliveredMessageId: nil
        )
        let firstMessageDate = Date()
        let messages: [MessagePayload] = [.unique, .unique, .unique].enumerated().map { index, id in
            MessagePayload.dummy(messageId: id, authorUserId: .unique, createdAt: firstMessageDate.addingTimeInterval(TimeInterval(index)))
        }

        let channel: ChannelPayload = .dummy(
            channel: .dummy(cid: cid),
            members: [member],
            messages: messages,
            channelReads: [read]
        )

        try database.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }

        database.writeSessionCounter = 0
        
        let passedLastReadAt = Date().addingTimeInterval(-1000)
        let passedUnreadMessagesCount = 100

        // WHEN - Use the first message's timestamp
        try database.writeSynchronously { session in
            session.markChannelAsUnread(
                for: cid,
                userId: userId,
                from: .init(messageTimestamp: firstMessageDate),
                lastReadMessageId: lastReadMessageId,
                lastReadAt: passedLastReadAt,
                unreadMessagesCount: passedUnreadMessagesCount
            )
        }

        // THEN
        XCTAssertEqual(database.writeSessionCounter, 1)
        let readDTO = try XCTUnwrap(readDTO(cid: cid, userId: userId))

        // Assert pre-calculated values are overridden by argument values
        XCTAssertNotEqual(readDTO.lastReadAt.bridgeDate, firstMessageDate)
        XCTAssertNotEqual(readDTO.unreadMessageCount, 3)

        // Assert passed values take precedence
        XCTAssertNearlySameDate(readDTO.lastReadAt.bridgeDate, passedLastReadAt)
        XCTAssertEqual(readDTO.unreadMessageCount, Int32(passedUnreadMessagesCount))
        XCTAssertEqual(readDTO.lastReadMessageId, lastReadMessageId)
    }

    // MARK: - markChannelAsUnread - whole channel

    func test_markChannelAsUnread_whenReadExists_removesIt() throws {
        // GIVEN
        let memberId: UserId = .unique
        let member: MemberPayload = .dummy(user: .dummy(userId: memberId))
        let read = ChannelReadPayload(
            user: member.user!,
            lastReadAt: .init(),
            lastReadMessageId: .unique,
            unreadMessagesCount: 10,
            lastDeliveredAt: nil,
            lastDeliveredMessageId: nil
        )

        let channel: ChannelPayload = .dummy(
            members: [member],
            channelReads: [read]
        )

        try database.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }

        var readDTO: ChannelReadDTO? {
            self.readDTO(cid: channel.channel.cid, userId: read.user.id)
        }
        XCTAssertNotNil(readDTO)

        // WHEN
        try database.writeSynchronously { session in
            session.markChannelAsUnread(cid: channel.channel.cid, by: memberId)
        }

        // THEN
        XCTAssertNil(readDTO)
    }

    private func readDTO(cid: ChannelId, userId: UserId) -> ChannelReadDTO? {
        ChannelReadDTO.load(cid: cid, userId: userId, context: database.viewContext)
    }

    // MARK: - Composed identifier & pre-warming

    func test_createId_composesCidAndUserId() {
        let cid = ChannelId(type: .messaging, id: "the-channel")
        let userId = "the-user"

        let id = ChannelReadDTO.createId(cid: cid, userId: userId)

        XCTAssertEqual(id, "messaging:the-channel/the-user")
    }

    func test_recursivelyGetAllIds_includesComposedChannelReadId() {
        // GIVEN
        let cid = ChannelId.unique
        let read = ChannelReadPayload(
            user: .dummy(userId: .unique),
            lastReadAt: .unique,
            lastReadMessageId: .unique,
            unreadMessagesCount: 3
        )
        let channel: ChannelPayload = .dummy(channel: .dummy(cid: cid), channelReads: [read])

        // WHEN
        let ids = channel.recursivelyGetAllIds()

        // THEN
        let expectedReadId = ChannelReadDTO.createId(cid: cid, userId: read.user.id)
        XCTAssertEqual(ids[ChannelReadDTO.className]?.contains(expectedReadId), true)
    }

    func test_loadOrCreate_assignsComposedId() throws {
        // GIVEN a persisted channel with a member but no read yet.
        let cid = ChannelId.unique
        let memberId: UserId = .unique
        let member: MemberPayload = .dummy(user: .dummy(userId: memberId))
        let channel: ChannelPayload = .dummy(channel: .dummy(cid: cid), members: [member], channelReads: [])
        try database.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }

        // WHEN
        try database.writeSynchronously { session in
            let context = session as! NSManagedObjectContext
            _ = ChannelReadDTO.loadOrCreate(cid: cid, userId: memberId, context: context, cache: nil)
        }

        // THEN
        let readDTO = try XCTUnwrap(readDTO(cid: cid, userId: memberId))
        XCTAssertEqual(readDTO.id, ChannelReadDTO.createId(cid: cid, userId: memberId))
    }

    func test_loadOrCreate_usesPrewarmedCache() throws {
        // GIVEN
        let cid = ChannelId.unique
        let read = ChannelReadPayload(
            user: .dummy(userId: .unique),
            lastReadAt: .unique,
            lastReadMessageId: .unique,
            unreadMessagesCount: 4
        )
        let channel: ChannelPayload = .dummy(
            channel: .dummy(cid: cid),
            members: [.dummy(user: read.user)],
            channelReads: [read]
        )
        try database.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }

        // WHEN
        let readId = ChannelReadDTO.createId(cid: cid, userId: read.user.id)
        let cache = channel.getPayloadToModelIdMappings(context: database.viewContext)
        let cachedRead = cache.model(for: readId, context: database.viewContext, type: ChannelReadDTO.self)

        // THEN
        XCTAssertEqual(cachedRead?.id, readId)
        XCTAssertEqual(cachedRead?.user.id, read.user.id)
    }

    func test_saveChannel_savedTwice_doesNotDuplicateReads() throws {
        // GIVEN
        let cid = ChannelId.unique
        let read = ChannelReadPayload(
            user: .dummy(userId: .unique),
            lastReadAt: .unique,
            lastReadMessageId: .unique,
            unreadMessagesCount: 2
        )
        let channel: ChannelPayload = .dummy(
            channel: .dummy(cid: cid),
            members: [.dummy(user: read.user)],
            channelReads: [read]
        )

        // WHEN saving the same channel payload twice.
        try database.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }
        try database.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }

        // THEN only a single read exists for the channel.
        XCTAssertEqual(reads(cid: cid).count, 1)
    }

    func test_removeChannels_cascadesDeletionToChannelReads() throws {
        let cid = ChannelId.unique
        let memberId = UserId.unique
        let read = ChannelReadPayload(
            user: .dummy(userId: memberId),
            lastReadAt: .init(),
            lastReadMessageId: .unique,
            unreadMessagesCount: 2,
            lastDeliveredAt: nil,
            lastDeliveredMessageId: nil
        )
        try database.writeSynchronously { session in
            try session.saveChannel(
                payload: .dummy(channel: .dummy(cid: cid), channelReads: [read])
            )
        }

        try database.writeSynchronously { session in
            session.removeChannels(cids: [cid])
        }

        let remainingReadCount = try database.readSynchronously { session in
            let context = try XCTUnwrap(session as? NSManagedObjectContext)
            let request = NSFetchRequest<ChannelReadDTO>(entityName: ChannelReadDTO.entityName)
            return try context.count(for: request)
        }
        XCTAssertEqual(remainingReadCount, 0)
    }

    func test_deletingChannelConfig_doesNotCascadeDeleteChannel() throws {
        let cid = ChannelId.unique
        try database.createChannel(cid: cid, withMessages: false)

        try database.writeSynchronously { session in
            let context = try XCTUnwrap(session as? NSManagedObjectContext)
            let channel = try XCTUnwrap(session.channel(cid: cid))
            let oldConfig = channel.config
            let replacementConfig = ChannelConfigDTO(context: context)
            replacementConfig.createdAt = .init()
            replacementConfig.updatedAt = .init()
            channel.config = replacementConfig
            context.delete(oldConfig)
        }

        let channelExists = try database.readSynchronously { $0.channel(cid: cid) != nil }
        XCTAssertTrue(channelExists)
    }

    private func reads(cid: ChannelId) -> [ChannelReadDTO] {
        let request = NSFetchRequest<ChannelReadDTO>(entityName: ChannelReadDTO.entityName)
        request.predicate = NSPredicate(format: "channel.cid == %@", cid.rawValue)
        return (try? database.viewContext.fetch(request)) ?? []
    }

    // MARK: - loadOrCreateChannelRead

    func test_loadOrCreateChannelRead_channelReadExists_returnsExpectedResult() throws {
        // GIVEN
        let lastReadAt = Date.unique
        let read = ChannelReadPayload(
            user: .dummy(userId: .unique),
            lastReadAt: lastReadAt,
            lastReadMessageId: .unique,
            unreadMessagesCount: 10,
            lastDeliveredAt: nil,
            lastDeliveredMessageId: nil
        )

        let channel: ChannelPayload = .dummy(
            members: [.dummy(user: read.user)],
            channelReads: [read]
        )

        try database.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }

        // WHEN
        let loadedRead = try XCTUnwrap(
            database.viewContext.loadOrCreateChannelRead(
                cid: channel.channel.cid,
                userId: read.user.id
            )
        )

        // THEN
        XCTAssertEqual(loadedRead.user.id, read.user.id)
        XCTAssertEqual(loadedRead.lastReadAt.bridgeDate, read.lastRead)
        XCTAssertTrue(loadedRead.unreadMessageCount == read.unreadMessages)
    }

    func test_loadOrCreateChannelRead_channelReadNotExist_returnsExpectedResult() throws {
        // GIVEN
        let user = UserPayload.dummy(userId: .unique)

        let channel: ChannelPayload = .dummy(
            members: [.dummy(user: user)],
            channelReads: []
        )

        try database.writeSynchronously { session in
            try session.saveChannel(payload: channel)
        }

        // WHEN
        let loadedRead = try XCTUnwrap(
            database.viewContext.loadOrCreateChannelRead(
                cid: channel.channel.cid,
                userId: user.id
            )
        )

        // THEN
        XCTAssertEqual(loadedRead.user.id, user.id)
        XCTAssertTrue(loadedRead.unreadMessageCount == 0)
    }

    func test_softUnread_updatesHasUnreadSortingAndMatchesHasUnreadFilter() throws {
        let currentUser = UserPayload.dummy(userId: .unique)
        let cid = ChannelId.unique
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: .dummy(userPayload: currentUser))
            let read = ChannelReadPayload(
                user: currentUser,
                lastReadAt: Date(timeIntervalSince1970: 100),
                unreadMessagesCount: 0,
                softUnread: true
            )
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: cid), channelReads: [read]))
        }

        let (hasUnreadSorting, currentUserUnreadMessagesCount, matchesFilter, model) = try database.readSynchronously { session -> (Int16, Int32, Bool, ChatChannel) in
            let dto = try XCTUnwrap(session.channel(cid: cid))
            let filter: Filter<ChannelListFilterScope> = .hasUnread
            let matches = filter.predicate?.evaluate(with: dto) ?? false
            return (dto.hasUnreadSorting, dto.currentUserUnreadMessagesCount, matches, try dto.asModel())
        }

        XCTAssertEqual(hasUnreadSorting, 1)
        XCTAssertEqual(currentUserUnreadMessagesCount, 0)
        XCTAssertTrue(matchesFilter)
        XCTAssertTrue(model.isSoftUnread)
        XCTAssertTrue(model.isUnread)
        XCTAssertEqual(model.unreadCount, .noUnread)
    }

    func test_softUnread_doesNotSetSoftUnreadWhenUnreadMessagesPositive() throws {
        let currentUser = UserPayload.dummy(userId: .unique)
        let cid = ChannelId.unique
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: .dummy(userPayload: currentUser))
            let read = ChannelReadPayload(
                user: currentUser,
                lastReadAt: Date(timeIntervalSince1970: 100),
                unreadMessagesCount: 3,
                softUnread: false
            )
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: cid), channelReads: [read]))
            session.markChannelAsUnread(for: cid, userId: currentUser.id, from: .init(), lastReadMessageId: nil, lastReadAt: nil, unreadMessagesCount: nil)
        }

        let (softUnread, unreadCount) = try database.readSynchronously { session -> (Bool, Int32) in
            let read = try XCTUnwrap(session.loadChannelRead(cid: cid, userId: currentUser.id))
            return (read.softUnread, read.unreadMessageCount)
        }
        XCTAssertFalse(softUnread)
        XCTAssertEqual(unreadCount, 3)
    }

    func test_optimisticCreateNewMessageAndAddReaction_preserveSoftUnread() throws {
        let currentUser = UserPayload.dummy(userId: .unique)
        let cid = ChannelId.unique
        let existingMessage = MessagePayload.dummy(messageId: .unique, authorUserId: .unique)
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: .dummy(userPayload: currentUser))
            let read = ChannelReadPayload(
                user: currentUser,
                lastReadAt: Date(timeIntervalSince1970: 100),
                unreadMessagesCount: 0,
                softUnread: true
            )
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: cid), messages: [existingMessage], channelReads: [read]))
        }

        try database.writeSynchronously { session in
            _ = try session.createNewMessage(
                in: cid,
                messageId: nil,
                text: "Hello",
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
                createdAt: nil,
                skipPush: false,
                skipEnrichUrl: false,
                poll: nil,
                location: nil,
                restrictedVisibility: [],
                extraData: [:]
            )
        }
        XCTAssertTrue(try XCTUnwrap(database.readSynchronously { $0.loadChannelRead(cid: cid, userId: currentUser.id)?.softUnread }))

        try database.writeSynchronously { session in
            _ = try session.addReaction(
                to: existingMessage.id,
                type: "like",
                score: 1,
                enforceUnique: false,
                extraData: [:],
                localState: .sending
            )
        }
        XCTAssertTrue(try XCTUnwrap(database.readSynchronously { $0.loadChannelRead(cid: cid, userId: currentUser.id)?.softUnread }))

        try database.writeSynchronously { session in
            _ = try session.addReaction(
                to: existingMessage.id,
                type: "love",
                score: 1,
                enforceUnique: false,
                extraData: [:],
                localState: .deletingFailed
            )
        }
        XCTAssertTrue(try XCTUnwrap(database.readSynchronously { $0.loadChannelRead(cid: cid, userId: currentUser.id)?.softUnread }))
    }
}

// MARK: - Helpers

private class MessageListObserver {
    let databaseObserver: StateLayerDatabaseObserver<ListResult, MessageDTO, MessageDTO>

    var observedChanges: [ListChange<MessageDTO>] = []

    var updatedMessageDTOs: Set<MessageDTO> {
        Set(
            observedChanges.compactMap {
                guard case let .update(messageDTO, _) = $0 else { return nil }
                return messageDTO
            }
        )
    }

    init(cid: ChannelId, context: NSManagedObjectContext, pageSize: Int = .messagesPageSize) {
        databaseObserver = .init(
            context: context,
            fetchRequest: MessageDTO.messagesFetchRequest(
                for: cid,
                pageSize: pageSize,
                shouldShowShadowedMessages: false
            )
        )

        try! databaseObserver.startObserving(onContextDidChange: { [weak self] _, changes in
            self?.observedChanges.append(contentsOf: changes)
        })
    }
}
