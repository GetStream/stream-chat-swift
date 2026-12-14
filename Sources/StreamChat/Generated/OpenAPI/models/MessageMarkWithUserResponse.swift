//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// A mark one user put on one message, with that user.
final class MessageMarkWithUserResponse: Sendable, Decodable {
    /// When the mark was written
    let createdAt: Date
    /// The marked message
    let messageId: String
    /// The mark type, for example played
    let type: String
    /// User response object
    let user: UserPayload
    /// The user who marked the message
    let userId: String

    init(createdAt: Date, messageId: String, type: String, user: UserPayload, userId: String) {
        self.createdAt = createdAt
        self.messageId = messageId
        self.type = type
        self.user = user
        self.userId = userId
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.createdAt = try container.decode(Date.self, forKey: .createdAt)
        self.messageId = try container.decode(String.self, forKey: .messageId)
        self.type = try container.decode(String.self, forKey: .type)
        self.user = try container.decode(UserPayload.self, forKey: .user)
        self.userId = try container.decode(String.self, forKey: .userId)
    }
}
