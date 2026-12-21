//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class UserPayload_Tests: XCTestCase {
    let currentUserJSON = XCTestCase.mockData(fromJSONFile: "CurrentUser")
    let otherUserJSON = XCTestCase.mockData(fromJSONFile: "OtherUser")

    func test_currentUserJSON_isSerialized_withDefaultExtraData() throws {
        let payload = try JSONDecoder.default.decode(UserPayload.self, from: currentUserJSON)
        XCTAssertEqual(payload.id, "broken-waterfall-5")
        XCTAssertEqual(payload.isBanned, false)
        XCTAssertEqual(payload.createdAt, "2019-12-12T15:33:46.488935Z".toDate())
        XCTAssertEqual(payload.lastActiveAt, "2020-06-10T13:24:00.501797Z".toDate())
        XCTAssertEqual(payload.updatedAt, "2020-06-10T14:11:29.946106Z".toDate())
        XCTAssertEqual(payload.avgResponseTime, 20)
        XCTAssertNil(payload.deactivatedAt)
        XCTAssertEqual(payload.name, "Broken Waterfall")
        XCTAssertEqual(
            payload.imageURL,
            URL(string: "https://getstream.io/random_svg/?id=broken-waterfall-5&amp;name=Broken+waterfall")!
        )
        XCTAssertEqual(payload.role, "user")
        XCTAssertEqual(payload.isOnline, true)
        XCTAssertEqual(payload.teams.count, 3)
        XCTAssertEqual(payload.language, "pt")
    }

    func test_currentUserJSON_isSerialized_withCustomExtraData() throws {
        let payload = try JSONDecoder.default.decode(UserPayload.self, from: currentUserJSON)
        XCTAssertEqual(payload.id, "broken-waterfall-5")
        XCTAssertEqual(payload.isBanned, false)
        XCTAssertEqual(payload.createdAt, "2019-12-12T15:33:46.488935Z".toDate())
        XCTAssertEqual(payload.lastActiveAt, "2020-06-10T13:24:00.501797Z".toDate())
        XCTAssertEqual(payload.updatedAt, "2020-06-10T14:11:29.946106Z".toDate())
        XCTAssertNil(payload.deactivatedAt)
        XCTAssertEqual(payload.role, "user")
        XCTAssertEqual(payload.isOnline, true)
        XCTAssertEqual(payload.teams.count, 3)
        XCTAssertEqual(payload.language, "pt")

        XCTAssertEqual(payload.extraData, ["secret_note": .string("Anaking is Vader!")])
    }

    func test_otherUserJSON_isSerialized_withDefaultExtraData() throws {
        let payload = try JSONDecoder.default.decode(UserPayload.self, from: otherUserJSON)
        XCTAssertEqual(payload.id, "bitter-cloud-0")
        XCTAssertEqual(payload.isBanned, true)
        XCTAssertEqual(payload.isOnline, true)
        XCTAssertEqual(payload.name, "Bitter cloud")
        XCTAssertEqual(payload.createdAt, "2020-06-09T18:33:04.070518Z".toDate())
        XCTAssertEqual(payload.lastActiveAt, "2020-06-09T18:33:04.075114Z".toDate())
        XCTAssertEqual(payload.updatedAt, "2020-06-09T18:33:04.078929Z".toDate())
        XCTAssertEqual(payload.avgResponseTime, 5)
        XCTAssertNil(payload.deactivatedAt)
        XCTAssertEqual(
            payload.imageURL,
            URL(string: "https://getstream.io/random_png/?name=Bitter+cloud")!
        )
        XCTAssertEqual(payload.teams.count, 3)
        XCTAssertEqual(payload.language, "pt")
        XCTAssertEqual(payload.role, "guest")
        XCTAssertEqual(payload.isOnline, true)
        XCTAssertEqual(payload.teamsRole, ["ios": "guest"])
    }

    func test_deactivatedUserJSON_isSerialized() throws {
        let deactivatedUserJSON = XCTestCase.mockData(fromJSONFile: "DeactivatedUser")
        let payload = try JSONDecoder.default.decode(UserPayload.self, from: deactivatedUserJSON)
        XCTAssertEqual(payload.id, "deactivated-5")
        XCTAssertEqual(payload.isBanned, false)
        XCTAssertEqual(payload.isOnline, true)
        XCTAssertEqual(payload.name, "Deactivated Waterfall")
        XCTAssertEqual(payload.createdAt, "2019-12-12T15:33:46.488935Z".toDate())
        XCTAssertEqual(payload.lastActiveAt, "2020-06-10T13:24:00.501797Z".toDate())
        XCTAssertEqual(payload.updatedAt, "2020-06-10T14:11:29.946106Z".toDate())
        XCTAssertEqual(payload.deactivatedAt, "2017-05-09T13:32:30.628Z".toDate())
        XCTAssertEqual(
            payload.imageURL,
            URL(string: "https://getstream.io/random_svg/?id=deactivated-waterfall-5&amp;name=Deactivated+waterfall")!
        )
        XCTAssertEqual(payload.teams.count, 3)
        XCTAssertEqual(payload.role, "user")
        XCTAssertEqual(payload.isOnline, true)
    }

    func test_unread_isSerialized() throws {
        let json = XCTestCase.mockData(fromJSONFile: "Unread")
        let payload = try JSONDecoder.default.decode(CurrentUserUnreads.self, from: json)
        XCTAssertEqual(payload.totalUnreadCount, 1)
        XCTAssertEqual(payload.totalUnreadThreadsCount, 1)
        XCTAssertEqual(payload.channels[0].channelId.rawValue, "messaging:898be601-5f8b-40cc-919a-3f44e6b4fe64")
        XCTAssertEqual(payload.channels[0].unreadCount, 1)
        XCTAssertTrue(payload.channels[0].hasUnread)
        XCTAssertFalse(payload.channels[0].softUnread)
        XCTAssertEqual(payload.channels[0].lastRead, "2024-03-11T23:00:55.941654Z".toDate())
        XCTAssertEqual(payload.channelType[0].channelType.rawValue, "messaging")
        XCTAssertEqual(payload.channelType[0].channelCount, 2)
        XCTAssertEqual(payload.channelType[0].unreadCount, 3)
        XCTAssertEqual(payload.threads[0].unreadCount, 5)
        XCTAssertEqual(payload.threads[0].lastRead, "0001-01-01T00:00:00Z".toDate())
        XCTAssertEqual(payload.threads[0].lastReadMessageId, "6e75266e-c8e9-49f9-be87-f8e745e94821")
        XCTAssertEqual(payload.threads[0].parentMessageId, "6e75266e-c8e9-49f9-be87-f8e745e94821")
    }

    func test_unreadChannel_decodesHasUnreadAndSoftUnread() throws {
        let json = Data("""
        {
            "total_unread_count": 2,
            "total_unread_threads_count": 0,
            "channels": [
                {
                    "channel_id": "messaging:soft-unread",
                    "has_unread": true,
                    "soft_unread": true,
                    "unread_count": 0
                },
                {
                    "channel_id": "messaging:large-channel",
                    "has_unread": true,
                    "unread_count": 0
                },
                {
                    "channel_id": "messaging:read-channel",
                    "has_unread": false,
                    "soft_unread": false,
                    "unread_count": 0
                }
            ],
            "channel_type": [],
            "threads": []
        }
        """.utf8)

        let payload = try JSONDecoder.default.decode(CurrentUserUnreads.self, from: json)
        XCTAssertEqual(payload.channels.count, 3)

        XCTAssertTrue(payload.channels[0].hasUnread)
        XCTAssertTrue(payload.channels[0].softUnread)
        XCTAssertEqual(payload.channels[0].unreadCount, 0)

        XCTAssertTrue(payload.channels[1].hasUnread)
        XCTAssertFalse(payload.channels[1].softUnread)
        XCTAssertEqual(payload.channels[1].unreadCount, 0)

        XCTAssertFalse(payload.channels[2].hasUnread)
        XCTAssertFalse(payload.channels[2].softUnread)
    }
    
    // MARK: - Extra data

    private var expectedCustomExtraData: [String: RawJSON] {
        [
            "secret_note": .string("Anakin is Vader!"),
            "good_movies_count": .number(3),
            "awesome": .bool(true),
            "nested_stuff": .dictionary([
                "how_many_times": .number(42),
                "small": .number(0.001),
                "colors": .array([.string("blue"), .string("yellow"), .number(42)])
            ])
        ]
    }

    func test_userPayload_whenExtraDataIsNestedInCustom_isDecoded() throws {
        let json = XCTestCase.mockData(fromJSONFile: "UserPayloadWithNestedCustom")

        let response = try JSONDecoder.default.decode(UserPayload.self, from: json)

        XCTAssertEqual(response.id, "bitter-cloud-0")
        XCTAssertEqual(response.role, "guest")
        XCTAssertEqual(response.teams, ["RED", "GREEN", "BLUE"])
        XCTAssertEqual(response.extraData, expectedCustomExtraData)
    }

    // MARK: - UserPayload.asModel() Tests
    
    func test_userPayload_asModel_convertsAllPropertiesCorrectly() {
        // Given: UserPayload with all properties set
        let userId = "test-user-id"
        let name = "Test User"
        let imageURL = URL(string: "https://example.com/avatar.png")!
        let role = UserRole.admin
        let teamsRole = ["ios": UserRole.guest, "android": UserRole.admin]
        let createdAt = Date(timeIntervalSince1970: 1_609_459_200) // 2021-01-01
        let updatedAt = Date(timeIntervalSince1970: 1_609_545_600) // 2021-01-02
        let deactivatedAt = Date(timeIntervalSince1970: 1_609_632_000) // 2021-01-03
        let lastActiveAt = Date(timeIntervalSince1970: 1_609_718_400) // 2021-01-04
        let isOnline = true
        let isBanned = false
        let teams = ["team1", "team2", "team3"]
        let language = "en"
        let avgResponseTime = 30
        let extraData: [String: RawJSON] = ["custom_field": .string("custom_value")]
        
        let payload = UserPayload.dummy(
            userId: userId,
            name: name,
            imageUrl: imageURL,
            role: role,
            teamsRole: teamsRole,
            extraData: extraData,
            teams: teams,
            language: language,
            avgResponseTime: avgResponseTime,
            isOnline: isOnline,
            isBanned: isBanned,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deactivatedAt: deactivatedAt,
            lastActiveAt: lastActiveAt
        )
        
        // When: Converting to ChatUser model
        let chatUser = payload.asModel()
        
        // Then: All properties are correctly mapped
        XCTAssertEqual(chatUser.id, userId)
        XCTAssertEqual(chatUser.name, name)
        XCTAssertEqual(chatUser.imageURL, imageURL)
        XCTAssertEqual(chatUser.isOnline, isOnline)
        XCTAssertEqual(chatUser.isBanned, isBanned)
        XCTAssertEqual(chatUser.isFlaggedByCurrentUser, false) // Always false in conversion
        XCTAssertEqual(chatUser.userRole, role)
        XCTAssertEqual(chatUser.teamsRole, teamsRole)
        XCTAssertEqual(chatUser.userCreatedAt, createdAt)
        XCTAssertEqual(chatUser.userUpdatedAt, updatedAt)
        XCTAssertEqual(chatUser.userDeactivatedAt, deactivatedAt)
        XCTAssertEqual(chatUser.lastActiveAt, lastActiveAt)
        XCTAssertEqual(chatUser.teams, Set(teams))
        XCTAssertEqual(chatUser.language?.languageCode, language)
        XCTAssertEqual(chatUser.avgResponseTime, avgResponseTime)
        XCTAssertEqual(chatUser.extraData, extraData)
    }
    
    func test_userPayload_asModel_withNilValues_handlesCorrectly() {
        // Given: UserPayload with nil optional values
        let userId = "test-user-id-nil"
        let role = UserRole.user
        let createdAt = Date()
        let updatedAt = Date()
        let extraData: [String: RawJSON] = [:]
        
        let payload = UserPayload.dummy(
            userId: userId,
            name: nil,
            imageUrl: nil,
            role: role,
            extraData: extraData,
            teams: [],
            isOnline: false,
            isBanned: true,
            createdAt: createdAt,
            updatedAt: updatedAt,
            lastActiveAt: nil
        )
        
        // When: Converting to ChatUser model
        let chatUser = payload.asModel()
        
        // Then: Nil values are correctly handled
        XCTAssertEqual(chatUser.id, userId)
        XCTAssertNil(chatUser.name)
        XCTAssertNil(chatUser.imageURL)
        XCTAssertEqual(chatUser.isOnline, false)
        XCTAssertEqual(chatUser.isBanned, true)
        XCTAssertEqual(chatUser.isFlaggedByCurrentUser, false)
        XCTAssertEqual(chatUser.userRole, role)
        XCTAssertNil(chatUser.teamsRole)
        XCTAssertEqual(chatUser.userCreatedAt, createdAt)
        XCTAssertEqual(chatUser.userUpdatedAt, updatedAt)
        XCTAssertNil(chatUser.userDeactivatedAt)
        XCTAssertNil(chatUser.lastActiveAt)
        XCTAssertEqual(chatUser.teams, Set<String>())
        XCTAssertNil(chatUser.language)
        XCTAssertNil(chatUser.avgResponseTime)
        XCTAssertEqual(chatUser.extraData, extraData)
    }
}

final class UserUpdateResponse_Tests: XCTestCase {
    func test_currentUserUpdateResponseJSON_isSerialized() throws {
        let currentUserUpdateResponseJSON = XCTestCase.mockData(fromJSONFile: "UserUpdateResponse")
        let payload = try JSONDecoder.default.decode(
            CurrentUserUpdateResponse.self, from: currentUserUpdateResponseJSON
        )
        let user = try XCTUnwrap(payload.users.first?.value)
        XCTAssertEqual(user.id, "luke_skywalker")
        XCTAssertEqual(user.role, "user")
        XCTAssertEqual(user.createdAt, "2020-12-07T11:36:47.059906Z".toDate())
        XCTAssertEqual(user.updatedAt, "2021-01-11T10:36:24.488391Z".toDate())
        XCTAssertEqual(user.lastActive, "2021-01-08T19:16:54.380686Z".toDate())
        XCTAssertEqual(user.banned, false)
        XCTAssertEqual(user.online, false)
        XCTAssertEqual(user.name, "Luke")
        let expectedImage = "https://vignette.wikia.nocookie.net/starwars/images/2/20/LukeTLJ.jpg"
        XCTAssertEqual(user.image, expectedImage)
        XCTAssertEqual(user.custom, ["secret_note": .string("Anaking is Vader!")])
        XCTAssertEqual(user.teams.count, 3)
    }

    func test_currentUserUpdateResponseJSON_whenMissingUser_hasNoUser() throws {
        let currentUserUpdateResponseJSON = XCTestCase.mockData(fromJSONFile: "UserUpdateResponse+MissingUser")
        let payload = try JSONDecoder.default.decode(
            CurrentUserUpdateResponse.self, from: currentUserUpdateResponseJSON
        )
        XCTAssertTrue(payload.users.isEmpty)
    }
}
