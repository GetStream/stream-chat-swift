//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

final class QueryPollsResponse: Sendable, Decodable {
    let next: String?
    /// Polls data returned by the query
    let polls: [PollPayload]
    let prev: String?

    init(next: String? = nil, polls: [PollPayload], prev: String? = nil) {
        self.next = next
        self.polls = polls
        self.prev = prev
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.next = try container.decodeIfPresent(String.self, forKey: .next)
        self.polls = try container.decode([PollPayload].self, forKey: .polls)
        self.prev = try container.decodeIfPresent(String.self, forKey: .prev)
    }
}
