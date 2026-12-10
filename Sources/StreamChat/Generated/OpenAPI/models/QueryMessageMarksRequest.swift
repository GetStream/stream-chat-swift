//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

final class QueryMessageMarksRequest: Sendable, Encodable, JSONEncodable {
    /// Filter for listing the marks on a message
    let filter: QueryMessageMarksFilter?
    /// Page size, 1 to 100. Defaults to 25
    let limit: Int?
    /// Cursor from the previous page's next field. The order is fixed: newest first
    let next: String?

    init(filter: QueryMessageMarksFilter? = nil, limit: Int? = nil, next: String? = nil) {
        self.filter = filter
        self.limit = limit
        self.next = next
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encodeIfPresent(filter, forKey: .filter)
        try container.encodeIfPresent(limit, forKey: .limit)
        try container.encodeIfPresent(next, forKey: .next)
    }
}
