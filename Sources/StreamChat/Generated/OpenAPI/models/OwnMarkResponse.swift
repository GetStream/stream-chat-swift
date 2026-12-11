//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// A mark the viewer put on this message.
final class OwnMarkResponse: Sendable, Codable, JSONEncodable {
    /// When the mark was written
    let createdAt: Date
    /// The mark type, for example played
    let type: String

    init(createdAt: Date, type: String) {
        self.createdAt = createdAt
        self.type = type
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.createdAt = try container.decode(Date.self, forKey: .createdAt)
        self.type = try container.decode(String.self, forKey: .type)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(type, forKey: .type)
    }
}
