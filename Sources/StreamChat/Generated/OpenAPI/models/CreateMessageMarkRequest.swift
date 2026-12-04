//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

final class CreateMessageMarkRequest: Sendable, Encodable, JSONEncodable {
    /// The mark type: a built-in type such as played (the acting user played the message's audio, voiceRecording or video attachment) or a type the app defines in its message_marks settings
    let type: String

    init(type: String) {
        self.type = type
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(type, forKey: .type)
    }
}
