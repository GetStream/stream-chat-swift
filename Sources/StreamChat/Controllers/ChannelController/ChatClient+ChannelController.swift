//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

// MARK: - Factory methods to create the controller.

public extension ChatClient {
    /// Creates a new `ChatChannelController` for the channel with the provided id.
    ///
    /// - Parameters:
    ///   - cid: The id of the channel this controller represents.
    ///   - channelListQuery: The channel list query this controller is part of.
    ///   - messageOrdering: Describes the ordering the messages are presented.
    ///
    /// - Returns: A new instance of `ChatChannelController`.
    ///
    func channelController(
        for cid: ChannelId,
        channelListQuery: ChannelListQuery? = nil,
        messageOrdering: MessageOrdering = .topToBottom
    ) -> ChatChannelController {
        .init(
            channelQuery: .init(cid: cid),
            channelListQuery: channelListQuery,
            client: self,
            messageOrdering: messageOrdering
        )
    }

    /// Creates a new `ChatChannelController` for the channel with the provided channel query.
    ///
    /// - Parameters:
    ///   - channelQuery: The ChannelQuery this controller represents
    ///   - channelListQuery: The channel list query this controller is part of.
    ///   - messageOrdering: Describes the ordering the messages are presented.
    ///
    /// - Returns: A new instance of `ChatChannelController`.
    ///
    func channelController(
        for channelQuery: ChannelQuery,
        channelListQuery: ChannelListQuery? = nil,
        messageOrdering: MessageOrdering = .topToBottom
    ) -> ChatChannelController {
        .init(
            channelQuery: channelQuery,
            channelListQuery: channelListQuery,
            client: self,
            messageOrdering: messageOrdering
        )
    }

    /// Creates a `ChatChannelController` that will create a new channel, if the channel doesn't exist already.
    ///
    /// It's safe to call this method for already existing channels. However, if you queried the channel before and you're sure it exists locally,
    /// it can be faster and more convenient to use `channelController(for cid: ChannelId)` to create a controller for it.
    ///
    /// - Parameters:
    ///   - cid: The `ChannelId` for the new channel.
    ///   - name: The new channel name.
    ///   - imageURL: The new channel avatar URL.
    ///   - team: Team for new channel.
    ///   - members: Ds for the new channel members.
    ///   - isCurrentUserMember: If set to `true` the current user will be included into the channel. Is `true` by default.
    ///   - messageOrdering: Describes the ordering the messages are presented.
    ///   - invites: IDs for the new channel invitees.
    ///   - filterTags: A list of tags to add to the channel.
    ///   - extraData: Extra data for the new channel.
    ///   - channelListQuery: The channel list query the channel this controller represents is part of.
    ///   - createsChannelOnFirstMessage: When `true`, ``ChatChannelController/synchronize(_:)`` looks up an existing
    ///     channel without creating one, and the channel is created on the server only when the first message is sent.
    ///     Defaults to `false`.
    /// - Throws: `ClientError.CurrentUserDoesNotExist` if there is no currently logged-in user.
    /// - Returns: A new instance of `ChatChannelController`.
    func channelController(
        createChannelWithId cid: ChannelId,
        name: String? = nil,
        imageURL: URL? = nil,
        team: String? = nil,
        members: Set<UserId> = [],
        isCurrentUserMember: Bool = true,
        messageOrdering: MessageOrdering = .topToBottom,
        invites: Set<UserId> = [],
        filterTags: Set<String> = [],
        extraData: [String: RawJSON] = [:],
        channelListQuery: ChannelListQuery? = nil,
        createsChannelOnFirstMessage: Bool = false
    ) throws -> ChatChannelController {
        guard let currentUserId = currentUserId else {
            throw ClientError.CurrentUserDoesNotExist()
        }

        let channelInput = ChannelInput(
            name: name,
            imageURL: imageURL,
            team: team,
            members: members.union(isCurrentUserMember ? [currentUserId] : []),
            invites: invites,
            filterTags: filterTags,
            extraData: extraData
        )

        return .init(
            channelQuery: .init(type: cid.type, id: cid.id, channelInput: channelInput),
            channelListQuery: channelListQuery,
            client: self,
            isChannelAlreadyCreated: false,
            createsChannelOnFirstMessage: createsChannelOnFirstMessage,
            messageOrdering: messageOrdering
        )
    }

    /// Creates a new `ChatChannelController` for creating a channel with the provided id and members with additional data.
    ///
    /// Use this overload to set member extra data when the channel is created, for example to assign the `channel_role` of a member.
    ///
    /// It's safe to call this method for already existing channels. However, if you queried the channel before and you're sure it exists locally,
    /// it can be faster and more convenient to use `channelController(for cid: ChannelId)` to create a controller for it.
    ///
    /// - Parameters:
    ///   - cid: The `ChannelId` for the new channel.
    ///   - name: The new channel name.
    ///   - imageURL: The new channel avatar URL.
    ///   - team: Team for new channel.
    ///   - members: The new channel members, with their optional extra data.
    ///   - isCurrentUserMember: If set to `true` the current user will be included into the channel. Is `true` by default.
    ///   - messageOrdering: Describes the ordering the messages are presented.
    ///   - invites: IDs for the new channel invitees.
    ///   - filterTags: A list of tags to add to the channel.
    ///   - extraData: Extra data for the new channel.
    ///   - channelListQuery: The channel list query the channel this controller represents is part of.
    ///   - createsChannelOnFirstMessage: When `true`, ``ChatChannelController/synchronize(_:)`` looks up an existing
    ///     channel without creating one, and the channel is created on the server only when the first message is sent.
    ///     Defaults to `false`.
    /// - Throws: `ClientError.CurrentUserDoesNotExist` if there is no currently logged-in user.
    /// - Returns: A new instance of `ChatChannelController`.
    func channelController(
        createChannelWithId cid: ChannelId,
        name: String? = nil,
        imageURL: URL? = nil,
        team: String? = nil,
        members: [MemberInfo],
        isCurrentUserMember: Bool = true,
        messageOrdering: MessageOrdering = .topToBottom,
        invites: Set<UserId> = [],
        filterTags: Set<String> = [],
        extraData: [String: RawJSON] = [:],
        channelListQuery: ChannelListQuery? = nil,
        createsChannelOnFirstMessage: Bool = false
    ) throws -> ChatChannelController {
        guard let currentUserId = currentUserId else {
            throw ClientError.CurrentUserDoesNotExist()
        }

        let channelInput = ChannelInput(
            name: name,
            imageURL: imageURL,
            team: team,
            members: members + (isCurrentUserMember ? [MemberInfo(userId: currentUserId)] : []),
            invites: invites,
            filterTags: filterTags,
            extraData: extraData
        )

        return .init(
            channelQuery: .init(type: cid.type, id: cid.id, channelInput: channelInput),
            channelListQuery: channelListQuery,
            client: self,
            isChannelAlreadyCreated: false,
            createsChannelOnFirstMessage: createsChannelOnFirstMessage,
            messageOrdering: messageOrdering
        )
    }

    /// Creates a `ChatChannelController` that will create a new channel with the provided members without having to specify
    /// the channel id explicitly. This is great for direct message channels because the channel should be uniquely identified by
    /// its members. If the channel for these members already exist, it will be reused.
    ///
    /// It's safe to call this method for already existing channels. However, if you queried the channel before and you're sure it exists locally,
    /// it can be faster and more convenient to use `channelController(for cid: ChannelId)` to create a controller for it.
    ///
    /// - Parameters:
    ///   - members: Members for the new channel. Must not be empty.
    ///   - type: The type of the channel.
    ///   - isCurrentUserMember: If set to `true` the current user will be included into the channel. Is `true` by default.
    ///   - messageOrdering: Describes the ordering the messages are presented.
    ///   - name: The new channel name.
    ///   - imageURL: The new channel avatar URL.
    ///   - team: Team for the new channel.
    ///   - filterTags: A list of tags to add to the channel.
    ///   - extraData: Extra data for the new channel.
    ///   - channelListQuery: The channel list query the channel this controller represents is part of.
    ///   - createsChannelOnFirstMessage: When `true`, ``ChatChannelController/synchronize(_:)`` looks up an existing
    ///     channel without creating one, and the channel is created on the server only when the first message is sent.
    ///     Defaults to `false`.
    ///
    /// - Throws:
    ///     - `ClientError.ChannelEmptyMembers` if `members` is empty.
    ///     - `ClientError.CurrentUserDoesNotExist` if there is no currently logged-in user.
    /// - Returns: A new instance of `ChatChannelController`.
    func channelController(
        createDirectMessageChannelWith members: Set<UserId>,
        type: ChannelType = .messaging,
        isCurrentUserMember: Bool = true,
        messageOrdering: MessageOrdering = .topToBottom,
        name: String? = nil,
        imageURL: URL? = nil,
        team: String? = nil,
        filterTags: Set<String> = [],
        extraData: [String: RawJSON],
        channelListQuery: ChannelListQuery? = nil,
        createsChannelOnFirstMessage: Bool = false
    ) throws -> ChatChannelController {
        guard let currentUserId = currentUserId else { throw ClientError.CurrentUserDoesNotExist() }
        guard !members.isEmpty else { throw ClientError.ChannelEmptyMembers() }

        let channelInput = ChannelInput(
            name: name,
            imageURL: imageURL,
            team: team,
            members: members.union(isCurrentUserMember ? [currentUserId] : []),
            invites: [],
            filterTags: filterTags,
            extraData: extraData
        )
        return .init(
            channelQuery: .init(type: type, id: nil, channelInput: channelInput),
            channelListQuery: channelListQuery,
            client: self,
            isChannelAlreadyCreated: false,
            createsChannelOnFirstMessage: createsChannelOnFirstMessage,
            messageOrdering: messageOrdering
        )
    }
}
