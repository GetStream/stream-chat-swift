//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// Triggered when a new message is sent to a channel the current user is member of.
public final class NotificationMessageNewEvent: ChannelSpecificEvent, HasUnreadCount, HasUnreadChannelCountsByGroup {
    /// The identifier of a channel a message is sent to.
    public var cid: ChannelId { channel.cid }

    /// The channel a message was sent to.
    public let channel: ChatChannel

    /// The sent message.
    public let message: ChatMessage

    /// The event timestamp.
    public let createdAt: Date

    /// The unread counts of the current user.
    public let unreadCount: UnreadCount?

    /// Unread channel counts keyed by the backend-provided group identifier.
    public let unreadChannelCountsByGroup: [String: Int]?

    let queryTimestamp: Date
    let wasChannelSoftUnread: Bool

    init(
        channel: ChatChannel,
        message: ChatMessage,
        queryTimestamp: Date,
        createdAt: Date,
        unreadCount: UnreadCount?,
        unreadChannelCountsByGroup: [String: Int]? = nil,
        wasChannelSoftUnread: Bool = false
    ) {
        self.channel = channel
        self.message = message
        self.queryTimestamp = queryTimestamp
        self.createdAt = createdAt
        self.unreadCount = unreadCount
        self.unreadChannelCountsByGroup = unreadChannelCountsByGroup
        self.wasChannelSoftUnread = wasChannelSoftUnread
    }
}

extension NotificationNewMessageEventDTO: EventDTO {
    func toDomainEvent(session: DatabaseSession) -> Event? {
        guard
            let channelDTO = session.channel(cid: channel.cid),
            let messageDTO = session.message(id: message.id),
            let currentUser = session.currentUser
        else { return nil }

        let channelRead = session.loadChannelRead(cid: channel.cid, userId: currentUser.user.id)
        let wasChannelSoftUnread = channelRead?.softUnreadClearedInCurrentTransaction ?? false

        return try? NotificationMessageNewEvent(
            channel: channelDTO.asModel(),
            message: messageDTO.asModel(),
            queryTimestamp: GroupedChannelKey.queryTimestamp(createdAt: channel.createdAt, lastMessageAt: channel.lastMessageAt, touchedAt: channel.touchedAt),
            createdAt: createdAt,
            unreadCount: UnreadCount(currentUserDTO: currentUser),
            unreadChannelCountsByGroup: currentUser.unreadChannelCountsByGroup,
            wasChannelSoftUnread: wasChannelSoftUnread
        )
    }
}

/// Triggered when all channels the current user is member of are marked as read.
public final class NotificationMarkAllReadEvent: Event, HasUnreadCount {
    /// The current user.
    public let user: ChatUser

    /// The unread counts of the current user.
    public let unreadCount: UnreadCount?

    /// The event timestamp.
    public let createdAt: Date

    init(user: ChatUser, unreadCount: UnreadCount?, createdAt: Date) {
        self.user = user
        self.unreadCount = unreadCount
        self.createdAt = createdAt
    }
}

/// Triggered when a channel the current user is member of is marked as read.
public final class NotificationMarkReadEvent: ChannelSpecificEvent, HasUnreadCount, HasUnreadChannelCountsByGroup {
    /// The current user.
    public let user: ChatUser

    /// The read channel identifier.
    public let cid: ChannelId

    /// The unread counts of the current user.
    public let unreadCount: UnreadCount?

    /// Unread channel counts keyed by the backend-provided group identifier.
    public let unreadChannelCountsByGroup: [String: Int]?

    /// The id of the last read message id
    public let lastReadMessageId: MessageId?

    /// The event timestamp.
    public let createdAt: Date

    init(
        user: ChatUser,
        cid: ChannelId,
        unreadCount: UnreadCount?,
        unreadChannelCountsByGroup: [String: Int]? = nil,
        lastReadMessageId: MessageId?,
        createdAt: Date
    ) {
        self.user = user
        self.cid = cid
        self.unreadCount = unreadCount
        self.unreadChannelCountsByGroup = unreadChannelCountsByGroup
        self.lastReadMessageId = lastReadMessageId
        self.createdAt = createdAt
    }
}

/// Triggered when a channel the current user is member of is marked as unread.
public final class NotificationMarkUnreadEvent: ChannelSpecificEvent, HasUnreadChannelCountsByGroup {
    /// The current user.
    public let user: ChatUser

    /// The read channel identifier.
    public let cid: ChannelId

    /// The event timestamp.
    public let createdAt: Date

    /// The id of the first unread message, or empty when ``softUnread`` is `true`.
    public let firstUnreadMessageId: MessageId

    /// The id of the last read message id
    public let lastReadMessageId: MessageId?

    /// The timestamp of the last read message, or ``createdAt`` when ``softUnread`` is `true` and no prior read timestamp is present.
    public let lastReadAt: Date

    /// The unread counts of the current user.
    public let unreadCount: UnreadCount

    /// Unread channel counts keyed by the backend-provided group identifier.
    public let unreadChannelCountsByGroup: [String: Int]?

    /// The number of unread messages for the channel (`0` when ``softUnread`` is `true`).
    public let unreadMessagesCount: Int

    /// Whether the channel was marked unread without a message (soft unread).
    public let softUnread: Bool

    init(
        user: ChatUser,
        cid: ChannelId,
        createdAt: Date,
        firstUnreadMessageId: MessageId,
        lastReadMessageId: MessageId?,
        lastReadAt: Date,
        unreadCount: UnreadCount,
        unreadChannelCountsByGroup: [String: Int]? = nil,
        unreadMessagesCount: Int,
        softUnread: Bool = false
    ) {
        self.user = user
        self.cid = cid
        self.createdAt = createdAt
        self.firstUnreadMessageId = firstUnreadMessageId
        self.lastReadMessageId = lastReadMessageId
        self.lastReadAt = lastReadAt
        self.unreadCount = unreadCount
        self.unreadChannelCountsByGroup = unreadChannelCountsByGroup
        self.unreadMessagesCount = unreadMessagesCount
        self.softUnread = softUnread
    }
}

/// Triggered when the current user's soft unread flag on a channel is cleared by their own activity or channel truncation.
public final class NotificationSoftUnreadClearedEvent: ChannelSpecificEvent, HasUnreadCount, HasUnreadChannelCountsByGroup {
    /// The current user.
    public let user: ChatUser

    /// The channel identifier whose soft unread flag was cleared.
    public let cid: ChannelId

    /// The unread counts of the current user.
    public let unreadCount: UnreadCount?

    /// Unread channel counts keyed by the backend-provided group identifier.
    public let unreadChannelCountsByGroup: [String: Int]?

    /// The event timestamp.
    public let createdAt: Date

    init(
        user: ChatUser,
        cid: ChannelId,
        unreadCount: UnreadCount?,
        unreadChannelCountsByGroup: [String: Int]? = nil,
        createdAt: Date
    ) {
        self.user = user
        self.cid = cid
        self.unreadCount = unreadCount
        self.unreadChannelCountsByGroup = unreadChannelCountsByGroup
        self.createdAt = createdAt
    }
}

extension NotificationMarkReadEventDTO: EventDTO {
    /// `notification.mark_read` is also sent when all channels are marked as read; only channel reads carry `channel`.
    var isMarkAllRead: Bool { channel == nil }

    func toDomainEvent(session: DatabaseSession) -> Event? {
        guard let user, let userDTO = session.user(id: user.id) else { return nil }
        guard let currentUser = session.currentUser else { return nil }

        if isMarkAllRead {
            return try? NotificationMarkAllReadEvent(
                user: userDTO.asModel(),
                unreadCount: UnreadCount(currentUserDTO: currentUser),
                createdAt: createdAt
            )
        }

        guard let cid else { return nil }

        return try? NotificationMarkReadEvent(
            user: userDTO.asModel(),
            cid: cid,
            unreadCount: UnreadCount(currentUserDTO: currentUser),
            unreadChannelCountsByGroup: currentUser.unreadChannelCountsByGroup,
            lastReadMessageId: lastReadMessageId,
            createdAt: createdAt
        )
    }
}

extension NotificationMarkUnreadEventDTO: EventDTO {
    func toDomainEvent(session: DatabaseSession) -> Event? {
        guard
            let user,
            let userDTO = session.user(id: user.id)
        else { return nil }
        guard let currentUser = session.currentUser else { return nil }

        let isSoftUnread = softUnread ?? false
        if !isSoftUnread {
            guard firstUnreadMessageId != nil, lastReadAt != nil, unreadMessages != nil else {
                return nil
            }
        }

        return try? NotificationMarkUnreadEvent(
            user: userDTO.asModel(),
            cid: cid,
            createdAt: createdAt,
            firstUnreadMessageId: firstUnreadMessageId ?? "",
            lastReadMessageId: lastReadMessageId,
            lastReadAt: lastReadAt ?? createdAt,
            unreadCount: UnreadCount(currentUserDTO: currentUser),
            unreadChannelCountsByGroup: currentUser.unreadChannelCountsByGroup,
            unreadMessagesCount: unreadMessages ?? 0,
            softUnread: isSoftUnread
        )
    }
}

extension NotificationSoftUnreadClearedEventDTO: EventDTO {
    func toDomainEvent(session: DatabaseSession) -> Event? {
        guard let currentUser = session.currentUser else { return nil }
        let userDTO = user.flatMap { session.user(id: $0.id) } ?? currentUser.user

        return try? NotificationSoftUnreadClearedEvent(
            user: userDTO.asModel(),
            cid: cid,
            unreadCount: UnreadCount(currentUserDTO: currentUser),
            unreadChannelCountsByGroup: currentUser.unreadChannelCountsByGroup,
            createdAt: createdAt
        )
    }
}

/// Triggered when current user mutes/unmutes a user.
public final class NotificationMutesUpdatedEvent: Event {
    /// The current user.
    public let currentUser: CurrentChatUser

    /// The event timestamp.
    public let createdAt: Date

    init(currentUser: CurrentChatUser, createdAt: Date) {
        self.currentUser = currentUser
        self.createdAt = createdAt
    }
}

extension NotificationMutesUpdatedEventDTO: EventDTO {
    func toDomainEvent(session: DatabaseSession) -> Event? {
        guard let currentUserDTO = session.currentUser else { return nil }

        return try? NotificationMutesUpdatedEvent(
            currentUser: currentUserDTO.asModel(),
            createdAt: createdAt
        )
    }
}

/// Triggered when the current user is added to the channel member list.
public final class NotificationAddedToChannelEvent: ChannelSpecificEvent, HasUnreadCount {
    /// The identifier of a channel a message is sent to.
    public var cid: ChannelId { channel.cid }

    /// The channel the current user was added to.
    public let channel: ChatChannel

    /// The unread counts of the current user.
    public let unreadCount: UnreadCount?

    /// The membership information of the current user.
    public let member: ChatChannelMember

    /// The event timestamp.
    public let createdAt: Date

    init(
        channel: ChatChannel,
        unreadCount: UnreadCount?,
        member: ChatChannelMember,
        createdAt: Date
    ) {
        self.channel = channel
        self.unreadCount = unreadCount
        self.member = member
        self.createdAt = createdAt
    }
}

extension NotificationAddedToChannelEventDTO: EventDTO {
    func toDomainEvent(session: DatabaseSession) -> Event? {
        guard
            let channelDTO = session.channel(cid: channel.cid),
            let memberUserId = member.memberId,
            let memberDTO = session.member(userId: memberUserId, cid: channel.cid),
            let currentUser = session.currentUser
        else { return nil }

        return try? NotificationAddedToChannelEvent(
            channel: channelDTO.asModel(),
            unreadCount: UnreadCount(currentUserDTO: currentUser),
            member: memberDTO.asModel(),
            createdAt: createdAt
        )
    }
}

/// Triggered when the current user is removed from a channel member list.
public final class NotificationRemovedFromChannelEvent: ChannelSpecificEvent {
    /// The user who removed the current user from channel members.
    public let user: ChatUser

    /// The channel identifier the current user was removed from.
    public let cid: ChannelId

    /// The current user.
    public let member: ChatChannelMember

    /// The event timestamp.
    public let createdAt: Date

    init(user: ChatUser, cid: ChannelId, member: ChatChannelMember, createdAt: Date) {
        self.user = user
        self.cid = cid
        self.member = member
        self.createdAt = createdAt
    }
}

extension NotificationRemovedFromChannelEventDTO: EventDTO {
    func toDomainEvent(session: DatabaseSession) -> Event? {
        guard
            let user,
            let userDTO = session.user(id: user.id),
            let memberUserId = member.memberId,
            let memberDTO = session.member(userId: memberUserId, cid: cid)
        else { return nil }

        return try? NotificationRemovedFromChannelEvent(
            user: userDTO.asModel(),
            cid: cid,
            member: memberDTO.asModel(),
            createdAt: createdAt
        )
    }
}

/// Triggered when current user mutes/unmutes a channel.
public final class NotificationChannelMutesUpdatedEvent: Event {
    /// The current user.
    public let currentUser: CurrentChatUser

    /// The event timestamp.
    public let createdAt: Date

    init(currentUser: CurrentChatUser, createdAt: Date) {
        self.currentUser = currentUser
        self.createdAt = createdAt
    }
}

extension NotificationChannelMutesUpdatedEventDTO: EventDTO {
    func toDomainEvent(session: DatabaseSession) -> Event? {
        guard let currentUserDTO = session.currentUser else { return nil }

        return try? NotificationChannelMutesUpdatedEvent(
            currentUser: currentUserDTO.asModel(),
            createdAt: createdAt
        )
    }
}

/// Triggered when current user is invited to a channel.
public final class NotificationInvitedEvent: MemberEvent, ChannelSpecificEvent {
    /// The inviter.
    public let user: ChatUser

    /// The channel identifier the current user was invited to.
    public let cid: ChannelId

    /// The membership information of the current user.
    public let member: ChatChannelMember

    /// The event timestamp.
    public let createdAt: Date

    init(user: ChatUser, cid: ChannelId, member: ChatChannelMember, createdAt: Date) {
        self.user = user
        self.cid = cid
        self.member = member
        self.createdAt = createdAt
    }
}

extension NotificationInvitedEventDTO: EventDTO {
    func toDomainEvent(session: DatabaseSession) -> Event? {
        guard
            let user,
            let userDTO = session.user(id: user.id),
            let memberUserId = member.memberId,
            let memberDTO = session.member(userId: memberUserId, cid: cid)
        else { return nil }

        return try? NotificationInvitedEvent(
            user: userDTO.asModel(),
            cid: cid,
            member: memberDTO.asModel(),
            createdAt: createdAt
        )
    }
}

/// Triggered when the current user accepts an invite to a channel.
public final class NotificationInviteAcceptedEvent: MemberEvent, ChannelSpecificEvent {
    /// The inviter.
    public let user: ChatUser

    /// The channel identifier the current user has become a member of.
    public var cid: ChannelId { channel.cid }

    /// The channel the current user has become a member of.
    public let channel: ChatChannel

    /// The membership information of the current user.
    public let member: ChatChannelMember

    /// The event timestamp.
    public let createdAt: Date

    init(user: ChatUser, channel: ChatChannel, member: ChatChannelMember, createdAt: Date) {
        self.user = user
        self.channel = channel
        self.member = member
        self.createdAt = createdAt
    }
}

extension NotificationInviteAcceptedEventDTO: EventDTO {
    func toDomainEvent(session: DatabaseSession) -> Event? {
        guard
            let user,
            let userDTO = session.user(id: user.id),
            let channelDTO = session.channel(cid: channel.cid),
            let memberUserId = member.memberId,
            let memberDTO = session.member(userId: memberUserId, cid: channel.cid)
        else { return nil }

        return try? NotificationInviteAcceptedEvent(
            user: userDTO.asModel(),
            channel: channelDTO.asModel(),
            member: memberDTO.asModel(),
            createdAt: createdAt
        )
    }
}

/// Triggered when the current user rejects an invite to a channel.
public final class NotificationInviteRejectedEvent: MemberEvent, ChannelSpecificEvent {
    /// The inviter.
    public let user: ChatUser

    /// The channel identifier the current user has rejected an intivation to.
    public var cid: ChannelId { channel.cid }

    /// The channel the current user has rejected an intivation to.
    public let channel: ChatChannel

    /// The membership information of the current user.
    public let member: ChatChannelMember

    /// The event timestamp.
    public let createdAt: Date

    init(user: ChatUser, channel: ChatChannel, member: ChatChannelMember, createdAt: Date) {
        self.user = user
        self.channel = channel
        self.member = member
        self.createdAt = createdAt
    }
}

extension NotificationInviteRejectedEventDTO: EventDTO {
    func toDomainEvent(session: DatabaseSession) -> Event? {
        guard
            let user,
            let userDTO = session.user(id: user.id),
            let channelDTO = session.channel(cid: channel.cid),
            let memberUserId = member.memberId,
            let memberDTO = session.member(userId: memberUserId, cid: channel.cid)
        else { return nil }

        return try? NotificationInviteRejectedEvent(
            user: userDTO.asModel(),
            channel: channelDTO.asModel(),
            member: memberDTO.asModel(),
            createdAt: createdAt
        )
    }
}

/// Triggered when a channel is deleted, this event is delivered to all channel members
public final class NotificationChannelDeletedEvent: ChannelSpecificEvent, HasUnreadChannelCountsByGroup {
    /// The cid of the deleted channel
    public let cid: ChannelId

    /// The channel that was deleted
    public let channel: ChatChannel

    /// The event timestamp.
    public let createdAt: Date

    /// Unread channel counts keyed by the backend-provided group identifier.
    public let unreadChannelCountsByGroup: [String: Int]?

    init(
        cid: ChannelId,
        channel: ChatChannel,
        createdAt: Date,
        unreadChannelCountsByGroup: [String: Int]? = nil
    ) {
        self.cid = cid
        self.channel = channel
        self.createdAt = createdAt
        self.unreadChannelCountsByGroup = unreadChannelCountsByGroup
    }
}

extension NotificationChannelDeletedEventDTO: EventDTO {
    func toDomainEvent(session: DatabaseSession) -> Event? {
        guard let channelDTO = session.channel(cid: channel.cid) else { return nil }
        return try? NotificationChannelDeletedEvent(
            cid: cid,
            channel: channelDTO.asModel(),
            createdAt: createdAt,
            unreadChannelCountsByGroup: session.currentUser?.unreadChannelCountsByGroup
        )
    }
}

/// Triggered when a channel is partially updated. Only channel members who aren't watching the channel
/// receive it; watching members receive ``ChannelUpdatedEvent`` instead.
public final class NotificationChannelPartialUpdatedEvent: ChannelSpecificEvent {
    /// The cid of the updated channel.
    public let cid: ChannelId

    /// The event timestamp.
    public let createdAt: Date

    let group: String?
    let hasMembership: Bool
    let queryTimestamp: Date

    init(cid: ChannelId, group: String?, hasMembership: Bool, queryTimestamp: Date, createdAt: Date) {
        self.cid = cid
        self.group = group
        self.hasMembership = hasMembership
        self.queryTimestamp = queryTimestamp
        self.createdAt = createdAt
    }
}

extension NotificationChannelPartialUpdatedEventDTO: EventDTO {
    func toDomainEvent(session: DatabaseSession) -> Event? {
        NotificationChannelPartialUpdatedEvent(
            cid: channel.cid,
            group: channel.group,
            hasMembership: session.channel(cid: channel.cid)?.membership != nil,
            queryTimestamp: GroupedChannelKey.queryTimestamp(createdAt: channel.createdAt, lastMessageAt: channel.lastMessageAt, touchedAt: channel.touchedAt),
            createdAt: createdAt
        )
    }
}
