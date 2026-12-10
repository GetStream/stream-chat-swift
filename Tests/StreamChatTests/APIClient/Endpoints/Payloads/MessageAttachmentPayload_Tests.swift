//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class MessageAttachmentPayload_Tests: XCTestCase {
    func test_json_isDeserialized_forLinkAttachmentType() throws {
        let json = XCTestCase.mockData(fromJSONFile: "AttachmentPayloadLink")
        let payload = try JSONDecoder.default.decode(MessageAttachmentPayload.self, from: json)

        let expectedRawJSON = try flattenedPayload(json)

        // Assert `MessageAttachmentPayload` is deserialized correctly.
        XCTAssertEqual(payload.attachmentType, .linkPreview)
        XCTAssertEqual(payload.payload, expectedRawJSON)
    }

    func test_json_isDeserialized_forLinkAttachmentTypeWithoutImagePreview() throws {
        let json = XCTestCase.mockData(fromJSONFile: "AttachmentPayloadLinkWithoutImagePreview")
        let payload = try JSONDecoder.default.decode(MessageAttachmentPayload.self, from: json)

        let expectedRawJSON = try flattenedPayload(json)

        // Assert `MessageAttachmentPayload` is deserialized correctly.
        XCTAssertEqual(payload.attachmentType, .linkPreview)
        XCTAssertEqual(payload.payload, expectedRawJSON)
    }

    func test_json_isDeserialized_forImageAttachmentType() throws {
        let json = XCTestCase.mockData(fromJSONFile: "AttachmentPayloadImage")
        let payload = try JSONDecoder.default.decode(MessageAttachmentPayload.self, from: json)

        let expectedRawJSON = try flattenedPayload(json)

        // Assert `MessageAttachmentPayload` is deserialized correctly.
        XCTAssertEqual(payload.attachmentType, .image)
        XCTAssertEqual(payload.payload, expectedRawJSON)
    }

    func test_json_isDeserialized_forCustomAttachmentType() throws {
        let json = XCTestCase.mockData(fromJSONFile: "AttachmentPayloadCustom")
        let payload = try JSONDecoder.default.decode(MessageAttachmentPayload.self, from: json)

        let expectedRawJSON = try flattenedPayload(json)

        // Assert `MessageAttachmentPayload` is deserialized correctly.
        XCTAssertEqual(payload.attachmentType, "party_invite")
        XCTAssertEqual(payload.payload, expectedRawJSON)
    }

    func test_unknownIsUsed_ifTypeIsMissing() throws {
        let json = XCTestCase.mockData(fromJSONFile: "AttachmentPayload+NoType")
        let payload = try JSONDecoder.default.decode(MessageAttachmentPayload.self, from: json)
        XCTAssertEqual(payload.attachmentType, .unknown)
    }

    func test_payload_flattensV2CustomFields_forLocalStorage() {
        let attachment = MessageAttachmentPayload(
            custom: ["my_field": .string("my_value")],
            imageUrl: "https://getstream.io/some.jpg",
            type: "image"
        )

        XCTAssertEqual(attachment.payload, .dictionary([
            "image_url": .string("https://getstream.io/some.jpg"),
            "my_field": .string("my_value")
        ]))
    }

    func test_generatedEncoding_nestsV2CustomFields() throws {
        let attachment = MessageAttachmentPayload(
            custom: ["my_field": .string("my_value")],
            imageUrl: "https://getstream.io/some.jpg",
            type: "image"
        )

        let encoded = try JSONDecoder.default.decode(
            RawJSON.self,
            from: JSONEncoder.default.encode(attachment)
        )

        XCTAssertEqual(encoded.dictionaryValue?["custom"], .dictionary(["my_field": .string("my_value")]))
        XCTAssertNil(encoded.dictionaryValue?["my_field"])
    }

    func test_messageRequestEncoding_nestsV2CustomFields() throws {
        let request = MessageRequest(
            attachments: [
                MessageAttachmentPayload(
                    custom: ["my_field": .string("my_value")],
                    imageUrl: "https://getstream.io/some.jpg",
                    type: "image"
                )
            ],
            id: "message-id",
            text: "Hello"
        )

        let encoded = try JSONDecoder.default.decode(
            RawJSON.self,
            from: JSONEncoder.default.encode(request)
        )

        let attachmentJSON = encoded.dictionaryValue?["attachments"]?.arrayValue?.first?.dictionaryValue
        XCTAssertEqual(attachmentJSON?["type"], .string("image"))
        XCTAssertEqual(attachmentJSON?["image_url"], .string("https://getstream.io/some.jpg"))
        XCTAssertEqual(attachmentJSON?["custom"], .dictionary(["my_field": .string("my_value")]))
        XCTAssertNil(attachmentJSON?["my_field"])
    }

    func test_payload_includesNestedGeneratedFields() throws {
        let json = XCTestCase.mockData(fromJSONFile: "AttachmentPayloadGiphyWithActions")
        let attachment = try JSONDecoder.default.decode(MessageAttachmentPayload.self, from: json)
        let expected = try flattenedPayload(json)

        XCTAssertEqual(attachment.payload, expected)
    }

    func test_allKeys_matchEncodedKeys() throws {
        let image = GiphyImageData(frames: "1", height: "200", size: "100", url: "https://getstream.io/giphy.gif", width: "200")
        let attachment = MessageAttachmentPayload(
            actions: [AttachmentActionPayload(name: "image_action", text: "Send", type: "button")],
            assetUrl: "https://getstream.io/asset.mp4",
            authorIcon: "https://getstream.io/icon.png",
            authorLink: "https://getstream.io",
            authorName: "Stream",
            color: "#000000",
            custom: ["my_field": .string("my_value")],
            fallback: "fallback",
            fields: [AttachmentFieldPayload(short: true, title: "title", value: "value")],
            footer: "footer",
            footerIcon: "https://getstream.io/footer.png",
            giphy: GiphyImages(
                fixedHeight: image,
                fixedHeightDownsampled: image,
                fixedHeightStill: image,
                fixedWidth: image,
                fixedWidthDownsampled: image,
                fixedWidthStill: image,
                original: image
            ),
            imageUrl: "https://getstream.io/image.jpg",
            ogScrapeUrl: "https://getstream.io",
            originalHeight: 200,
            originalWidth: 200,
            pretext: "pretext",
            text: "text",
            thumbUrl: "https://getstream.io/thumb.jpg",
            title: "title",
            titleLink: "https://getstream.io",
            type: "image",
            voiceTranscript: AttachmentTranscriptResponse(
                error: "unavailable",
                languages: [TranscriptLanguageResponse(code: "en")],
                status: "failed",
                text: "text"
            )
        )

        let encoded = try JSONDecoder.default.decode(RawJSON.self, from: JSONEncoder.default.encode(attachment))

        XCTAssertEqual(Set(try XCTUnwrap(encoded.dictionaryValue).keys), MessageAttachmentPayload.allKeys)
        // A nil property isn't encoded, so a new optional property would otherwise pass unnoticed.
        let properties = Mirror(reflecting: attachment).children
        XCTAssertEqual(properties.count, MessageAttachmentPayload.allKeys.count)
        for property in properties {
            let value = Mirror(reflecting: property.value)
            XCTAssertFalse(value.displayStyle == .optional && value.children.isEmpty, "\(property.label ?? "") is nil")
        }
    }

    // Builds the flattened local-storage shape `payload` returns: `type` dropped and `custom` merged into the top level.
    // IOS-1987
    private func flattenedPayload(_ json: Data) throws -> RawJSON {
        var content = try XCTUnwrap(JSONDecoder.default.decode(RawJSON.self, from: json).dictionaryValue)
        content.removeValue(forKey: "type")
        let custom = content.removeValue(forKey: "custom")?.dictionaryValue ?? [:]
        return .dictionary(content.merging(custom) { existing, _ in existing })
    }
}
