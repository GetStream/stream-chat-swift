//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

import Foundation

final class PollOptionRequest: Sendable, Encodable, JSONEncodable {
    let custom: [String: RawJSON]?
    let id: String
    let text: String?

    init(custom: [String: RawJSON]? = nil, id: String, text: String? = nil) {
        self.custom = custom
        self.id = id
        self.text = text
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encodeIfPresent(custom, forKey: .custom)
        try container.encode(id, forKey: .id)
        try container.encodeIfPresent(text, forKey: .text)
    }
}
