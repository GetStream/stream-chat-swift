//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class GroupedUnreadChannelsMiddleware_Tests: XCTestCase {
    private var database: DatabaseContainer_Spy!
    private var middleware: GroupedUnreadChannelsMiddleware!
    private let currentUserId = UserId.unique

    override func setUp() {
        super.setUp()
        database = DatabaseContainer_Spy()
        middleware = .init()
    }

    override func tearDown() {
        database = nil
        super.tearDown()
    }

    // MARK: - Tests

    func test_handle_whenLinkedChannelIsRead_updatesFilteredGroupCount() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup(linking: cid, unreadMessages: 2, groupNotLoadedUnreadCount: 1)
        let event = NotificationMarkReadEventDTO(channel: .dummy(cid: cid), cid: cid, createdAt: .unique, totalUnreadCount: 0, unreadChannels: 0)

        try database.writeSynchronously { session in
            session.loadChannelRead(cid: cid, userId: self.currentUserId)?.unreadMessageCount = 0
            _ = self.middleware.handle(event: event, wsEvent: .typeNotificationMarkReadEvent(event), session: session)
        }

        XCTAssertEqual(["expired": 1], try unreadChannelCountsByGroup())
    }

    func test_handle_whenMarkAllRead_clearsNotLoadedCount() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup(linking: cid, unreadMessages: 2, groupNotLoadedUnreadCount: 3)
        let event = NotificationMarkReadEventDTO(createdAt: .unique, totalUnreadCount: 0, unreadChannels: 0)

        try database.writeSynchronously { session in
            session.loadChannelRead(cid: cid, userId: self.currentUserId)?.unreadMessageCount = 0
            _ = self.middleware.handle(event: event, wsEvent: .typeNotificationMarkReadEvent(event), session: session)
        }

        XCTAssertEqual(["expired": 0], try unreadChannelCountsByGroup())
    }

    func test_handle_whenSoftUnreadCleared_updatesFilteredGroupCount() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup(linking: cid, unreadMessages: 0, softUnread: true, groupNotLoadedUnreadCount: 1)
        let event = NotificationSoftUnreadClearedEventDTO(cid: cid, createdAt: .unique, totalUnreadCount: 0, unreadChannels: 0)

        try database.writeSynchronously { session in
            session.loadChannelRead(cid: cid, userId: self.currentUserId)?.softUnread = false
            _ = self.middleware.handle(event: event, wsEvent: .typeNotificationSoftUnreadClearedEvent(event), session: session)
        }

        XCTAssertEqual(["expired": 1], try unreadChannelCountsByGroup())
    }

    func test_handle_whenReactionNewClearsSoftUnread_updatesFilteredGroupCount() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup(linking: cid, unreadMessages: 0, softUnread: true, groupNotLoadedUnreadCount: 1)
        let event = ReactionNewEventDTO(channel: .dummy(cid: cid), cid: cid, createdAt: .unique)

        try database.writeSynchronously { session in
            session.loadChannelRead(cid: cid, userId: self.currentUserId)?.softUnread = false
            _ = self.middleware.handle(event: event, wsEvent: .typeReactionNewEvent(event), session: session)
        }

        XCTAssertEqual(["expired": 1], try unreadChannelCountsByGroup())
    }

    func test_handle_whenReactionUpdatedClearsSoftUnread_updatesFilteredGroupCount() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup(linking: cid, unreadMessages: 0, softUnread: true, groupNotLoadedUnreadCount: 1)
        let event = ReactionUpdatedEventDTO(channel: .dummy(cid: cid), cid: cid, createdAt: .unique, message: MessagePayload.dummy())

        try database.writeSynchronously { session in
            session.loadChannelRead(cid: cid, userId: self.currentUserId)?.softUnread = false
            _ = self.middleware.handle(event: event, wsEvent: .typeReactionUpdatedEvent(event), session: session)
        }

        XCTAssertEqual(["expired": 1], try unreadChannelCountsByGroup())
    }

    // MARK: - Helpers

    private func saveFilteredGroup(
        linking cid: ChannelId,
        unreadMessages: Int,
        softUnread: Bool = false,
        groupNotLoadedUnreadCount: Int64
    ) throws {
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: .dummy(userId: self.currentUserId, role: .user))
            let queryDTO = session.saveQuery(query: ChannelListQuery(groupKey: "expired"))
            queryDTO.groupFilterJSONData = Data(#"{"query_timestamp":{"$gte":"now-14d"}}"#.utf8)
            queryDTO.groupNotLoadedUnreadCount = groupNotLoadedUnreadCount
            let read = ChannelReadPayload(
                user: .dummy(userId: self.currentUserId),
                lastReadAt: .unique,
                lastReadMessageId: nil,
                unreadMessagesCount: unreadMessages,
                softUnread: softUnread
            )
            queryDTO.channels.insert(try session.saveChannel(payload: .dummy(channel: .dummy(cid: cid), channelReads: [read])))
        }
    }

    private func unreadChannelCountsByGroup() throws -> [String: Int]? {
        try database.readSynchronously { $0.currentUser?.unreadChannelCountsByGroup }
    }
}
