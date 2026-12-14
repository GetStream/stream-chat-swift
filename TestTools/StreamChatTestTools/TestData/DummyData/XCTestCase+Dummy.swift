//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
import XCTest

extension XCTestCase {
    static let channelCreatedDate = Date.unique
    static let channelUpdateDate = Date.unique
    /// Newer than `Date()` and any `Date.unique`, for payloads that must be applied on top of an already saved channel.
    static let channelLaterUpdateDate = Date(timeIntervalSince1970: 2_000_000_000)

    // MARK: - Dummy data with extra data

    var dummyCurrentUser: UserPayload {
        .dummy(userId: "dummyCurrentUser", imageUrl: nil, role: .user, teams: [])
    }

    var dummyCurrentUserPayload: CurrentUserPayload {
        CurrentUserPayload(
            id: "dummyCurrentUser",
            name: .unique,
            imageURL: nil,
            role: .user,
            teamsRole: nil,
            createdAt: .unique,
            updatedAt: .unique,
            deactivatedAt: nil,
            lastActiveAt: .unique,
            isOnline: true,
            isInvisible: false,
            isBanned: false,
            language: nil,
            extraData: [:],
            pushPreference: nil
        )
    }

    var dummyUser: UserPayload {
        dummyUser(id: .unique)
    }

    func dummyUser(id: String) -> UserPayload {
        .dummy(userId: id, role: .user, teams: [], isBanned: true)
    }

    func dummyMessagePayload(
        id: MessageId = .unique,
        cid: ChannelId = .unique,
        createdAt: Date = XCTestCase.channelCreatedDate.addingTimeInterval(.random(in: 60...900_000))
    ) -> MessagePayload {
        MessagePayload(
            id: id,
            cid: cid,
            type: .regular,
            user: dummyUser,
            createdAt: createdAt,
            updatedAt: .unique,
            deletedAt: nil,
            text: .unique,
            command: nil,
            args: nil,
            parentId: nil,
            showReplyInChannel: false,
            mentionedUsers: [dummyCurrentUser],
            replyCount: 0,
            extraData: [:],
            reactionScores: ["like": 1],
            reactionCounts: ["like": 1],
            isSilent: false,
            isShadowed: false,
            attachments: []
        )
    }

    func dummyPinnedMessagePayload(
        createdAt: Date = XCTestCase.channelCreatedDate.addingTimeInterval(.random(in: 50...99))
    ) -> MessagePayload {
        MessagePayload(
            id: .unique,
            type: .regular,
            user: dummyUser,
            // createAt should be lower than dummyMessage, so it does not come first in `latestMessages`
            createdAt: createdAt,
            updatedAt: .unique,
            deletedAt: nil,
            text: .unique,
            command: nil,
            args: nil,
            parentId: nil,
            showReplyInChannel: false,
            mentionedUsers: [dummyCurrentUser],
            replyCount: 0,
            extraData: [:],
            reactionScores: ["like": 1],
            reactionCounts: ["like": 1],
            isSilent: false,
            isShadowed: false,
            attachments: [],
            pinned: true,
            pinnedBy: dummyUser,
            pinnedAt: .unique,
            pinExpires: .unique
        )
    }

    var dummyChannelRead: ChannelReadPayload {
        ChannelReadPayload(user: dummyCurrentUser, lastReadAt: Date(timeIntervalSince1970: 1), lastReadMessageId: .unique, unreadMessagesCount: 10, lastDeliveredAt: nil, lastDeliveredMessageId: nil)
    }

    func dummyPayload(
        with channelId: ChannelId,
        name: String = .unique,
        numberOfMessages: Int = 1,
        members: [MemberPayload] = [.unique],
        watchers: [UserPayload]? = nil,
        includeMembership: Bool = true,
        messages: [MessagePayload]? = nil,
        pendingMessages: [MessagePayload]? = nil,
        pinnedMessages: [MessagePayload] = [],
        channelConfig: ChannelConfig = .init(
            reactionsEnabled: true,
            typingEventsEnabled: true,
            readEventsEnabled: true,
            connectEventsEnabled: true,
            uploadsEnabled: true,
            repliesEnabled: true,
            quotesEnabled: true,
            searchEnabled: true,
            mutesEnabled: true,
            urlEnrichmentEnabled: true,
            messageRemindersEnabled: true,
            scheduledMessagesMaxPerChannel: 10,
            scheduledMessagesMaxPerUser: 100,
            scheduledMessagesMaxLeadTime: 2_592_000,
            scheduledMessagesMinLeadTime: 60,
            markTypes: [.played],
            messageRetention: "1000",
            maxMessageLength: 100,
            commands: [
                .init(
                    name: "test",
                    description: "test commant",
                    set: "test",
                    args: "test"
                )
            ],
            createdAt: XCTestCase.channelCreatedDate,
            updatedAt: .unique
        ),
        filterTags: [String]? = nil,
        ownCapabilities: [String] = [],
        channelExtraData: [String: RawJSON] = [:],
        createdAt: Date = XCTestCase.channelCreatedDate,
        updatedAt: Date = .unique,
        blocked: Bool? = false,
        hidden: Bool? = nil,
        truncatedAt: Date? = nil,
        cooldownDuration: Int? = nil,
        channelReads: [ChannelReadPayload]? = nil,
        pushPreference: PushPreference? = nil
    ) -> ChannelPayload {
        var payloadMessages: [MessagePayload] = []
        if let messages = messages {
            payloadMessages = messages
        } else {
            for _ in 0..<numberOfMessages {
                payloadMessages += [dummyMessagePayload(cid: channelId)]
            }
        }

        let lastMessageAt: Date? = payloadMessages.map(\.createdAt).max()

        let payload: ChannelPayload =
            .init(
                channel: .init(
                    cid: channelId,
                    name: name,
                    imageURL: .unique(),
                    extraData: channelExtraData,
                    lastMessageAt: lastMessageAt,
                    createdAt: createdAt,
                    deletedAt: nil,
                    updatedAt: updatedAt,
                    truncatedAt: truncatedAt,
                    createdBy: dummyUser,
                    config: channelConfig,
                    filterTags: filterTags,
                    ownCapabilities: ownCapabilities,
                    isDisabled: false,
                    isFrozen: true,
                    isBlocked: blocked,
                    isHidden: hidden,
                    members: members,
                    memberCount: 100,
                    messageCount: 100,
                    team: .unique,
                    cooldownDuration: cooldownDuration ?? .random(in: 0...120)
                ),
                watcherCount: watchers?.count ?? 1,
                watchers: watchers ?? [dummyUser],
                members: members,
                membership: includeMembership ? members.first : nil,
                messages: payloadMessages,
                pendingMessages: pendingMessages,
                pinnedMessages: pinnedMessages,
                channelReads: channelReads ?? [dummyChannelRead],
                isHidden: false,
                draft: nil,
                activeLiveLocations: [],
                pushPreference: pushPreference
            )

        return payload
    }

    var dummyMessageWithNoExtraData: MessagePayload {
        MessagePayload(
            id: .unique,
            type: .regular,
            user: dummyUser,
            createdAt: .unique,
            updatedAt: .unique,
            deletedAt: nil,
            text: .unique,
            command: nil,
            args: nil,
            parentId: nil,
            showReplyInChannel: false,
            mentionedUsers: [],
            replyCount: 0,
            extraData: [:],
            reactionScores: [:],
            reactionCounts: [:],
            isSilent: false,
            isShadowed: false,
            attachments: []
        )
    }

    var dummyChannelReadWithNoExtraData: ChannelReadPayload {
        ChannelReadPayload(user: dummyUser, lastReadAt: .unique, lastReadMessageId: .unique, unreadMessagesCount: .random(in: 0...10), lastDeliveredAt: nil, lastDeliveredMessageId: nil)
    }

    func dummyPayloadWithNoExtraData(with channelId: ChannelId) -> ChannelPayload {
        let member: MemberPayload =
            .init(
                user: .dummy(userId: .unique, imageUrl: nil, teams: [], isBanned: true),
                userId: .unique,
                role: .member,
                createdAt: .unique,
                updatedAt: .unique
            )

        let payload: ChannelPayload =
            .init(
                channel: .init(
                    cid: channelId,
                    name: .unique,
                    imageURL: .unique(),
                    extraData: [:],
                    lastMessageAt: .unique,
                    createdAt: .unique,
                    deletedAt: .unique,
                    updatedAt: .unique,
                    truncatedAt: nil,
                    createdBy: dummyUser,
                    config: .init(
                        reactionsEnabled: true,
                        typingEventsEnabled: true,
                        readEventsEnabled: true,
                        connectEventsEnabled: true,
                        uploadsEnabled: true,
                        repliesEnabled: true,
                        quotesEnabled: true,
                        searchEnabled: true,
                        mutesEnabled: true,
                        urlEnrichmentEnabled: true,
                        messageRetention: "1000",
                        maxMessageLength: 100,
                        commands: [
                            .init(
                                name: "test",
                                description: "test commant",
                                set: "test",
                                args: "test"
                            )
                        ],
                        createdAt: XCTestCase.channelCreatedDate,
                        updatedAt: .unique
                    ),
                    filterTags: nil,
                    ownCapabilities: [],
                    isDisabled: false,
                    isFrozen: true,
                    isBlocked: false,
                    isHidden: nil,
                    members: nil,
                    memberCount: 100,
                    messageCount: 100,
                    team: .unique,
                    cooldownDuration: .random(in: 0...120)
                ),
                watcherCount: 10,
                watchers: [dummyUser],
                members: [member],
                membership: member,
                messages: [dummyMessageWithNoExtraData],
                pendingMessages: nil,
                pinnedMessages: [dummyMessageWithNoExtraData],
                channelReads: [dummyChannelReadWithNoExtraData],
                isHidden: nil,
                draft: nil,
                activeLiveLocations: [],
                pushPreference: nil
            )

        return payload
    }

    func dummyThreadPayload(
        parentMessageId: MessageId = .unique,
        parentMessage: MessagePayload? = nil,
        channel: ChannelDetailPayload = .dummy(),
        createdBy: UserPayload = .dummy(userId: .newUniqueId),
        replyCount: Int = 0,
        participantCount: Int = 0,
        activeParticipantCount: Int = 0,
        threadParticipants: [ThreadParticipantPayload] = [],
        lastMessageAt: Date? = .unique,
        createdAt: Date = .unique,
        updatedAt: Date = .unique,
        title: String = .unique,
        latestReplies: [MessagePayload] = [],
        read: [ThreadReadPayload] = [],
        draft: DraftPayload? = nil,
        extraData: [String: RawJSON] = [:]
    ) -> ThreadPayload {
        .init(
            activeParticipantCount: activeParticipantCount,
            channel: channel,
            channelCid: channel.cid.rawValue,
            createdAt: createdAt,
            createdBy: createdBy,
            createdByUserId: createdBy.id,
            custom: extraData,
            draft: draft,
            lastMessageAt: lastMessageAt,
            latestReplies: latestReplies,
            parentMessage: parentMessage ?? .dummy(cid: channel.cid),
            parentMessageId: parentMessageId,
            participantCount: participantCount,
            read: read,
            replyCount: replyCount,
            threadParticipants: threadParticipants,
            title: title,
            updatedAt: updatedAt
        )
    }

    func dummyThreadReadPayload(
        user: UserPayload = .dummy(userId: .unique),
        lastReadAt: Date = .unique,
        unreadMessagesCount: Int = 0
    ) -> ThreadReadPayload {
        .init(
            lastRead: lastReadAt,
            unreadMessages: unreadMessagesCount,
            user: user
        )
    }

    func dummyThreadParticipantPayload(
        user: UserPayload = .dummy(userId: .unique),
        threadId: String = .unique,
        createdAt: Date = .unique,
        lastReadAt: Date = .unique
    ) -> ThreadParticipantPayload {
        .init(
            channelCid: .unique,
            createdAt: createdAt,
            custom: [:],
            lastReadAt: lastReadAt,
            threadId: threadId,
            user: user
        )
    }
    
    func dummyPollPayload(
        allowAnswers: Bool = false,
        allowUserSuggestedOptions: Bool = true,
        answersCount: Int = 0,
        createdAt: Date = Date(),
        createdById: String = .unique,
        description: String = "",
        enforceUniqueVote: Bool = false,
        id: String = .unique,
        name: String = "Test Poll",
        updatedAt: Date = Date(),
        voteCount: Int = 0,
        latestAnswers: [PollVotePayload] = [],
        options: [PollOptionPayload] = [],
        ownVotes: [PollVotePayload] = [],
        custom: [String: RawJSON] = [:],
        latestVotesByOption: [String: [PollVotePayload]] = [:],
        voteCountsByOption: [String: Int] = [:],
        isClosed: Bool? = nil,
        maxVotesAllowed: Int? = nil,
        votingVisibility: PollResponseDataVotingVisibility = .public,
        user: UserPayload? = .dummy(userId: .unique),
        nameI18n: [String: String]? = nil,
        descriptionI18n: [String: String]? = nil
    ) -> PollPayload {
        .init(
            allowAnswers: allowAnswers,
            allowUserSuggestedOptions: allowUserSuggestedOptions,
            answersCount: answersCount,
            createdAt: createdAt,
            createdBy: user,
            createdById: user?.id ?? createdById,
            custom: custom,
            description: description,
            descriptionI18n: descriptionI18n,
            enforceUniqueVote: enforceUniqueVote,
            id: id,
            isClosed: isClosed,
            latestAnswers: latestAnswers,
            latestVotesByOption: latestVotesByOption,
            maxVotesAllowed: maxVotesAllowed,
            name: name,
            nameI18n: nameI18n,
            options: options,
            ownVotes: ownVotes,
            updatedAt: updatedAt,
            voteCount: voteCount,
            voteCountsByOption: voteCountsByOption,
            votingVisibility: votingVisibility
        )
    }
    
    func dummyPollOptionPayload(
        id: String = .unique,
        text: String = "Test Option",
        custom: [String: RawJSON] = [:],
        textI18n: [String: String]? = nil
    ) -> PollOptionPayload {
        .init(
            custom: custom,
            id: id,
            text: text,
            textI18n: textI18n
        )
    }
    
    func dummyPollVotePayload(
        createdAt: Date = Date(),
        id: String = .unique,
        optionId: String = "",
        pollId: String = .unique,
        updatedAt: Date = Date(),
        answerText: String? = nil,
        isAnswer: Bool? = false,
        userId: String? = .unique,
        user: UserPayload? = .dummy(userId: .unique),
        answerTextI18n: [String: String]? = nil
    ) -> PollVotePayload {
        .init(
            answerText: answerText,
            answerTextI18n: answerTextI18n,
            createdAt: createdAt,
            id: id,
            isAnswer: isAnswer,
            optionId: optionId,
            pollId: pollId,
            updatedAt: updatedAt,
            user: user,
            userId: userId
        )
    }
}

extension PollVotePayloadResponse {
    static func dummy(
        poll: PollPayload? = nil,
        vote: PollVotePayload? = nil
    ) -> PollVotePayloadResponse {
        .init(poll: poll, vote: vote)
    }
}

extension PollVoteListResponse {
    static func dummy(
        next: String? = nil,
        prev: String? = nil,
        votes: [PollVotePayload] = []
    ) -> PollVoteListResponse {
        .init(next: next, prev: prev, votes: votes)
    }
}

private extension MemberPayload {
    static var unique: MemberPayload {
        withLastActivity(at: .unique)
    }

    static func withLastActivity(at date: Date) -> MemberPayload {
        let userId = String.unique
        return .init(
            user: .dummy(userId: userId, imageUrl: nil, teams: [], isBanned: true, lastActiveAt: date),
            userId: userId,
            role: .moderator,
            createdAt: .unique,
            updatedAt: .unique
        )
    }
}

private extension UserPayload {
    static func withLastActivity(at date: Date) -> UserPayload {
        .dummy(userId: .unique, imageUrl: nil, teams: [], isBanned: true, lastActiveAt: date)
    }
}
