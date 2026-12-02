//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

final class VoiceTranscriptLanguagePayload: Sendable, Codable, JSONEncodable {
    /// Language code, e.g. en
    let code: String

    init(code: String) {
        self.code = code
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.code = try container.decode(String.self, forKey: .code)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(code, forKey: .code)
    }
}
