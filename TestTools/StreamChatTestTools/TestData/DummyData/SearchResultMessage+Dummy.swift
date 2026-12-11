//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation
@testable import StreamChat

extension SearchResultMessage {
    /// The search endpoint is the only one returning a message with an embedded channel, so this is
    /// deliberately minimal — just enough to exercise the search save path.
    static func dummy(
        messageId: MessageId = .unique,
        text: String = .unique,
        authorUserId: UserId = .unique,
        cid: ChannelId = .unique,
        channel: ChannelDetailPayload? = nil,
        createdAt: Date = .unique,
        updatedAt: Date = .unique,
        ownReactions: [MessageReactionPayload] = [],
        extraData: [String: RawJSON] = [:]
    ) -> SearchResultMessage {
        SearchResultMessage(
            attachments: [],
            channel: channel,
            cid: cid.rawValue,
            createdAt: createdAt,
            custom: extraData,
            deletedReplyCount: 0,
            id: messageId,
            latestReactions: [],
            mentionedChannel: false,
            mentionedHere: false,
            mentionedUsers: [],
            ownReactions: ownReactions,
            pinned: false,
            reactionCounts: [:],
            reactionScores: [:],
            replyCount: 0,
            restrictedVisibility: [],
            shadowed: false,
            silent: false,
            text: text,
            type: MessageType.regular.rawValue,
            updatedAt: updatedAt,
            user: .dummy(userId: authorUserId)
        )
    }
}
