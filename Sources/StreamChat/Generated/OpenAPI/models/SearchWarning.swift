//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

final class SearchWarning: Sendable, Decodable {
    /// Number of channels searched
    let channelSearchCount: Int?
    /// Code corresponding to the warning
    let warningCode: Int
    /// Description of the warning
    let warningDescription: String

    init(channelSearchCount: Int? = nil, warningCode: Int, warningDescription: String) {
        self.channelSearchCount = channelSearchCount
        self.warningCode = warningCode
        self.warningDescription = warningDescription
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.channelSearchCount = try container.decodeIfPresent(
            Int.self,
            forKey: .channelSearchCount
        )
        self.warningCode = try container.decode(Int.self, forKey: .warningCode)
        self.warningDescription = try container.decode(String.self, forKey: .warningDescription)
    }
}
