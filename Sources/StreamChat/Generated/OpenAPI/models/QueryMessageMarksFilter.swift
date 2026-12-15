//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// Filter for listing the marks on a message
final class QueryMessageMarksFilter: Sendable, Encodable, JSONEncodable {
    /// Only marks of this type, for example played
    let type: String?

    init(type: String? = nil) {
        self.type = type
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encodeIfPresent(type, forKey: .type)
    }
}
