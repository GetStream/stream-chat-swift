//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// The mark and whether this request wrote it
final class CreateMessageMarkResponse: Sendable, Decodable {
    /// Whether this request wrote the mark. False on a repeat and on the author's own mark
    let created: Bool
    /// A mark one user put on one message, for example played on a voice note. A mark is written once and never removed by users.
    let mark: MessageMarkResponse

    init(created: Bool, mark: MessageMarkResponse) {
        self.created = created
        self.mark = mark
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.created = try container.decode(Bool.self, forKey: .created)
        self.mark = try container.decode(MessageMarkResponse.self, forKey: .mark)
    }
}
