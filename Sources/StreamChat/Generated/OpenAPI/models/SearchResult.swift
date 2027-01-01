//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

import Foundation

final class SearchResult: Sendable, Decodable {
    /// Terms from the message text that matched the search query
    let matchedTerms: [String]?
    let message: SearchResultMessage

    init(matchedTerms: [String]? = nil, message: SearchResultMessage) {
        self.matchedTerms = matchedTerms
        self.message = message
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.matchedTerms = try container.decodeIfPresent([String].self, forKey: .matchedTerms)
        self.message = try container.decode(SearchResultMessage.self, forKey: .message)
    }
}
