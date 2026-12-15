//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class MessageMarkUpdaterMiddleware_Tests: XCTestCase {
    var database: DatabaseContainer_Spy!
    var middleware: MessageMarkUpdaterMiddleware!

    let currentUserId: UserId = "current-user"
    let otherUserId: UserId = "other-user"
    let cid = ChannelId(type: .messaging, id: "channel")
    let messageId: MessageId = "message"

    override func setUp() {
        super.setUp()
        database = DatabaseContainer_Spy(kind: .inMemory)
        middleware = MessageMarkUpdaterMiddleware()
    }

    override func tearDown() {
        middleware = nil
        database = nil
        super.tearDown()
    }

    func test_markByOtherUser_onOwnMessage_addsMarker() throws {
        try saveMessage(authorId: currentUserId)
        let playedAt = Date(timeIntervalSince1970: 10)

        try handle(markBy: otherUserId, at: playedAt)

        let message = try XCTUnwrap(database.viewContext.message(id: messageId)?.asModel())
        XCTAssertEqual(
            message.markGroups,
            [
                .played: MessageMarkGroup(
                    count: 1,
                    latestMarks: [MessageMark(type: .played, messageId: messageId, userId: otherUserId, createdAt: playedAt)]
                )
            ]
        )
        XCTAssertEqual(message.currentUserMarks, [])
    }

    func test_markByOtherUser_twice_addsMarkerOnce() throws {
        try saveMessage(authorId: currentUserId)

        try handle(markBy: otherUserId, at: Date(timeIntervalSince1970: 10))
        try handle(markBy: otherUserId, at: Date(timeIntervalSince1970: 20))

        let message = try XCTUnwrap(database.viewContext.message(id: messageId)?.asModel())
        XCTAssertEqual(message.markGroups[.played]?.count, 1)
    }

    func test_markByCurrentUser_addsOwnMark() throws {
        try saveMessage(authorId: otherUserId)

        let playedAt = Date(timeIntervalSince1970: 10)

        try handle(markBy: currentUserId, at: playedAt)

        let message = try XCTUnwrap(database.viewContext.message(id: messageId)?.asModel())
        XCTAssertEqual(
            message.currentUserMarks,
            [MessageMark(type: .played, messageId: messageId, userId: currentUserId, createdAt: playedAt)]
        )
        XCTAssertEqual(message.markGroups, [:])
    }

    func test_markByCurrentUser_onOwnMessage_isIgnored() throws {
        try saveMessage(authorId: currentUserId)

        try handle(markBy: currentUserId, at: Date(timeIntervalSince1970: 10))

        let message = try XCTUnwrap(database.viewContext.message(id: messageId)?.asModel())
        XCTAssertEqual(message.currentUserMarks, [])
    }

    func test_markByOtherUser_onMessageOfAnotherAuthor_isIgnored() throws {
        try saveMessage(authorId: "third-user")

        try handle(markBy: otherUserId, at: Date(timeIntervalSince1970: 10))

        let message = try XCTUnwrap(database.viewContext.message(id: messageId)?.asModel())
        XCTAssertEqual(message.markGroups, [:])
        XCTAssertEqual(message.currentUserMarks, [])
    }

    func test_mark_onUnknownMessage_forwardsEvent() throws {
        let event = makeEvent(markBy: otherUserId, at: Date())

        let forwarded = middleware.handle(event: event, session: database.viewContext)

        XCTAssertTrue(forwarded is MessageMarkAddedEventDTO)
    }
}

private extension MessageMarkUpdaterMiddleware_Tests {
    func saveMessage(authorId: UserId) throws {
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: .dummy(userId: self.currentUserId, role: .user))
            let channel = try session.saveChannel(payload: .dummy(channel: .dummy(cid: self.cid)))
            try session.saveMessage(
                payload: .dummy(messageId: self.messageId, authorUserId: authorId, cid: self.cid),
                channelDTO: channel,
                syncOwnReactions: true,
                cache: nil
            )
        }
    }

    func handle(markBy userId: UserId, at date: Date) throws {
        let event = makeEvent(markBy: userId, at: date)
        try database.writeSynchronously { session in
            _ = self.middleware.handle(event: event, session: session)
        }
    }

    func makeEvent(markBy userId: UserId, at date: Date) -> MessageMarkAddedEventDTO {
        MessageMarkAddedEventDTO(
            cid: cid,
            createdAt: date,
            mark: MessageMarkResponse(createdAt: date, messageId: messageId, type: "played", userId: userId),
            messageId: messageId,
            user: .dummy(userId: userId)
        )
    }
}
