//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// One user who marked the message, and when.
final class MessageMarkerResponse: Sendable, Codable, JSONEncodable {
    /// When the mark was written
    let createdAt: Date
    /// The user who marked the message
    let userId: String

    init(createdAt: Date, userId: String) {
        self.createdAt = createdAt
        self.userId = userId
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.createdAt = try container.decode(Date.self, forKey: .createdAt)
        self.userId = try container.decode(String.self, forKey: .userId)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(userId, forKey: .userId)
    }
}
