//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// Emitted when a user marks a message, for example played on a voice note. Delivered to the message author and to the marker only.
final class MessageMarkAddedEventDTO: Sendable, Event, Decodable {
    /// The CID of the channel holding the marked message
    let cid: ChannelId?
    /// Date/time of creation
    let createdAt: Date
    /// A mark one user put on one message, for example played on a voice note. A mark is written once and never removed by users.
    let mark: MessageMarkResponse
    /// The marked message
    let messageId: String
    /// The ID of the parent message, when the marked message is a thread reply
    let parentId: String?
    /// The type of event: "message.mark_added" in this case
    let type: String
    let user: UserPayload?

    init(
        cid: ChannelId? = nil,
        createdAt: Date,
        mark: MessageMarkResponse,
        messageId: String,
        parentId: String? = nil,
        type: String = "message.mark_added",
        user: UserPayload? = nil
    ) {
        self.cid = cid
        self.createdAt = createdAt
        self.mark = mark
        self.messageId = messageId
        self.parentId = parentId
        self.type = type
        self.user = user
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.cid = try container.decodeIfPresent(ChannelId.self, forKey: .cid)
        self.createdAt = try container.decode(Date.self, forKey: .createdAt)
        self.mark = try container.decode(MessageMarkResponse.self, forKey: .mark)
        self.messageId = try container.decode(String.self, forKey: .messageId)
        self.parentId = try container.decodeIfPresent(String.self, forKey: .parentId)
        self.type = try container.decode(String.self, forKey: .type)
        self.user = try container.decodeIfPresent(UserPayload.self, forKey: .user)
    }
}
