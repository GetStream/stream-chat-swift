//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import StreamChat
@testable import StreamChatCommonUI
@testable import StreamChatTestTools
@testable import StreamChatUI
import XCTest

final class ChatChannelNamer_Tests: XCTestCase {
    var defaultMembers: [ChatChannelMember]!

    override func setUp() {
        super.setUp()

        defaultMembers = [
            .mock(
                id: .unique,
                name: "Darth Vader",
                imageURL: nil,
                isOnline: true
            ),
            .mock(
                id: .unique,
                name: "Darth Maul",
                imageURL: nil,
                isOnline: true
            ),
            .mock(
                id: .unique,
                name: "Kylo Ren",
                imageURL: nil,
                isOnline: true
            )
        ]
    }

    func test_defaultChannelNamer_whenChannelHasName_showsChannelName() {
        // Create channel and currentUserId
        let channel = ChatChannel.mock(
            cid: .unique,
            name: "Darth Channel",
            imageURL: TestImages.vader.url,
            lastActiveMembers: defaultMembers
        )

        let currentUserId: String = .unique
        let namer = DefaultChatChannelNamer()
        let nameForChannel = namer(channel, currentUserId)

        XCTAssertEqual(nameForChannel, "Darth Channel")
    }

    func test_defaultChannelNamer_directChannel_whenChannelHasNoName_andExactly2Members_showsCurrentMembers() {
        // Create channel and currentUserId

        defaultMembers = [
            .mock(
                id: .unique,
                name: "Darth Vader",
                imageURL: nil,
                isOnline: true
            ),
            .mock(
                id: .unique,
                name: "Darth Maul",
                imageURL: nil,
                isOnline: true
            )
        ]

        let channel = ChatChannel.mockDMChannel(
            name: nil,
            lastActiveMembers: defaultMembers
        )

        let currentUserId: String = .unique

        let namer = DefaultChatChannelNamer()
        let nameForChannel = namer(channel, currentUserId)

        XCTAssertEqual(nameForChannel, "Darth Maul and Darth Vader")
    }

    func test_defaultChannelNamer_directChannel_whenChannelHasNoName_whenChannelHasNoMembers_showsCurrentUserId() {
        // Create channel and currentUserId
        let channel = ChatChannel.mockDMChannel(
            name: nil
        )

        let currentUserId: String = .unique

        let namer = DefaultChatChannelNamer()
        let nameForChannel = namer(channel, currentUserId)

        XCTAssertEqual(nameForChannel, nil)
    }

    func test_defaultChannelNamer_directChannel_whenChannelHasNoName_whenChannelHasOnlyCurrentMember_showsCurrentMemberName() {
        // Create channel and currentUserId
        let currentUser: ChatChannelMember = .mock(id: .unique, name: "Luke Skywalker")

        let channel = ChatChannel.mockDMChannel(
            name: nil,
            lastActiveMembers: [currentUser]
        )

        let currentUserId: String = currentUser.id

        let namer = DefaultChatChannelNamer()
        let nameForChannel = namer(channel, currentUserId)

        XCTAssertEqual(nameForChannel, currentUser.name)
    }

    func test_defaultChannelNamer_directChannel_whenChannelHasNoName_andMoreThan2Members_showsMembersAndNMore() {
        // Create channel and currentUserId
        let channel = ChatChannel.mockDMChannel(
            name: nil,
            lastActiveMembers: defaultMembers
        )

        let currentUserId: String = .unique

        let namer = DefaultChatChannelNamer()
        let nameForChannel = namer(channel, currentUserId)

        XCTAssertEqual(nameForChannel, "Darth Maul, Darth Vader and 1 more")
    }

    func test_defaultChannelNamer_groupChannel_whenChannelHasNoName_showsMembersAndNMore() {
        let channel = ChatChannel.mock(
            cid: .unique,
            name: nil,
            lastActiveMembers: defaultMembers
        )

        let namer = DefaultChatChannelNamer()
        let nameForChannel = namer(channel, .unique)

        XCTAssertEqual(nameForChannel, "Darth Maul, Darth Vader and 1 more")
    }

    func test_defaultChannelNamer_groupChannel_whenChannelHasEmptyName_showsMembers() {
        let channel = ChatChannel.mock(
            cid: .unique,
            name: "",
            lastActiveMembers: Array(defaultMembers.prefix(2))
        )

        let namer = DefaultChatChannelNamer()
        let nameForChannel = namer(channel, .unique)

        XCTAssertEqual(nameForChannel, "Darth Maul and Darth Vader")
    }

    func test_defaultChannelNamer_groupChannel_whenChannelNameIsWhitespaceOnly_showsMembers() {
        let channel = ChatChannel.mock(
            cid: .unique,
            name: " \n\t ",
            lastActiveMembers: Array(defaultMembers.prefix(2))
        )

        let namer = DefaultChatChannelNamer()
        let nameForChannel = namer(channel, .unique)

        XCTAssertEqual(nameForChannel, "Darth Maul and Darth Vader")
    }

    func test_defaultChannelNamer_groupChannel_whenChannelHasNoNameAndNoMembers_returnsNil() {
        let channel = ChatChannel.mock(
            cid: .unique,
            name: nil
        )

        let namer = DefaultChatChannelNamer()
        let nameForChannel = namer(channel, .unique)

        XCTAssertNil(nameForChannel)
    }

    func test_defaultChannelNamer_withModifiedParameters_customSeparator() {
        // Create channel ID, channel and currentUserId

        let channel = ChatChannel.mockDMChannel(
            name: nil,
            lastActiveMembers: defaultMembers
        )

        let currentUserId: String = .unique

        let namer = DefaultChatChannelNamer(separator: " |")
        let nameForChannel = namer(channel, currentUserId)

        XCTAssertEqual(nameForChannel, "Darth Maul | Darth Vader and 1 more")
    }

    func test_defaultChannelNamer_withModifiedParameters_numberOfMaximumMembers() {
        defaultMembers = [
            .mock(
                id: .unique,
                name: "Darth Vader",
                imageURL: nil,
                isOnline: true
            ),
            .mock(
                id: .unique,
                name: "Darth Maul",
                imageURL: nil,
                isOnline: true
            ),
            .mock(
                id: .unique,
                name: "Kylo Ren",
                imageURL: nil,
                isOnline: true
            ),
            .mock(
                id: .unique,
                name: "Darth Bane",
                imageURL: nil,
                isOnline: true
            )
        ]
        // Create channel ID, channel and currentUserId
        let channel = ChatChannel.mockDMChannel(
            name: nil,
            lastActiveMembers: defaultMembers
        )

        let currentUserId: String = .unique

        let namer = DefaultChatChannelNamer(maxMemberNames: 4, separator: " |")
        let nameForChannel = namer(channel, currentUserId)

        XCTAssertEqual(nameForChannel, "Darth Bane | Darth Maul | Darth Vader | Kylo Ren")
    }

    // MARK: - Scheduled Message Channel

    @MainActor func test_defaultChannelNameFormatter_scheduledMessageChannel_whenChannelHasName_showsChannelName() {
        let channel = ScheduledMessage.mock(channelName: "Darth Channel", channelMembers: defaultMembers).channel

        XCTAssertEqual(DefaultChannelNameFormatter().format(channel: channel, forCurrentUserId: .unique), "Darth Channel")
    }

    @MainActor func test_defaultChannelNameFormatter_scheduledMessageChannel_directChannel_showsMembers() {
        let currentUser: ChatChannelMember = .mock(id: .unique, name: "Luke Skywalker")
        let formatter = DefaultChannelNameFormatter()
        func name(members: [ChatChannelMember]) -> String? {
            let channel = ScheduledMessage.mock(cid: .directMessage, channelMembers: [currentUser] + members).channel
            return formatter.format(channel: channel, forCurrentUserId: currentUser.id)
        }

        XCTAssertEqual(name(members: []), "Luke Skywalker")
        XCTAssertEqual(name(members: Array(defaultMembers.prefix(1))), "Darth Vader")
        XCTAssertEqual(name(members: Array(defaultMembers.prefix(2))), "Darth Maul and Darth Vader")
        XCTAssertEqual(name(members: defaultMembers), "Darth Maul, Darth Vader and 1 more")
    }

    @MainActor func test_defaultChannelNameFormatter_scheduledMessageChannel_groupChannel_whenChannelHasNoName_showsMembers() {
        let channel = ScheduledMessage.mock(channelMembers: defaultMembers).channel

        XCTAssertEqual(
            DefaultChannelNameFormatter().format(channel: channel, forCurrentUserId: .unique),
            "Darth Maul, Darth Vader and 1 more"
        )
    }

    @MainActor func test_customChannelNameFormatter_scheduledMessageChannel_usesDefaultName() {
        struct CustomFormatter: ChannelNameFormatter {
            func format(channel: ChatChannel, forCurrentUserId currentUserId: UserId?) -> String? { "Custom" }
        }
        let channel = ScheduledMessage.mock(cid: .directMessage, channelMembers: Array(defaultMembers.prefix(2))).channel

        XCTAssertEqual(CustomFormatter().format(channel: channel, forCurrentUserId: .unique), "Darth Maul and Darth Vader")
    }
}

private extension ChannelId {
    static var directMessage: ChannelId { ChannelId(type: .messaging, id: "!members-" + .unique) }
}
