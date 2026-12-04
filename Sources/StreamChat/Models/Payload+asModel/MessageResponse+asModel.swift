//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

extension MessageResponse {
    /// Converts the MessageResponse to a ChatMessage model.
    /// - Parameters:
    ///   - cid: The channel ID the message belongs to.
    ///   - currentUserId: The current user's ID for determining sent status.
    ///   - channelReads: Channel reads for determining readBy status.
    /// - Returns: A ChatMessage instance.
    func asModel(
        cid: ChannelId,
        currentUserId: UserId?,
        channelReads: [ChatChannelRead]
    ) -> ChatMessage {
        let author = user.asModel()
        let mentionedUsers = Set(mentionedUsers.compactMap { $0.asModel() })
        let mentionedChannelMembers = (mentionedChannelMembers ?? [:]).mapValues { $0.asModel() }
        let threadParticipants = (threadParticipants ?? []).compactMap { $0.asModel() }

        let quotedMessage = quotedMessage?.asModel(
            cid: cid,
            currentUserId: currentUserId,
            channelReads: channelReads
        )

        let latestReactions = Set(latestReactions.compactMap { $0.asModel(messageId: id) })

        let currentUserReactions: Set<ChatMessageReaction>
        if ownReactions.isEmpty {
            currentUserReactions = latestReactions.filter { $0.author.id == currentUserId }
        } else {
            currentUserReactions = Set(ownReactions.compactMap { $0.asModel(messageId: id) })
        }

        let attachments: [AnyChatMessageAttachment] = attachments
            .enumerated()
            .compactMap { offset, attachmentPayload in
                guard let payloadData = try? JSONEncoder.stream.encode(attachmentPayload.payload) else {
                    log.error("Failed to encode attachment payload at index \(offset) for message \(id)")
                    return nil
                }
                return AnyChatMessageAttachment(
                    id: .init(cid: cid, messageId: id, index: offset),
                    type: attachmentPayload.attachmentType,
                    payload: payloadData,
                    downloadingState: nil,
                    uploadingState: nil
                )
            }

        let createdAtInterval = createdAt.timeIntervalSince1970
        let messageUserId = user.id
        let readBy = channelReads.filter { read in
            read.user.id != messageUserId && read.lastReadAt.timeIntervalSince1970 >= createdAtInterval
        }
        
        return ChatMessage(
            id: id,
            cid: cid,
            text: text.trimmingCharacters(in: .whitespacesAndNewlines),
            type: MessageType(rawValue: type) ?? .regular,
            command: command,
            createdAt: createdAt,
            locallyCreatedAt: nil,
            updatedAt: updatedAt,
            deletedAt: deletedAt,
            arguments: args,
            parentMessageId: parentId,
            showReplyInChannel: showInChannel ?? false,
            replyCount: replyCount,
            extraData: custom,
            quotedMessage: quotedMessage,
            isBounced: moderation?.action == MessageModerationAction.bounce.rawValue,
            isSilent: silent,
            isShadowed: shadowed,
            deletedForMe: deletedForMe ?? false,
            reactionScores: reactionScores.mapKeys(MessageReactionType.init(rawValue:)),
            reactionCounts: reactionCounts.mapKeys(MessageReactionType.init(rawValue:)),
            reactionGroups: (reactionGroups ?? [:]).reduce(into: [:]) { acc, element in
                guard let group = element.value else { return }
                let type = MessageReactionType(rawValue: element.key)
                acc[type] = ChatMessageReactionGroup(
                    type: type,
                    sumScores: group.sumScores,
                    count: group.count,
                    firstReactionAt: group.firstReactionAt,
                    lastReactionAt: group.lastReactionAt
                )
            },
            author: author,
            mentionedUsers: mentionedUsers,
            mentionedChannelMembers: mentionedChannelMembers,
            mentionedHere: mentionedHere,
            mentionedChannel: mentionedChannel,
            mentionedGroups: Set(mentionedGroups ?? []),
            mentionedRoles: mentionedRoles ?? [],
            threadParticipants: threadParticipants,
            attachments: attachments,
            latestReplies: [],
            localState: nil,
            isFlaggedByCurrentUser: false,
            latestReactions: latestReactions,
            currentUserReactions: currentUserReactions,
            isSentByCurrentUser: user.id == currentUserId,
            pinDetails: pinned ? MessagePinDetails(
                pinnedAt: pinnedAt ?? createdAt,
                pinnedBy: pinnedBy?.asModel() ?? author,
                expiresAt: pinExpires
            ) : nil,
            translations: translations?.mapKeys { TranslationLanguage(languageCode: $0) },
            originalLanguage: originalLanguage.flatMap { TranslationLanguage(languageCode: $0) },
            moderationDetails: moderation.map { .init(
                originalText: $0.originalText,
                action: .init(rawValue: $0.action),
                blocklistsMatched: $0.blocklistsMatched,
                textHarms: $0.textHarms,
                imageHarms: $0.imageHarms,
                semanticFilterMatched: $0.semanticFilterMatched,
                platformCircumvented: $0.platformCircumvented ?? false
            ) },
            readBy: Set(readBy.map(\.user)),
            poll: nil,
            textUpdatedAt: messageTextUpdatedAt,
            draftReply: nil,
            reminder: reminder.map {
                .init(
                    remindAt: $0.remindAt,
                    createdAt: $0.createdAt,
                    updatedAt: $0.updatedAt
                )
            },
            sharedLocation: sharedLocation.map {
                .init(
                    messageId: $0.messageId,
                    channelId: cid,
                    userId: $0.userId,
                    createdByDeviceId: $0.createdByDeviceId,
                    latitude: $0.latitude,
                    longitude: $0.longitude,
                    updatedAt: $0.updatedAt,
                    createdAt: $0.createdAt,
                    endAt: $0.endAt
                )
            },
            member: member.map {
                ChatMemberInfo(
                    channelRole: MemberRole(rawChannelValue: $0.channelRole),
                    notificationsMuted: $0.notificationsMuted,
                    extraData: $0.custom ?? [:]
                )
            },
            markGroups: (markGroups ?? [:]).reduce(into: [:]) { groups, group in
                let type = MessageMarkType(rawValue: group.key)
                groups[type] = group.value?.asModel(type: type, messageId: id)
            },
            currentUserMarks: (ownMarks ?? []).compactMap { mark in
                currentUserId.map { mark.asModel(messageId: id, userId: $0) }
            }
        )
    }
}

extension MessageReactionPayload {
    /// Converts the MessageReactionPayload to a ChatMessageReaction model.
    /// - Returns: A ChatMessageReaction instance.
    func asModel(messageId: MessageId) -> ChatMessageReaction {
        ChatMessageReaction(
            id: [user.id, messageId, type.rawValue].joined(separator: "/"),
            type: type,
            score: score,
            createdAt: createdAt,
            updatedAt: updatedAt,
            author: user.asModel(),
            extraData: extraData
        )
    }
}

extension MemberInfoPayload {
    func asModel() -> ChatMemberInfo {
        ChatMemberInfo(
            channelRole: MemberRole(rawChannelValue: channelRole),
            notificationsMuted: notificationsMuted,
            extraData: custom ?? [:]
        )
    }
}
