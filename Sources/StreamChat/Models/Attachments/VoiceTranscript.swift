//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// A speech-to-text transcript of a voice recording attachment.
///
/// Stream sets the transcript when voice transcription is enabled for the channel,
/// or when it is requested on demand. It can't be set or changed by clients.
public struct VoiceTranscript: Hashable, Sendable {
    /// The state of the transcription.
    public let status: Status
    /// The transcribed text. Empty when the recording contains no speech.
    public let text: String?
    /// The languages detected in the recording. Empty when the recording contains no speech.
    public let languages: [Language]
    /// Why the recording could not be transcribed. Set only when `status` is `.failed`.
    public let failureReason: FailureReason?

    public init(
        status: Status,
        text: String? = nil,
        languages: [Language] = [],
        failureReason: FailureReason? = nil
    ) {
        self.status = status
        self.text = text
        self.languages = languages
        self.failureReason = failureReason
    }

    /// Returns `true` when the transcription completed without detecting any speech.
    public var hasNoSpeech: Bool {
        status == .completed && (text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }
}

extension VoiceTranscript {
    /// The state of a voice transcription.
    public struct Status: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral {
        public let rawValue: String

        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        public init(stringLiteral value: String) {
            self.init(rawValue: value)
        }

        /// The recording is waiting to be transcribed.
        public static let pending: Self = "pending"
        /// The recording was transcribed.
        public static let completed: Self = "completed"
        /// The recording could not be transcribed.
        public static let failed: Self = "failed"
    }

    /// A language detected in a voice recording.
    public struct Language: Hashable, Sendable {
        /// The language code, for example `en`.
        public let code: String

        public init(code: String) {
            self.code = code
        }
    }

    /// The reason a voice recording could not be transcribed.
    public struct FailureReason: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral {
        public let rawValue: String

        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        public init(stringLiteral value: String) {
            self.init(rawValue: value)
        }

        /// The recording is larger than the maximum size supported.
        public static let tooLarge: Self = "too_large"
        /// The audio format of the recording could not be decoded.
        public static let unsupportedFormat: Self = "unsupported_format"
        /// The recording could not be transcribed for another reason.
        public static let unavailable: Self = "unavailable"
    }
}

// MARK: - Payload

extension VoiceTranscript {
    init(payload: AttachmentTranscriptResponse) {
        let failureReason = payload.error.map(FailureReason.init(rawValue:))
        // Transcripts stored before the status existed have none and are final.
        let status = payload.status.map(Status.init(rawValue:)) ?? (failureReason != nil ? .failed : .completed)
        self.init(
            status: status,
            text: payload.text,
            languages: payload.languages?.map { Language(code: $0.code) } ?? [],
            failureReason: failureReason
        )
    }

    var payload: AttachmentTranscriptResponse {
        AttachmentTranscriptResponse(
            error: failureReason?.rawValue,
            languages: languages.map { TranscriptLanguageResponse(code: $0.code) },
            status: status.rawValue,
            text: text
        )
    }
}
