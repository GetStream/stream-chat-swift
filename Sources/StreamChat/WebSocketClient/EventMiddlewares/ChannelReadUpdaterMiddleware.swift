//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// A middleware which updates a channel's read events as websocket events arrive.
struct ChannelReadUpdaterMiddleware: EventMiddleware {
    private var newProcessedMessageIds: () -> Set<MessageId>

    init(newProcessedMessageIds: @escaping () -> Set<MessageId>) {
        self.newProcessedMessageIds = newProcessedMessageIds
    }

    func handle(event: Event, session: DatabaseSession) -> Event? {
        switch event {
        case let event as MessageNewEventDTO:
            incrementUnreadCountIfNeeded(
                for: event.cid,
                message: event.message,
                session: session
            )

        case let event as NotificationNewMessageEventDTO:
            incrementUnreadCountIfNeeded(
                for: event.channel.cid,
                message: event.message,
                session: session
            )

        case let event as MessageDeletedEventDTO:
            decrementUnreadCountIfNeeded(
                event: event,
                session: session
            )

        case let event as MessageReadEventDTO:
            if event.thread != nil {
                break
            }
            guard let userId = event.user?.id else { break }
            resetChannelRead(
                for: event.cid,
                userId: userId,
                lastReadAt: event.createdAt,
                session: session
            )

        case let event as NotificationMarkReadEventDTO:
            guard let userId = event.user?.id else { break }
            if event.isMarkAllRead {
                session.loadChannelReads(for: userId).forEach { read in
                    read.lastReadAt = event.createdAt.bridgeDate
                    read.unreadMessageCount = 0
                    read.softUnread = false
                }
                break
            }
            if event.thread != nil {
                break
            }
            guard let cid = event.cid else { break }
            resetChannelRead(
                for: cid,
                userId: userId,
                lastReadAt: event.createdAt,
                session: session
            )
            updateLastReadMessage(
                for: cid,
                userId: userId,
                lastReadMessageId: event.lastReadMessageId,
                lastReadAt: event.createdAt,
                session: session
            )

        case let event as NotificationMarkUnreadEventDTO:
            guard let userId = event.user?.id else { break }
            if event.softUnread == true {
                session.markChannelAsUnread(
                    for: event.cid,
                    userId: userId,
                    from: .init(),
                    lastReadMessageId: nil,
                    lastReadAt: event.lastReadAt ?? event.createdAt,
                    unreadMessagesCount: 0
                )
                break
            }
            guard
                let firstUnreadMessageId = event.firstUnreadMessageId,
                let lastReadAt = event.lastReadAt,
                let unreadMessages = event.unreadMessages
            else { break }
            markChannelAsUnread(
                for: event.cid,
                userId: userId,
                from: firstUnreadMessageId,
                lastReadMessageId: event.lastReadMessageId,
                lastReadAt: lastReadAt,
                unreadMessages: unreadMessages,
                session: session
            )

        case let event as NotificationSoftUnreadClearedEventDTO:
            guard let userId = event.user?.id ?? session.currentUser?.user.id,
                  let read = session.loadChannelRead(cid: event.cid, userId: userId)
            else { break }
            let wasUnread = ChannelListQueryDTO.hasUnread(of: read.channel, currentUserId: userId)
            read.softUnread = false
            if userId == session.currentUser?.user.id {
                session.updateFilteredGroupUnreadChannelCountsForUnreadTransition(of: read.channel, wasUnread: wasUnread)
            }

        case let event as ReactionNewEventDTO:
            clearSoftUnreadIfCurrentUser(userId: event.user?.id, cid: event.cid, session: session)

        case let event as ReactionUpdatedEventDTO:
            clearSoftUnreadIfCurrentUser(userId: event.user?.id, cid: event.cid, session: session)

        case let event as ChannelUpdatedEventDTO:
            adjustUnreadChannelCountsForGroupChange(cid: event.channel.cid, newGroup: event.channel.group, session: session)

        case let event as NotificationChannelPartialUpdatedEventDTO:
            adjustUnreadChannelCountsForGroupChange(cid: event.channel.cid, newGroup: event.channel.group, session: session)

        default:
            break
        }

        return event
    }

    private func clearSoftUnreadIfCurrentUser(
        userId: UserId?,
        cid: ChannelId,
        session: DatabaseSession
    ) {
        guard let currentUser = session.currentUser,
              userId == currentUser.user.id,
              let read = session.loadChannelRead(cid: cid, userId: currentUser.user.id)
        else { return }
        let wasUnread = ChannelListQueryDTO.hasUnread(of: read.channel, currentUserId: currentUser.user.id)
        read.softUnread = false
        session.updateFilteredGroupUnreadChannelCountsForUnreadTransition(of: read.channel, wasUnread: wasUnread)
    }

    /// Adjusts the current user's per-group unread-channel counts when a `ChannelUpdatedEvent`
    /// moves a channel between groups.
    ///
    /// Earlier middlewares in the chain (`EventDataProcessorMiddleware`) have already overwritten
    /// `channelDTO.extraData` with the new payload, so the old group can no longer be read off the
    /// channel directly. We recover it from `channelDTO.queries` — `ChannelListLinker` re-links
    /// the channel into the new group's query *after* the middleware chain finishes, so at this
    /// point the channel is still linked to whichever grouped query represented its previous group.
    ///
    /// The `"all"` bucket is intentionally skipped on both sides — its count is driven by the
    /// server's `unread_channels` field, not by per-channel deltas.
    ///
    /// Channel updated events are not carrying unread group counts.
    private func adjustUnreadChannelCountsForGroupChange(
        cid: ChannelId,
        newGroup: String?,
        session: DatabaseSession
    ) {
        guard let channelDTO = session.channel(cid: cid) else { return }
        guard let knownGroupKeys = session.currentUser?.unreadChannelCountsByGroup?.keys,
              !knownGroupKeys.isEmpty else { return }

        let groupedFilterHashes = channelDTO.queries
            .map(\.filterHash)
            .filter { knownGroupKeys.contains($0) }
        guard !groupedFilterHashes.isEmpty else { return }

        let oldGroup = groupedFilterHashes.first { $0 != GroupedChannelKey.all }

        guard oldGroup != newGroup else { return }
        let isChannelUnread = channelDTO.hasUnreadSorting > 0
            || (session.currentUser.map { ChannelListQueryDTO.hasUnread(of: channelDTO, currentUserId: $0.user.id) } ?? false)
        guard isChannelUnread else { return }

        if let oldGroup, oldGroup != GroupedChannelKey.all {
            session.adjustUnreadChannelCount(forGroup: oldGroup, by: -1)
        }
        if let newGroup, newGroup != GroupedChannelKey.all {
            session.adjustUnreadChannelCount(forGroup: newGroup, by: 1)
        }
    }

    private func resetChannelRead(
        for cid: ChannelId,
        userId: UserId,
        lastReadAt: Date,
        session: DatabaseSession
    ) {
        session.markChannelAsRead(cid: cid, userId: userId, at: lastReadAt)
    }

    private func updateLastReadMessage(
        for cid: ChannelId,
        userId: UserId,
        lastReadMessageId: MessageId?,
        lastReadAt: Date,
        session: DatabaseSession
    ) {
        guard let read = session.loadChannelRead(cid: cid, userId: userId) else { return }
        read.lastReadMessageId = lastReadMessageId
    }

    private func markChannelAsUnread(
        for cid: ChannelId,
        userId: UserId,
        from messageId: MessageId,
        lastReadMessageId: MessageId?,
        lastReadAt: Date,
        unreadMessages: Int,
        session: DatabaseSession
    ) {
        session.markChannelAsUnread(
            for: cid,
            userId: userId,
            from: .init(messageId: messageId),
            lastReadMessageId: lastReadMessageId,
            lastReadAt: lastReadAt,
            unreadMessagesCount: unreadMessages
        )
    }

    private func incrementUnreadCountIfNeeded(
        for cid: ChannelId,
        message: MessageResponse,
        session: DatabaseSession
    ) {
        guard let currentUser = session.currentUser else {
            return log.error("Current user is missing", subsystems: .webSocket)
        }

        // If the message exists in the database before processing the current batch of events, it means it was
        // already processed and we don't have to increase the unread count
        guard newProcessedMessageIds().contains(message.id) else {
            return log.debug("Not incrementing count for \(message.id) as this message has already been processed")
        }

        guard let channelRead = session.loadOrCreateChannelRead(cid: cid, userId: currentUser.user.id) else {
            return log.error("Channel read is missing", subsystems: .webSocket)
        }

        channelRead.softUnreadClearedInCurrentTransaction = false

        if message.user.id == currentUser.user.id {
            let wasUnread = ChannelListQueryDTO.hasUnread(of: channelRead.channel, currentUserId: currentUser.user.id)
            channelRead.softUnread = false
            session.updateFilteredGroupUnreadChannelCountsForUnreadTransition(of: channelRead.channel, wasUnread: wasUnread)
        }

        if let skipReason = unreadCountUpdateSkippingReason(
            currentUser: currentUser,
            channelRead: channelRead,
            message: message
        ) {
            return log.debug(
                "Message \(message.id) does not increment unread counts for channel \(cid): \(skipReason)",
                subsystems: .webSocket
            )
        }

        log.debug(
            "Message \(message.id) increments unread counts for channel \(cid)",
            subsystems: .webSocket
        )

        channelRead.unreadMessageCount += 1
        clearSoftUnread(on: channelRead)
    }

    private func clearSoftUnread(on channelRead: ChannelReadDTO) {
        guard channelRead.softUnread else { return }
        channelRead.softUnreadClearedInCurrentTransaction = true
        channelRead.softUnread = false
    }

    private func decrementUnreadCountIfNeeded(
        event: MessageDeletedEventDTO,
        session: DatabaseSession
    ) {
        guard let currentUser = session.currentUser else {
            return log.error("Current user is missing", subsystems: .webSocket)
        }

        guard let channelRead = session.loadOrCreateChannelRead(cid: event.cid, userId: currentUser.user.id) else {
            return log.error("Channel read is missing", subsystems: .webSocket)
        }

        if let skipReason = !(event.hardDelete ?? false)
            ? .messageIsSoftDeleted
            : unreadCountUpdateSkippingReason(
                currentUser: currentUser,
                channelRead: channelRead,
                message: event.message
            ) {
            return log.debug(
                "Message \(event.message.id) does not decrement unread coutns for \(event.message.user.id): \(skipReason)",
                subsystems: .webSocket
            )
        }

        log.debug(
            "Message \(event.message.id) decrements unread counts for channel \(event.cid)",
            subsystems: .webSocket
        )

        channelRead.unreadMessageCount = max(0, channelRead.unreadMessageCount - 1)
    }

    private func unreadCountUpdateSkippingReason(
        currentUser: CurrentUserDTO,
        channelRead: ChannelReadDTO,
        message: MessageResponse
    ) -> UnreadSkippingReason? {
        if let mute = channelRead.channel.mute {
            guard let expiredDate = mute.expiresAt, expiredDate.bridgeDate <= Date() else {
                return .channelIsMuted
            }
        }

        if message.user.id == currentUser.user.id {
            return .messageIsOwn
        }

        if currentUser.mutedUsers.contains(where: { message.user.id == $0.id }) {
            return .authorIsMuted
        }

        if message.silent {
            return .messageIsSilent
        }

        if message.parentId != nil && message.showInChannel != true {
            return .messageIsThreadReply
        }

        if message.shadowed == true {
            return .messageIsShadowed
        }

        if message.createdAt <= channelRead.lastReadAt.bridgeDate {
            return .messageIsSeen
        }

        return nil
    }
}

private enum UnreadSkippingReason: CustomStringConvertible {
    case channelIsMuted
    case authorIsMuted
    case messageIsOwn
    case messageIsSilent
    case messageIsThreadReply
    case messageIsShadowed
    case messageIsSeen
    case messageIsSoftDeleted

    var description: String {
        switch self {
        case .channelIsMuted:
            return "Channel is muted"
        case .messageIsOwn:
            return "Own messages do not affect unread counts"
        case .authorIsMuted:
            return "Message author is muted"
        case .messageIsSilent:
            return "Silent messages do not affect unread counts"
        case .messageIsThreadReply:
            return "Thread replies do not affect unread counts"
        case .messageIsShadowed:
            return "Shadowed messages do not affect unread counts"
        case .messageIsSeen:
            return "Seen messages do not affect unread counts"
        case .messageIsSoftDeleted:
            return "Soft-deleted messages do not affect unread counts"
        }
    }
}
