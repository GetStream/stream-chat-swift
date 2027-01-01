//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class UnifiedSearchPayloads_Tests: XCTestCase {
    private let currentUserId: UserId = "luke_skywalker"

    // MARK: - Decoding

    func test_decode_whenUsersSectionFailed_thenOtherSectionsAreDecoded() throws {
        let payload = try decodeFixture()

        XCTAssertEqual(2, payload.messages?.results?.count)
        XCTAssertNotNil(payload.messages?.next)
        XCTAssertNil(payload.messages?.error)
        XCTAssertNil(payload.messages?.warning)
        XCTAssertEqual(1, payload.messages?.resultsWarning?.warningCode)
        XCTAssertEqual(500, payload.messages?.resultsWarning?.channelSearchCount)

        XCTAssertNil(payload.users?.users)
        XCTAssertNil(payload.users?.next)
        XCTAssertEqual(.backendTimeout, payload.users?.error?.code)
        XCTAssertEqual("users search timed out", payload.users?.error?.message)

        XCTAssertEqual(2, payload.channels?.channels?.count)
        XCTAssertNotNil(payload.channels?.next)
        XCTAssertNil(payload.channels?.error)
    }

    func test_decode_whenSectionsAreEmptyOrMissing() throws {
        let payload = try decode(
            """
            {"messages": {}, "users": {}, "duration": "1.00ms"}
            """
        )

        XCTAssertNotNil(payload.messages)
        XCTAssertNil(payload.messages?.results)
        XCTAssertNil(payload.messages?.next)
        XCTAssertNotNil(payload.users)
        XCTAssertNil(payload.users?.users)
        XCTAssertNil(payload.channels)
    }

    func test_decode_whenUsersSucceedWithRejectedCursor() throws {
        let payload = try decode(Self.usersJSON)

        XCTAssertEqual(["han_solo"], payload.users?.users?.map(\.id))
        XCTAssertEqual("users-cursor", payload.users?.next)
        XCTAssertEqual(.cursorRejected, payload.users?.warning?.code)
        XCTAssertNil(payload.users?.error)
        XCTAssertNil(payload.messages)
        XCTAssertNotNil(payload.channels)
    }

    func test_decode_whenErrorCodeIsUnknown_thenItIsKept() throws {
        let payload = try decode(
            """
            {"channels": {"error": {"code": "new_code", "message": "channels search failed"}}}
            """
        )

        XCTAssertEqual("new_code", payload.channels?.error?.code.rawValue)
    }

    func test_decode_whenOneResultIsMalformed_thenTheOthersAreDecoded() throws {
        let fixture = try JSONSerialization.jsonObject(with: XCTestCase.mockData(fromJSONFile: "UnifiedSearch"))
        var json = try XCTUnwrap(fixture as? [String: Any])
        var messages = try XCTUnwrap(json["messages"] as? [String: Any])
        var results = try XCTUnwrap(messages["results"] as? [[String: Any]])
        results[0] = ["message": ["id": 1]]
        messages["results"] = results
        json["messages"] = messages
        let usersObject = try JSONSerialization.jsonObject(with: Data(Self.usersJSON.utf8))
        var users = try XCTUnwrap((usersObject as? [String: Any])?["users"] as? [String: Any])
        users["users"] = [["id": 1]] + (try XCTUnwrap(users["users"] as? [[String: Any]]))
        json["users"] = users

        let payload = try JSONDecoder.stream.decode(
            SearchAllResponse.self,
            from: JSONSerialization.data(withJSONObject: json)
        )

        XCTAssertEqual(["7fd526f0-bfcf-4f74-aa96-42a69d250c88"], payload.messages?.results?.map(\.message.id))
        XCTAssertEqual(["han_solo"], payload.users?.users?.map(\.id))
        XCTAssertEqual(2, payload.channels?.channels?.count)
    }

    // MARK: - Mapping

    func test_asModel_whenUsersSectionFailed() throws {
        let results = try decodeFixture().asModel(currentUserId: currentUserId)

        let messages = try XCTUnwrap(results.messages)
        XCTAssertEqual(
            ["13b37cd3-784e-44e3-9c3e-20c06c009ee5", "7fd526f0-bfcf-4f74-aa96-42a69d250c88"],
            messages.items.map(\.id)
        )
        XCTAssertTrue(messages.hasMoreItems)
        XCTAssertNil(messages.error)
        XCTAssertFalse(messages.isCursorRejected)

        let result = try XCTUnwrap(messages.items.first)
        XCTAssertEqual("@Han Solo", result.message.text)
        XCTAssertEqual("luke_skywalker", result.message.author.id)
        XCTAssertTrue(result.message.isSentByCurrentUser)
        XCTAssertEqual(["han_solo"], result.message.mentionedUsers.map(\.id))
        XCTAssertEqual(result.channel?.cid, result.message.cid)
        XCTAssertEqual("Birthday party", result.channel?.name)
        XCTAssertEqual(8, result.channel?.memberCount)
        XCTAssertEqual(
            ["anakin_skywalker", "chewbacca", "han_solo", "leia_organa"],
            result.channel?.lastActiveMembers.map(\.id)
        )
        XCTAssertEqual("Anakin Skywalker", result.channel?.lastActiveMembers.first?.name)

        XCTAssertEqual(
            UnifiedSearchMessagesWarning(
                description: "Channel filters matched more than 500 channels. Limited search to 500 accessible channels",
                code: 1,
                searchedChannelCount: 500
            ),
            results.messagesWarning
        )

        let users = try XCTUnwrap(results.users)
        XCTAssertTrue(users.items.isEmpty)
        XCTAssertFalse(users.hasMoreItems)
        XCTAssertEqual(
            UnifiedSearchSectionError(code: .backendTimeout, message: "users search timed out"),
            users.error
        )
        XCTAssertEqual(true, users.error?.isRetryable)

        let channels = try XCTUnwrap(results.channels)
        XCTAssertEqual(["messaging:qa4-played-group", "messaging:qa3-played-group"], channels.items.map(\.cid.rawValue))
        XCTAssertTrue(channels.hasMoreItems)
        XCTAssertNil(channels.error)
        let channel = try XCTUnwrap(channels.items.first)
        XCTAssertEqual("QA4 Played Group", channel.name)
        XCTAssertEqual(3, channel.memberCount)
        XCTAssertEqual(["han_solo", "leia_organa", "luke_skywalker"], channel.lastActiveMembers.map(\.id))
        XCTAssertEqual("luke_skywalker", channel.membership?.id)
        XCTAssertTrue(channel.latestMessages.isEmpty)
    }

    func test_asModel_whenAllSectionsFail() throws {
        let results = try decode(
            """
            {
              "messages": {"error": {"code": "backend_timeout", "message": "messages search timed out"}},
              "users": {"error": {"code": "unsupported", "message": "users search is unsupported"}},
              "channels": {"error": {"code": "internal_error", "message": "channels search failed"}}
            }
            """
        ).asModel(currentUserId: currentUserId)

        XCTAssertEqual(
            UnifiedSearchSectionError(code: .backendTimeout, message: "messages search timed out"),
            results.messages?.error
        )
        XCTAssertEqual(true, results.messages?.items.isEmpty)
        XCTAssertEqual(
            UnifiedSearchSectionError(code: .unsupported, message: "users search is unsupported"),
            results.users?.error
        )
        XCTAssertEqual(true, results.users?.items.isEmpty)
        XCTAssertEqual(
            UnifiedSearchSectionError(code: .internalError, message: "channels search failed"),
            results.channels?.error
        )
        XCTAssertEqual(true, results.channels?.items.isEmpty)
    }

    func test_asModel_whenSectionsAreEmptyOrMissing() throws {
        let results = try decode(
            """
            {"messages": {}, "users": {}}
            """
        ).asModel(currentUserId: currentUserId)

        XCTAssertEqual(true, results.messages?.items.isEmpty)
        XCTAssertEqual(false, results.messages?.hasMoreItems)
        XCTAssertNil(results.messages?.error)
        XCTAssertEqual(true, results.users?.items.isEmpty)
        XCTAssertNil(results.channels)
        XCTAssertNil(results.messagesWarning)
    }

    func test_asModel_whenUsersSucceedWithRejectedCursor() throws {
        let results = try decode(Self.usersJSON).asModel(currentUserId: currentUserId)

        let users = try XCTUnwrap(results.users)
        XCTAssertEqual(["han_solo"], users.items.map(\.id))
        XCTAssertEqual("Han Solo", users.items.first?.name)
        XCTAssertTrue(users.hasMoreItems)
        XCTAssertEqual("users-cursor", users.next)
        XCTAssertTrue(users.isCursorRejected)
        XCTAssertNil(results.messages)
        XCTAssertEqual(true, results.channels?.items.isEmpty)
    }

    func test_asModel_whenMessageChannelIdIsInvalid_thenResultIsSkipped() throws {
        let fixture = try JSONSerialization.jsonObject(with: XCTestCase.mockData(fromJSONFile: "UnifiedSearch"))
        var json = try XCTUnwrap(fixture as? [String: Any])
        var messages = try XCTUnwrap(json["messages"] as? [String: Any])
        var results = try XCTUnwrap(messages["results"] as? [[String: Any]])
        var message = try XCTUnwrap(results[0]["message"] as? [String: Any])
        message["cid"] = "invalid"
        message["channel"] = nil
        results[0]["message"] = message
        messages["results"] = results
        json["messages"] = messages
        let payload = try JSONDecoder.stream.decode(
            SearchAllResponse.self,
            from: JSONSerialization.data(withJSONObject: json)
        )

        let items = try XCTUnwrap(payload.asModel(currentUserId: currentUserId).messages).items

        XCTAssertEqual(["7fd526f0-bfcf-4f74-aa96-42a69d250c88"], items.map(\.id))
    }

    func test_asModel_whenMatchedTermsArePresentOrMissing() throws {
        let fixture = try JSONSerialization.jsonObject(with: XCTestCase.mockData(fromJSONFile: "UnifiedSearch"))
        var json = try XCTUnwrap(fixture as? [String: Any])
        var messages = try XCTUnwrap(json["messages"] as? [String: Any])
        var results = try XCTUnwrap(messages["results"] as? [[String: Any]])
        results[0]["matched_terms"] = ["test", "tested"]
        messages["results"] = results
        json["messages"] = messages

        let payload = try JSONDecoder.stream.decode(
            SearchAllResponse.self,
            from: JSONSerialization.data(withJSONObject: json)
        )

        XCTAssertEqual(["test", "tested"], payload.messages?.results?[0].matchedTerms)
        XCTAssertNil(payload.messages?.results?[1].matchedTerms)

        let items = try XCTUnwrap(payload.asModel(currentUserId: currentUserId).messages).items
        XCTAssertEqual(["test", "tested"], items[0].matchedTerms)
        XCTAssertEqual([], items[1].matchedTerms)
    }

    func test_sectionError_retryability() {
        XCTAssertTrue(UnifiedSearchSectionError(code: .backendTimeout, message: "").isRetryable)
        XCTAssertTrue(UnifiedSearchSectionError(code: .backendUnavailable, message: "").isRetryable)
        XCTAssertFalse(UnifiedSearchSectionError(code: .unsupported, message: "").isRetryable)
        XCTAssertFalse(UnifiedSearchSectionError(code: .internalError, message: "").isRetryable)
        XCTAssertFalse(UnifiedSearchSectionError(code: .init(rawValue: "new_code"), message: "").isRetryable)
        XCTAssertEqual(
            "users search timed out",
            UnifiedSearchSectionError(code: .backendTimeout, message: "users search timed out").localizedDescription
        )
    }

    // MARK: - Helpers

    private func decodeFixture() throws -> SearchAllResponse {
        try JSONDecoder.stream.decode(
            SearchAllResponse.self,
            from: XCTestCase.mockData(fromJSONFile: "UnifiedSearch")
        )
    }

    private func decode(_ json: String) throws -> SearchAllResponse {
        try JSONDecoder.stream.decode(SearchAllResponse.self, from: Data(json.utf8))
    }

    private static let usersJSON = """
    {
      "users": {
        "users": [
          {
            "id": "han_solo",
            "name": "Han Solo",
            "language": "fr",
            "role": "user",
            "teams": [],
            "created_at": "2022-02-03T16:11:26.478542Z",
            "updated_at": "2026-11-12T11:45:54.96612Z",
            "banned": false,
            "online": true,
            "invisible": false,
            "shadow_banned": false,
            "blocked_user_ids": [],
            "channel_mutes": [],
            "devices": [],
            "mutes": [],
            "total_unread_count": 0,
            "unread_channels": 0,
            "unread_count": 0,
            "unread_threads": 0,
            "custom": { "birthland": "Corellia" }
          }
        ],
        "next": "users-cursor",
        "warning": { "code": "cursor_rejected" }
      },
      "channels": {},
      "duration": "12.50ms"
    }
    """
}
