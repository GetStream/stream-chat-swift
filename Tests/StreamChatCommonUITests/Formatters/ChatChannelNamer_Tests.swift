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

    func test_defaultChannelNamer_whenChannelHasNoName_AndNotDM_returnsNil() {
        // Create channel ID, channel and currentUserId
        let channelID: String = .unique

        let channel = ChatChannel.mock(
            cid: ChannelId(type: .gaming, id: channelID),
            name: nil
        )

        let currentUserId: String = .unique

        let namer = DefaultChatChannelNamer()
        let nameForChannel = namer(channel, currentUserId)

        XCTAssertEqual(nameForChannel, nil)
    }

    func test_defaultChannelNamer_whenChannelHasNoName_AndNotDM_andExactly2Members_showsOtherMemberName() {
        let currentUser: ChatChannelMember = .mock(id: .unique, name: "Luke Skywalker")
        let channel = ChatChannel.mock(
            cid: ChannelId(type: .messaging, id: .unique),
            name: nil,
            lastActiveMembers: [currentUser, defaultMembers[0]],
            memberCount: 2
        )

        XCTAssertEqual(DefaultChatChannelNamer()(channel, currentUser.id), "Darth Vader")
    }

    func test_defaultChannelNamer_whenChannelHasNoName_AndNotDM_andExactly2Members_whenOtherMemberHasNoName_showsOtherMemberId() {
        let currentUser: ChatChannelMember = .mock(id: .unique, name: "Luke Skywalker")
        let otherMember: ChatChannelMember = .mock(id: "darth-vader", name: nil)
        let channel = ChatChannel.mock(
            cid: ChannelId(type: .messaging, id: .unique),
            name: "",
            lastActiveMembers: [currentUser, otherMember],
            memberCount: 2
        )

        XCTAssertEqual(DefaultChatChannelNamer()(channel, currentUser.id), "darth-vader")
    }

    func test_defaultChannelNamer_whenChannelHasNoName_AndNotDM_andExactly2Members_whenOtherMemberIsNotLoaded_returnsNil() {
        let currentUser: ChatChannelMember = .mock(id: .unique, name: "Luke Skywalker")
        let channel = ChatChannel.mock(
            cid: ChannelId(type: .messaging, id: .unique),
            name: nil,
            lastActiveMembers: [currentUser],
            memberCount: 2
        )

        XCTAssertNil(DefaultChatChannelNamer()(channel, currentUser.id))
    }

    func test_defaultChannelNamer_whenChannelHasNoName_AndNotDM_andMoreThan2Members_returnsNil() {
        let currentUser: ChatChannelMember = .mock(id: .unique, name: "Luke Skywalker")
        let channel = ChatChannel.mock(
            cid: ChannelId(type: .messaging, id: .unique),
            name: nil,
            lastActiveMembers: [currentUser] + defaultMembers,
            memberCount: 4
        )

        XCTAssertNil(DefaultChatChannelNamer()(channel, currentUser.id))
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

    @MainActor func test_defaultChannelNameFormatter_scheduledMessageChannel_whenChannelHasNoName_andNotDM_returnsNil() {
        let channel = ScheduledMessage.mock(channelMembers: defaultMembers).channel

        XCTAssertNil(DefaultChannelNameFormatter().format(channel: channel, forCurrentUserId: .unique))
    }

    @MainActor func test_defaultChannelNameFormatter_scheduledMessageChannel_whenChannelHasNoName_andNotDM_andExactly2Members_showsOtherMemberName() {
        let currentUser: ChatChannelMember = .mock(id: .unique, name: "Luke Skywalker")
        let channel = ScheduledMessage.mock(
            channelMemberCount: 2,
            channelMembers: [currentUser, defaultMembers[0]]
        ).channel

        XCTAssertEqual(DefaultChannelNameFormatter().format(channel: channel, forCurrentUserId: currentUser.id), "Darth Vader")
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
