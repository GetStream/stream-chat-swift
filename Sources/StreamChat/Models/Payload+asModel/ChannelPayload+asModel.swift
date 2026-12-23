//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

extension ChannelPayload {
    /// Converts the ChannelPayload to a ChatChannel model
    /// - Returns: A ChatChannel instance
    func asModel(
        currentUserId: UserId?,
        currentlyTypingUsers: Set<ChatUser>?,
        typingUsers: Set<TypingUser>?,
        unreadCount: ChannelUnreadCount?
    ) -> ChatChannel {
        let reads = read?.map { $0.asModel() } ?? []
        let latestMessages = messages.compactMap {
            $0.asModel(cid: channel.cid, currentUserId: currentUserId, channelReads: reads)
        }
        let resolvedUnreadCount = unreadCount ?? .noUnread
        let currentUserRead = reads.first { $0.user.id == currentUserId }
        let isSoftUnread = resolvedUnreadCount.messages == 0 && (currentUserRead?.softUnread ?? false)
        return channel.asModel(
            members: members,
            membership: membership,
            isHidden: hidden ?? false,
            typingUsers: typingUsers ?? currentlyTypingUsers?.asTypingUsers ?? [],
            watchers: watchers?.map { $0.asModel() } ?? [],
            unreadCount: resolvedUnreadCount,
            isSoftUnread: isSoftUnread,
            watcherCount: watcherCount ?? 0,
            reads: reads,
            latestMessages: latestMessages,
            pinnedMessages: pinnedMessages.compactMap {
                $0.asModel(cid: channel.cid, currentUserId: currentUserId, channelReads: reads)
            },
            pendingMessages: (pendingMessages?.compactMap(\.message) ?? []).compactMap {
                $0.asModel(cid: channel.cid, currentUserId: currentUserId, channelReads: reads)
            },
            pushPreference: pushPreferences
        )
    }
}

extension ChannelDetailPayload {
    // Converts a channel that is not part of a channel state, such as the channel of a search result.
    func asModel() -> ChatChannel {
        asModel(
            members: members ?? [],
            membership: nil,
            isHidden: hidden ?? false,
            typingUsers: [],
            watchers: [],
            unreadCount: .noUnread,
            watcherCount: 0,
            reads: [],
            latestMessages: [],
            pinnedMessages: [],
            pendingMessages: [],
            pushPreference: nil
        )
    }

    func asModel(
        members: [MemberPayload],
        membership: MemberPayload?,
        isHidden: Bool,
        typingUsers: Set<TypingUser>,
        watchers: [ChatUser],
        unreadCount: ChannelUnreadCount,
        isSoftUnread: Bool = false,
        watcherCount: Int,
        reads: [ChatChannelRead],
        latestMessages: [ChatMessage],
        pinnedMessages: [ChatMessage],
        pendingMessages: [ChatMessage],
        pushPreference: PushPreference?
    ) -> ChatChannel {
        ChatChannel(
            cid: cid,
            name: name,
            imageURL: imageURL,
            lastMessageAt: lastMessageAt,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deletedAt: deletedAt,
            truncatedAt: truncatedAt,
            truncatedBy: truncatedBy?.asModel(),
            isHidden: isHidden,
            createdBy: createdBy?.asModel(),
            config: config,
            filterTags: Set(filterTags ?? []),
            ownCapabilities: Set(ownCapabilities ?? []),
            isFrozen: frozen,
            isDisabled: disabled,
            isBlocked: blocked ?? false,
            lastActiveMembers: members.compactMap { $0.asModel(channelId: cid) },
            membership: membership?.asModel(channelId: cid),
            typingUsers: typingUsers,
            lastActiveWatchers: watchers,
            team: team,
            isAutoTranslationEnabled: autoTranslationEnabled ?? false,
            autoTranslationLanguages: TranslationLanguage.languages(fromCommaSeparated: autoTranslationLanguage),
            unreadCount: unreadCount,
            isSoftUnread: isSoftUnread,
            watcherCount: watcherCount,
            memberCount: memberCount ?? 0,
            activeMemberCount: activeMemberCount,
            messageCount: messageCount,
            reads: reads,
            cooldownDuration: cooldown ?? 0,
            extraData: extraData,
            latestMessages: latestMessages,
            lastMessageFromCurrentUser: latestMessages.first { $0.isSentByCurrentUser },
            pinnedMessages: pinnedMessages,
            pendingMessages: pendingMessages,
            muteDetails: nil,
            draftMessage: nil,
            activeLiveLocations: [],
            pushPreference: pushPreference
        )
    }
}

extension MemberPayload {
    /// Converts the MemberPayload to a ChatChannelMember model
    /// - Parameter channelId: The channel ID the member belongs to
    /// - Returns: A ChatChannelMember instance, or nil if user is missing
    func asModel(channelId: ChannelId) -> ChatChannelMember? {
        guard let userPayload = user else { return nil }
        let user = userPayload.asModel()

        return ChatChannelMember(
            id: user.id,
            name: user.name,
            imageURL: user.imageURL,
            isOnline: user.isOnline,
            isBanned: user.isBanned,
            isFlaggedByCurrentUser: user.isFlaggedByCurrentUser,
            userRole: user.userRole,
            teamsRole: user.teamsRole,
            userCreatedAt: user.userCreatedAt,
            userUpdatedAt: user.userUpdatedAt,
            deactivatedAt: user.userDeactivatedAt,
            lastActiveAt: user.lastActiveAt,
            teams: user.teams,
            language: user.language,
            extraData: user.extraData,
            memberRole: MemberRole(rawChannelValue: channelRole),
            memberStatus: status.map(MemberStatus.init(rawValue:)),
            memberCreatedAt: createdAt,
            memberUpdatedAt: updatedAt,
            memberDeletedAt: deletedAt,
            isInvited: invited ?? false,
            inviteAcceptedAt: inviteAcceptedAt,
            inviteRejectedAt: inviteRejectedAt,
            archivedAt: archivedAt,
            pinnedAt: pinnedAt,
            isBannedFromChannel: banned,
            banExpiresAt: banExpires,
            isShadowBannedFromChannel: shadowBanned,
            notificationsMuted: notificationsMuted,
            avgResponseTime: user.avgResponseTime,
            memberExtraData: custom
        )
    }
}

extension ChannelReadPayload {
    /// Converts the ChannelReadPayload to a ChatChannelRead model
    /// - Returns: A ChatChannelRead instance
    func asModel() -> ChatChannelRead {
        ChatChannelRead(
            lastReadAt: lastRead,
            lastReadMessageId: lastReadMessageId,
            unreadMessagesCount: unreadMessages,
            softUnread: unreadMessages == 0 && (softUnread ?? false),
            user: user.asModel(),
            lastDeliveredAt: lastDeliveredAt,
            lastDeliveredMessageId: lastDeliveredMessageId
        )
    }
}
