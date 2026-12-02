//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class VoiceRecordingAttachmentPayload_Tests: XCTestCase {
    func test_decodingDefaultValues() throws {
        // Create attachment field values.
        let title: String = .unique
        let assetURL: URL = .localYodaImage
        let file = AttachmentFile(type: .aac, size: 10 * 1024 * 1024, mimeType: "audio/aac")

        // Create JSON with the given values.
        let json = """
        {
            "title": "\(title)",
            "asset_url": "\(assetURL.absoluteString)",
            "file_size": \(file.size),
            "mime_type": "\(file.mimeType!)"
        }
        """.data(using: .utf8)!

        // Decode attachment from JSON.
        let payload = try JSONDecoder.stream.decode(VoiceRecordingAttachmentPayload.self, from: json)

        // Assert default values are decoded correctly.
        XCTAssertEqual(payload.title, title)
        XCTAssertEqual(payload.voiceRecordingURL, assetURL)
        XCTAssertEqual(payload.file, file)
        XCTAssertEqual(payload.extraData, nil)
    }

    func test_decodingExtraData() throws {
        struct ExtraData: Codable {
            let comment: String
        }

        // Create attachment field values.
        let title: String = .unique
        let assetURL: URL = .localYodaImage
        let file = AttachmentFile(type: .aac, size: 10 * 1024 * 1024, mimeType: "audio/aac")
        let comment: String = .unique

        // Create JSON with the given values.
        let json = """
        {
            "title": "\(title)",
            "asset_url": "\(assetURL.absoluteString)",
            "file_size": \(file.size),
            "mime_type": "\(file.mimeType!)",
            "comment": "\(comment)"
        }
        """.data(using: .utf8)!

        // Decode attachment from JSON.
        let payload = try JSONDecoder.stream.decode(VoiceRecordingAttachmentPayload.self, from: json)

        // Assert default values are decoded correctly.
        XCTAssertEqual(payload.title, title)
        XCTAssertEqual(payload.voiceRecordingURL, assetURL)
        XCTAssertEqual(payload.file, file)

        // Assert extra data can be decoded.
        let extraData = try XCTUnwrap(payload.extraData(ofType: ExtraData.self))
        XCTAssertEqual(extraData.comment, comment)
    }

    // MARK: - Voice Transcript

    func test_decodingVoiceTranscript_whenMissing() throws {
        let payload = try decodePayload(voiceTranscript: nil)

        XCTAssertNil(payload.voiceTranscript)
        XCTAssertNil(payload.extraData)
    }

    func test_decodingVoiceTranscript_whenCompleted() throws {
        let payload = try decodePayload(voiceTranscript: """
        { "status": "completed", "text": "Running late", "languages": [{ "code": "en" }, { "code": "pt" }] }
        """)

        let transcript = try XCTUnwrap(payload.voiceTranscript)
        XCTAssertEqual(transcript.status, .completed)
        XCTAssertEqual(transcript.text, "Running late")
        XCTAssertEqual(transcript.languages, [.init(code: "en"), .init(code: "pt")])
        XCTAssertNil(transcript.failureReason)
        XCTAssertFalse(transcript.hasNoSpeech)
        XCTAssertNil(payload.extraData)
    }

    func test_decodingVoiceTranscript_whenPending() throws {
        let payload = try decodePayload(voiceTranscript: #"{ "status": "pending" }"#)

        let transcript = try XCTUnwrap(payload.voiceTranscript)
        XCTAssertEqual(transcript.status, .pending)
        XCTAssertNil(transcript.text)
        XCTAssertEqual(transcript.languages, [])
        XCTAssertFalse(transcript.hasNoSpeech)
    }

    func test_decodingVoiceTranscript_whenFailed() throws {
        let payload = try decodePayload(voiceTranscript: #"{ "status": "failed", "error": "too_large" }"#)

        let transcript = try XCTUnwrap(payload.voiceTranscript)
        XCTAssertEqual(transcript.status, .failed)
        XCTAssertEqual(transcript.failureReason, .tooLarge)
    }

    func test_decodingVoiceTranscript_whenCompletedWithoutSpeech() throws {
        let payload = try decodePayload(voiceTranscript: #"{ "status": "completed", "text": "", "languages": [] }"#)

        let transcript = try XCTUnwrap(payload.voiceTranscript)
        XCTAssertEqual(transcript.status, .completed)
        XCTAssertTrue(transcript.hasNoSpeech)
    }

    func test_decodingVoiceTranscript_whenStatusIsMissing_thenStatusIsDerived() throws {
        let completed = try decodePayload(voiceTranscript: #"{ "text": "Hello" }"#)
        XCTAssertEqual(completed.voiceTranscript?.status, .completed)

        let failed = try decodePayload(voiceTranscript: #"{ "error": "unavailable" }"#)
        XCTAssertEqual(failed.voiceTranscript?.status, .failed)
        XCTAssertEqual(failed.voiceTranscript?.failureReason, .unavailable)
    }

    func test_decodingVoiceTranscript_whenUnknownValues() throws {
        let payload = try decodePayload(voiceTranscript: #"{ "status": "queued", "error": "rate_limited" }"#)

        XCTAssertEqual(payload.voiceTranscript?.status, VoiceTranscript.Status(rawValue: "queued"))
        XCTAssertEqual(payload.voiceTranscript?.failureReason, VoiceTranscript.FailureReason(rawValue: "rate_limited"))
    }

    func test_decodingVoiceTranscript_keepsOtherExtraData() throws {
        let payload = try decodePayload(voiceTranscript: #"{ "status": "pending" }"#, extraFields: #""comment": "hi","#)

        XCTAssertEqual(payload.voiceTranscript?.status, .pending)
        XCTAssertEqual(payload.extraData, ["comment": .string("hi")])
    }

    func test_encodingVoiceTranscript_roundTrips() throws {
        let transcript = VoiceTranscript(
            status: .completed,
            text: "Hello there",
            languages: [.init(code: "en")]
        )
        let payload = VoiceRecordingAttachmentPayload(
            title: .unique,
            voiceRecordingRemoteURL: .localYodaImage,
            file: AttachmentFile(type: .aac, size: 120, mimeType: "audio/aac"),
            duration: 4.2,
            waveformData: [0.1, 0.2],
            extraData: nil,
            voiceTranscript: transcript
        )

        let data = try JSONEncoder.stream.encode(payload)
        let json = try XCTUnwrap(try JSONDecoder.stream.decode(RawJSON.self, from: data).dictionaryValue)
        let decoded = try JSONDecoder.stream.decode(VoiceRecordingAttachmentPayload.self, from: data)

        XCTAssertEqual(json["voice_transcript"]?.dictionaryValue?["status"], .string("completed"))
        XCTAssertEqual(decoded.voiceTranscript, transcript)
        XCTAssertNil(decoded.extraData?["voice_transcript"])
    }

    private func decodePayload(voiceTranscript: String?, extraFields: String = "") throws -> VoiceRecordingAttachmentPayload {
        let transcriptField = voiceTranscript.map { #""voice_transcript": \#($0),"# } ?? ""
        let json = """
        {
            \(extraFields)
            \(transcriptField)
            "asset_url": "\(URL.localYodaImage.absoluteString)",
            "file_size": 120,
            "mime_type": "audio/aac"
        }
        """.data(using: .utf8)!
        return try JSONDecoder.stream.decode(VoiceRecordingAttachmentPayload.self, from: json)
    }
}
