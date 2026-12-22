//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class ChannelTruncatedEventMiddleware_Tests: XCTestCase {
    var database: DatabaseContainer_Spy!
    var middleware: ChannelTruncatedEventMiddleware!

    // MARK: - Set up

    override func setUp() {
        super.setUp()

        database = DatabaseContainer_Spy()
        middleware = .init()
    }

    override func tearDown() {
        database = nil
        AssertAsync.canBeReleased(&database)
        super.tearDown()
    }

    // MARK: - Tests

    func test_middleware_forwardsOtherEvents() throws {
        let event = TestEvent()

        // Handle non-reaction event
        let forwardedEvent = middleware.handle(event: event, session: database.viewContext)

        // Assert event is forwarded as it is
        XCTAssertEqual(forwardedEvent as! TestEvent, event)
    }

    func test_middleware_forwardsTheEvent_ifDatabaseWriteGeneratesError() throws {
        let event = ChannelTruncatedEventDTO(
            channel: .dummy(cid: .unique),
            createdAt: .unique,
            user: .dummy(userId: .unique)
        )

        // Set error to be thrown on write.
        let error = TestError()
        database.write_errorResponse = error

        // Simulate and handle channel truncated event.
        let forwardedEvent = middleware.handle(event: event, session: database.viewContext)

        // Assert `ChannelTruncatedEvent` is forwarded even though database error happened.
        XCTAssertTrue(forwardedEvent is ChannelTruncatedEventDTO)
    }

    func test_middleware_handlesChannelTruncatedEventCorrectly() throws {
        let cid: ChannelId = .unique
        let date = Date()
        // Create channel truncate event
        let event = ChannelTruncatedEventDTO(
            channel: .dummy(cid: cid, truncatedAt: date),
            createdAt: .unique,
            user: .dummy(userId: .unique)
        )

        try database.createChannel(cid: cid, withMessages: true, truncatedAt: nil)

        // Assert `truncatedAt` is `nil` by default
        assert(database.viewContext.channel(cid: cid)?.truncatedAt == nil)

        // Simulate incoming event
        let forwardedEvent = middleware.handle(event: event, session: database.viewContext)

        // Assert the `truncatedAt` value is updated
        let truncatedAt = database.viewContext.channel(cid: cid)?.truncatedAt as? Date
        XCTAssertNearlySameDate(truncatedAt, event.channel.truncatedAt)
        XCTAssertNearlySameDate(truncatedAt, date)
        XCTAssert(forwardedEvent is ChannelTruncatedEventDTO)
    }

    func test_middleware_clearsCurrentUserSoftUnread_evenWhenTruncatedByAnotherUser() throws {
        let cid: ChannelId = .unique
        let currentUser = UserPayload.dummy(userId: .unique)
        let adminUser = UserPayload.dummy(userId: .unique)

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

        let event = ChannelTruncatedEventDTO(
            channel: .dummy(cid: cid, truncatedAt: Date()),
            createdAt: .unique,
            user: adminUser
        )

        try database.writeSynchronously { session in
            _ = self.middleware.handle(event: event, session: session)
        }

        let softUnread = try database.readSynchronously { session -> Bool in
            try XCTUnwrap(session.loadChannelRead(cid: cid, userId: currentUser.id)).softUnread
        }
        XCTAssertFalse(softUnread)
    }

    func test_middleware_whenUnlinkedSoftUnreadChannelTruncated_updatesFilteredGroupUnreadCount() throws {
        let cid: ChannelId = .unique
        let currentUser = UserPayload.dummy(userId: .unique)
        let adminUser = UserPayload.dummy(userId: .unique)

        let filterJSONData = try JSONEncoder.stream.encode(
            Filter<GroupedChannelsFilterScope>.greaterOrEqual(.queryTimestamp, than: .daysAgo(14))
        )

        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: .dummy(userPayload: currentUser))
            let queryDTO = session.saveQuery(query: ChannelListQuery(groupKey: "current"))
            queryDTO.groupFilterJSONData = filterJSONData
            queryDTO.groupNotLoadedUnreadCount = 1

            let read = ChannelReadPayload(
                user: currentUser,
                lastReadAt: Date(),
                unreadMessagesCount: 0,
                softUnread: true
            )
            let channelPayload = ChannelPayload.dummy(
                channel: .dummy(
                    cid: cid,
                    extraData: [GroupedChannelKey.group: .string("current")],
                    lastMessageAt: Date(),
                    createdAt: Date()
                ),
                membership: .dummy(user: currentUser),
                channelReads: [read]
            )
            try session.saveChannel(payload: channelPayload)
            session.updateFilteredGroupUnreadChannelCounts(for: [queryDTO])
        }

        let initialCounts = try database.readSynchronously { $0.currentUser?.unreadChannelCountsByGroup }
        XCTAssertEqual(["current": 1], initialCounts)

        let event = ChannelTruncatedEventDTO(
            channel: .dummy(cid: cid, truncatedAt: Date()),
            createdAt: .unique,
            user: adminUser
        )

        try database.writeSynchronously { session in
            _ = self.middleware.handle(event: event, session: session)
        }

        let updatedCounts = try database.readSynchronously { $0.currentUser?.unreadChannelCountsByGroup }
        XCTAssertEqual(["current": 0], updatedCounts)
    }
}
