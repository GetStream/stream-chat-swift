//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class UnifiedSearchEndpoints_Tests: XCTestCase {
    func test_unifiedSearch_buildsCorrectly() throws {
        let query = UnifiedSearchQuery(text: "han")

        let endpoint: Endpoint<SearchAllResponse> = .unifiedSearch(query: query)

        let expectedEndpoint = Endpoint<SearchAllResponse>(
            path: .searchAll,
            method: .post,
            queryItems: nil,
            requiresConnectionId: false,
            requiresToken: true,
            body: SearchAllRequest(entities: ["messages", "users", "channels"], query: "han")
        )
        XCTAssertEqual(AnyEndpoint(expectedEndpoint), AnyEndpoint(endpoint))
        XCTAssertEqual("/api/v2/chat/search/all", endpoint.path.value)
        XCTAssertEqual(.post, endpoint.method)
        XCTAssertFalse(endpoint.path.shouldBeQueuedOffline)
    }

    func test_unifiedSearch_whenDefaultQuery_thenBodyHasOnlyTextAndEntities() throws {
        let body = try AnyEndpoint(.unifiedSearch(query: UnifiedSearchQuery(text: "han"))).bodyAsDictionary()

        XCTAssertEqual(["entities", "query"], body.keys.sorted())
        XCTAssertEqual("han", body["query"] as? String)
        XCTAssertEqual(["messages", "users", "channels"], body["entities"] as? [String])
    }

    func test_unifiedSearch_whenAllOptionsSet_thenBodyHasThem() throws {
        let query = UnifiedSearchQuery(
            text: "han",
            entities: [.channels, .messages],
            limit: 5,
            matchesChannelMemberNames: true,
            includesMessageChannelMembers: true
        )

        let body = try AnyEndpoint(.unifiedSearch(query: query, cursors: [.channels: "cursor"])).bodyAsDictionary()

        XCTAssertEqual(
            ["channels_match_member_names", "entities", "limit", "messages_include_members", "next", "query"],
            body.keys.sorted()
        )
        XCTAssertEqual(["messages", "channels"], body["entities"] as? [String])
        XCTAssertEqual(5, body["limit"] as? Int)
        XCTAssertEqual(true, body["channels_match_member_names"] as? Bool)
        XCTAssertEqual(true, body["messages_include_members"] as? Bool)
        XCTAssertEqual(["channels": "cursor"], body["next"] as? [String: String])
    }

    func test_unifiedSearch_whenTextHasSurroundingWhitespace_thenItIsTrimmed() throws {
        let body = try AnyEndpoint(.unifiedSearch(query: UnifiedSearchQuery(text: "  han solo \n"))).bodyAsDictionary()

        XCTAssertEqual("han solo", body["query"] as? String)
    }

    func test_unifiedSearch_whenLimitIsOutOfRange_thenItIsClamped() throws {
        let tooLarge = try AnyEndpoint(.unifiedSearch(query: UnifiedSearchQuery(text: "han", limit: 100))).bodyAsDictionary()
        let tooSmall = try AnyEndpoint(.unifiedSearch(query: UnifiedSearchQuery(text: "han", limit: 0))).bodyAsDictionary()
        let maximum = try AnyEndpoint(.unifiedSearch(query: UnifiedSearchQuery(text: "han", limit: 30))).bodyAsDictionary()

        XCTAssertEqual(30, tooLarge["limit"] as? Int)
        XCTAssertEqual(1, tooSmall["limit"] as? Int)
        XCTAssertEqual(30, maximum["limit"] as? Int)
    }

    func test_unifiedSearch_whenEntitiesAreCustom_thenTheyFollowTheKnownOnes() throws {
        let query = UnifiedSearchQuery(text: "han", entities: ["threads", .users, .messages])

        let body = try AnyEndpoint(.unifiedSearch(query: query)).bodyAsDictionary()

        XCTAssertEqual(["messages", "users", "threads"], body["entities"] as? [String])
    }

    func test_query_defaults() {
        let query = UnifiedSearchQuery(text: "han")

        XCTAssertEqual([.messages, .users, .channels], query.entities)
        XCTAssertNil(query.limit)
        XCTAssertFalse(query.matchesChannelMemberNames)
        XCTAssertFalse(query.includesMessageChannelMembers)
        XCTAssertEqual(80, UnifiedSearchQuery.maximumTextLength)
        XCTAssertEqual(30, UnifiedSearchQuery.maximumLimit)
    }
}
