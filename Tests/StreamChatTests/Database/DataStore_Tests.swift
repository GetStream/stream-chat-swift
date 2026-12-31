//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class DataStore_Tests: XCTestCase {
    var _client: ChatClient!

    override func setUp() {
        super.setUp()
        _client = ChatClient.mock
    }

    override func tearDown() {
        AssertAsync.canBeReleased(&_client)
        (_client as? ChatClient_Mock)?.cleanUp()
        _client = nil
        super.tearDown()
    }

    func test_userIsLoaded() throws {
        let userId: UserId = .unique
        XCTAssertNil(dataStore.user(id: userId))
        try _client.databaseContainer.createUser(id: userId)
        XCTAssertNotNil(dataStore.user(id: userId))
        
        DispatchQueue.global().sync {
            XCTAssertNotNil(dataStore.user(id: userId))
        }
    }

    func test_currentUserIsLoaded() throws {
        XCTAssertNil(dataStore.currentUser())
        try _client.databaseContainer.createCurrentUser()
        XCTAssertNotNil(dataStore.currentUser)
        
        DispatchQueue.global().sync {
            XCTAssertNotNil(dataStore.currentUser)
        }
    }

    func test_directMessageChannelIsLoaded() throws {
        let userId: UserId = .unique
        let cid = ChannelId(type: .messaging, id: "!members-\(String.unique)")

        XCTAssertNil(dataStore.directMessageChannel(with: userId))

        try _client.databaseContainer.writeSynchronously { session in
            try session.saveChannel(
                payload: .dummy(
                    channel: .dummy(cid: cid),
                    members: [.dummy(user: .dummy(userId: userId)), .dummy(user: .dummy(userId: .unique))]
                )
            )
        }

        XCTAssertEqual(dataStore.directMessageChannel(with: userId)?.cid, cid)
    }

    func test_directMessageChannel_matchesExactTypeAndTeamWhenCurrentUserIsSaved() throws {
        let currentUserId: UserId = .unique
        let otherUserId: UserId = .unique
        let messagingCid = ChannelId(type: .messaging, id: "!members-\(String.unique)")
        let teamCid = ChannelId(type: .team, id: "!members-\(String.unique)")
        let blueTeamCid = ChannelId(type: .messaging, id: "!members-\(String.unique)")

        try _client.databaseContainer.writeSynchronously { session in
            try session.saveCurrentUser(payload: .dummy(userPayload: .dummy(userId: currentUserId)))
            let members: [MemberPayload] = [
                .dummy(user: .dummy(userId: currentUserId)),
                .dummy(user: .dummy(userId: otherUserId))
            ]
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: messagingCid), members: members))
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: teamCid), members: members))
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: blueTeamCid, team: "blue"), members: members))
        }

        XCTAssertEqual(dataStore.directMessageChannel(with: otherUserId, type: .team)?.cid, teamCid)
        XCTAssertEqual(dataStore.directMessageChannel(with: otherUserId, type: .messaging, team: "blue")?.cid, blueTeamCid)
        XCTAssertNil(dataStore.directMessageChannel(with: otherUserId, type: .messaging, team: "red"))
        XCTAssertNil(dataStore.directMessageChannel(with: otherUserId, type: .livestream))
    }

    func test_channelIsLoaded() throws {
        let cid: ChannelId = .unique
        XCTAssertNil(dataStore.channel(cid: cid))
        try _client.databaseContainer.createChannel(cid: cid)
        XCTAssertNotNil(dataStore.channel(cid: cid))
        
        DispatchQueue.global().sync {
            XCTAssertNotNil(dataStore.channel(cid: cid))
        }
    }

    func test_messageIsLoaded() throws {
        let id: MessageId = .unique
        XCTAssertNil(dataStore.message(id: id))
        try _client.databaseContainer.createMessage(id: id)
        XCTAssertNotNil(dataStore.message(id: id))
        
        DispatchQueue.global().sync {
            XCTAssertNotNil(dataStore.message(id: id))
        }
    }
    
    func test_threadIsLoaded() throws {
        let parentMessageId: MessageId = .unique
        XCTAssertNil(dataStore.message(id: parentMessageId))
        try _client.databaseContainer.writeSynchronously { session in
            let payload = ThreadPayload.dummy(parentMessageId: parentMessageId)
            try session.saveThread(payload: payload, cache: nil)
        }
        XCTAssertNotNil(dataStore.thread(parentMessageId: parentMessageId))
        
        DispatchQueue.global().sync {
            XCTAssertNotNil(dataStore.thread(parentMessageId: parentMessageId))
        }
    }
}

// Make `DataStore_Tests` to test is the same way we will use it.
extension DataStore_Tests: DataStoreProvider {
    var client: ChatClient { _client }
}
