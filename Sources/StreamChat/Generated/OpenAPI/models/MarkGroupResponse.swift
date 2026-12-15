//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// The marks of one type on a message the viewer authored: the count of every user who marked it and the newest 100 of them.
final class MarkGroupResponse: Sendable, Codable, JSONEncodable {
    /// Number of users who marked the message with this type
    let count: Int
    /// The users who marked the message with this type, newest first, at most 100
    let latestBy: [MessageMarkerResponse]

    init(count: Int, latestBy: [MessageMarkerResponse]) {
        self.count = count
        self.latestBy = latestBy
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.count = try container.decode(Int.self, forKey: .count)
        self.latestBy = try container.decode([MessageMarkerResponse].self, forKey: .latestBy)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(count, forKey: .count)
        try container.encode(latestBy, forKey: .latestBy)
    }
}
