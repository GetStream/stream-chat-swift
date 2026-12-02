//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

final class VoiceTranscriptPayload: Sendable, Codable, JSONEncodable {
    /// Why the recording could not be transcribed: too_large, unsupported_format or unavailable. Treat unknown values as unavailable
    let error: String?
    /// Languages detected in the recording
    let languages: [VoiceTranscriptLanguagePayload]?
    /// pending while the recording is queued for transcription, then completed (with text) or failed (with error). Transcripts stored before the status existed have none
    let status: String?
    /// Transcribed text of the recording
    let text: String?

    init(
        error: String? = nil,
        languages: [VoiceTranscriptLanguagePayload]? = nil,
        status: String? = nil,
        text: String? = nil
    ) {
        self.error = error
        self.languages = languages
        self.status = status
        self.text = text
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.error = try container.decodeIfPresent(String.self, forKey: .error)
        self.languages = try container.decodeIfPresent(
            [VoiceTranscriptLanguagePayload].self,
            forKey: .languages
        )
        self.status = try container.decodeIfPresent(String.self, forKey: .status)
        self.text = try container.decodeIfPresent(String.self, forKey: .text)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encodeIfPresent(error, forKey: .error)
        try container.encodeIfPresent(languages, forKey: .languages)
        try container.encodeIfPresent(status, forKey: .status)
        try container.encodeIfPresent(text, forKey: .text)
    }
}
