//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class AttachmentDTO_Tests: XCTestCase {
    var database: DatabaseContainer!

    override func setUp() {
        super.setUp()
        database = DatabaseContainer_Spy()
    }

    override func tearDown() {
        AssertAsync.canBeReleased(&database)
        database = nil
        super.tearDown()
    }

    func test_attachmentPayload_isStoredAndLoadedFromDB() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let attachment: MessageAttachmentPayload = .dummy()
        let attachmentId = AttachmentId(cid: cid, messageId: messageId, index: 0)

        // Create channel, message and attachment in the database.
        try database.createChannel(cid: cid, withMessages: false)
        try database.createMessage(id: messageId, cid: cid)
        try database.writeSynchronously { session in
            try session.saveAttachment(payload: attachment, id: attachmentId)
        }

        // Load the attachment from the database.
        let loadedAttachment = try XCTUnwrap(database.viewContext.attachment(id: attachmentId))

        // Assert attachment has correct values.
        XCTAssertEqual(loadedAttachment.attachmentID, attachmentId)
        XCTAssertEqual(loadedAttachment.localState, nil)
        XCTAssertEqual(loadedAttachment.attachmentType, attachment.attachmentType)
        XCTAssertEqual(loadedAttachment.message.id, messageId)

        let imagePayload = attachment.decodedImagePayload
        let imageAttachmentModel = try XCTUnwrap(
            loadedAttachment
                .asAnyModel()?
                .attachment(payloadType: ImageAttachmentPayload.self)
        )

        XCTAssertEqual(imageAttachmentModel.payload, imagePayload)
    }

    func test_voiceRecordingWithTranscript_isStoredAndLoadedFromDB_andTranscriptIsNotSentBack() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let attachment: MessageAttachmentPayload = .voiceRecording(
            voiceTranscript: AttachmentTranscriptResponse(
                languages: [TranscriptLanguageResponse(code: "en")],
                status: "completed",
                text: "Running late"
            )
        )
        let attachmentId = AttachmentId(cid: cid, messageId: messageId, index: 0)

        try database.createChannel(cid: cid, withMessages: false)
        try database.createMessage(id: messageId, cid: cid)
        try database.writeSynchronously { session in
            try session.saveAttachment(payload: attachment, id: attachmentId)
        }

        let loadedAttachment = try XCTUnwrap(database.viewContext.attachment(id: attachmentId))
        let voiceRecording = try XCTUnwrap(
            loadedAttachment
                .asAnyModel()?
                .attachment(payloadType: VoiceRecordingAttachmentPayload.self)
        )
        XCTAssertEqual(
            voiceRecording.payload.voiceTranscript,
            VoiceTranscript(status: .completed, text: "Running late", languages: [.init(code: "en")])
        )

        let requestPayload = try XCTUnwrap(loadedAttachment.asRequestPayload())
        XCTAssertNil(requestPayload.voiceTranscript)
        XCTAssertNil(requestPayload.custom["voice_transcript"])
        XCTAssertEqual(requestPayload.assetUrl, attachment.assetUrl)
    }

    // MARK: - Local Voice Transcript Status

    func test_localVoiceTranscriptStatus_isShownAsTheTranscript_andIsNotSentBack() throws {
        let attachmentId = try saveVoiceRecording(.voiceRecording())

        try database.writeSynchronously { session in
            session.attachment(id: attachmentId)?.localVoiceTranscriptStatus = .pending
        }

        let loadedAttachment = try XCTUnwrap(database.viewContext.attachment(id: attachmentId))
        XCTAssertEqual(loadedAttachment.localVoiceTranscriptStatus, .pending)
        XCTAssertEqual(try voiceTranscript(attachmentId), VoiceTranscript(status: .pending))
        let requestPayload = try XCTUnwrap(loadedAttachment.asRequestPayload())
        XCTAssertNil(requestPayload.voiceTranscript)
        XCTAssertNil(requestPayload.custom["voice_transcript"])
    }

    func test_saveAttachment_withoutTranscript_keepsTheLocalVoiceTranscriptStatus() throws {
        let attachment: MessageAttachmentPayload = .voiceRecording()
        let attachmentId = try saveVoiceRecording(attachment)
        try database.writeSynchronously { session in
            session.attachment(id: attachmentId)?.localVoiceTranscriptStatus = .pending
        }

        try database.writeSynchronously { session in
            try session.saveAttachment(payload: attachment, id: attachmentId)
        }

        XCTAssertEqual(database.viewContext.attachment(id: attachmentId)?.localVoiceTranscriptStatus, .pending)
        XCTAssertEqual(try voiceTranscript(attachmentId), VoiceTranscript(status: .pending))
    }

    func test_saveAttachment_withTranscript_clearsTheLocalVoiceTranscriptStatus() throws {
        let attachmentId = try saveVoiceRecording(.voiceRecording())
        try database.writeSynchronously { session in
            session.attachment(id: attachmentId)?.localVoiceTranscriptStatus = .pending
        }

        try database.writeSynchronously { session in
            try session.saveAttachment(
                payload: .voiceRecording(voiceTranscript: AttachmentTranscriptResponse(status: "completed", text: "Running late")),
                id: attachmentId
            )
        }

        XCTAssertNil(database.viewContext.attachment(id: attachmentId)?.localVoiceTranscriptStatus)
        XCTAssertEqual(try voiceTranscript(attachmentId), VoiceTranscript(status: .completed, text: "Running late"))
    }

    func test_localVoiceTranscriptStatus_whenTheServerSentATranscript_showsTheServerTranscript() throws {
        let attachmentId = try saveVoiceRecording(
            .voiceRecording(voiceTranscript: AttachmentTranscriptResponse(error: "too_large", status: "failed"))
        )

        try database.writeSynchronously { session in
            session.attachment(id: attachmentId)?.localVoiceTranscriptStatus = .pending
        }

        XCTAssertEqual(try voiceTranscript(attachmentId), VoiceTranscript(status: .failed, failureReason: .tooLarge))
    }

    func test_resetEphemeralValues_clearsTheLocalVoiceTranscriptStatus() throws {
        let attachmentId = try saveVoiceRecording(.voiceRecording())
        try database.writeSynchronously { session in
            session.attachment(id: attachmentId)?.localVoiceTranscriptStatus = .pending
        }

        database.resetEphemeralValues()

        XCTAssertNil(database.viewContext.attachment(id: attachmentId)?.localVoiceTranscriptStatus)
        XCTAssertNil(try voiceTranscript(attachmentId))
    }

    func test_giphyAttachmentWithActionsPayload_isStoredAndLoadedFromDB() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique

        let giphyWithActionsJSON = XCTestCase.mockData(fromJSONFile: "AttachmentPayloadGiphyWithActions")
        let attachment = try JSONDecoder.default.decode(MessageAttachmentPayload.self, from: giphyWithActionsJSON)
        let attachmentId = AttachmentId(cid: cid, messageId: messageId, index: 0)

        // Create channel, message and attachment in the database.
        try database.createChannel(cid: cid, withMessages: false)
        try database.createMessage(id: messageId, cid: cid)
        try database.writeSynchronously { session in
            try session.saveAttachment(payload: attachment, id: attachmentId)
        }

        // Load the attachment from the database.
        let loadedAttachment = try XCTUnwrap(database.viewContext.attachment(id: attachmentId))

        // Assert attachment has correct values.
        XCTAssertEqual(loadedAttachment.attachmentID, attachmentId)
        XCTAssertEqual(loadedAttachment.localState, nil)
        XCTAssertEqual(loadedAttachment.attachmentType, attachment.attachmentType)
        XCTAssertEqual(loadedAttachment.message.id, messageId)

        let giphyPayload = attachment.decodedGiphyPayload
        let giphyAttachmentWithActionsPayload = try XCTUnwrap(
            loadedAttachment
                .asAnyModel()?
                .attachment(payloadType: GiphyAttachmentPayload.self)
        )

        XCTAssertEqual(giphyAttachmentWithActionsPayload.payload, giphyPayload)
    }

    func test_giphyAttachmentWithoutActionsPayload_isStoredAndLoadedFromDB() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique

        let giphyWithoutActionsJSON = XCTestCase.mockData(fromJSONFile: "AttachmentPayloadGiphyWithoutActions")
        let attachment = try JSONDecoder.default.decode(MessageAttachmentPayload.self, from: giphyWithoutActionsJSON)
        let attachmentId = AttachmentId(cid: cid, messageId: messageId, index: 0)

        // Create channel, message and attachment in the database.
        try database.createChannel(cid: cid, withMessages: false)
        try database.createMessage(id: messageId, cid: cid)
        try database.writeSynchronously { session in
            try session.saveAttachment(payload: attachment, id: attachmentId)
        }

        // Load the attachment from the database.
        let loadedAttachment = try XCTUnwrap(database.viewContext.attachment(id: attachmentId))

        // Assert attachment has correct values.
        XCTAssertEqual(loadedAttachment.attachmentID, attachmentId)
        XCTAssertEqual(loadedAttachment.localState, nil)
        XCTAssertEqual(loadedAttachment.attachmentType, attachment.attachmentType)
        XCTAssertEqual(loadedAttachment.message.id, messageId)

        let giphyPayload = attachment.decodedGiphyPayload
        let giphyAttachmentWithoutActionsPayload = try XCTUnwrap(
            loadedAttachment
                .asAnyModel()?
                .attachment(payloadType: GiphyAttachmentPayload.self)
        )

        XCTAssertEqual(giphyAttachmentWithoutActionsPayload.payload, giphyPayload)
    }

    func test_uploadableAttachmentEnvelope_isStoredAndLoadedFromDB() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let attachmentEnvelope: AnyAttachmentPayload = .mockFile
        let attachmentId = AttachmentId(cid: cid, messageId: messageId, index: 0)

        // Create channel and message in the database.
        try database.createChannel(cid: cid, withMessages: false)
        try database.createMessage(id: messageId, cid: cid)

        // Create attachment with provided type in the database.
        try database.writeSynchronously { session in
            try session.createNewAttachment(attachment: attachmentEnvelope, id: attachmentId)
        }

        // Load the attachment from the database.
        let loadedAttachment = try XCTUnwrap(database.viewContext.attachment(id: attachmentId))

        // Assert attachment has correct values.
        XCTAssertEqual(loadedAttachment.attachmentID, attachmentId)
        XCTAssertEqual(loadedAttachment.localURL, attachmentEnvelope.localFileURL)
        XCTAssertEqual(loadedAttachment.localState, .pendingUpload)
        XCTAssertEqual(loadedAttachment.attachmentType, attachmentEnvelope.type)
        XCTAssertEqual(loadedAttachment.message.id, messageId)

        let fileAttachment = try XCTUnwrap(
            loadedAttachment
                .asAnyModel()?
                .attachment(payloadType: FileAttachmentPayload.self)
        )

        XCTAssertEqual(
            fileAttachment,
            attachmentEnvelope.attachment(id: attachmentId)
        )
    }

    func test_attachmentEnvelope_isStoredAndLoadedFromDB() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let attachmentPayload: TestAttachmentPayload = .unique
        let attachmentEnvelope = AnyAttachmentPayload(payload: attachmentPayload)
        let attachmentId = AttachmentId(cid: cid, messageId: messageId, index: 0)

        // Create channel and message in the database.
        try database.createChannel(cid: cid, withMessages: false)
        try database.createMessage(id: messageId, cid: cid)

        // Create attachment with provided type in the database.
        try database.writeSynchronously { session in
            try session.createNewAttachment(attachment: attachmentEnvelope, id: attachmentId)
        }

        // Load the attachment from the database.
        let loadedAttachment = try XCTUnwrap(database.viewContext.attachment(id: attachmentId))

        // Assert attachment has correct values.
        XCTAssertEqual(loadedAttachment.attachmentID, attachmentId)
        XCTAssertEqual(loadedAttachment.localURL, nil)
        XCTAssertEqual(loadedAttachment.localState, .uploaded)
        XCTAssertEqual(loadedAttachment.attachmentType, attachmentEnvelope.type)
        XCTAssertEqual(loadedAttachment.message.id, messageId)

        let attachmentModel = try XCTUnwrap(
            loadedAttachment
                .asAnyModel()?
                .attachment(payloadType: TestAttachmentPayload.self)
        )

        XCTAssertEqual(attachmentModel.id, attachmentId)
        XCTAssertEqual(attachmentModel.type, attachmentEnvelope.type)
        XCTAssertEqual(attachmentModel.payload, attachmentPayload)
        XCTAssertNil(attachmentModel.uploadingState)
    }

    func test_saveAttachment_throws_whenMessageDoesNotExist() throws {
        // Create channel in DB
        let cid: ChannelId = .unique
        try database.createChannel(cid: cid, withMessages: false)

        let payload: MessageAttachmentPayload = .dummy()

        // Try to save an attachment and catch an error
        let error = try waitFor {
            database.write({ session in
                let id = AttachmentId(cid: cid, messageId: .unique, index: 0)
                try session.saveAttachment(payload: payload, id: id)
            }, completion: $0)
        }

        // Assert correct error is thrown
        XCTAssertTrue(error is ClientError.MessageDoesNotExist)
    }

    func test_saveAttachment_resetsLocalState() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let attachmentId = AttachmentId(cid: cid, messageId: messageId, index: 0)
        let attachmentEnvelope = AnyAttachmentPayload.mockFile

        // Create channel in the database.
        try database.createChannel(cid: cid, withMessages: false)

        // Create message in the database.
        try database.createMessage(id: messageId, cid: cid)

        // Seed message attachment.
        try database.writeSynchronously { session in
            try session.createNewAttachment(attachment: attachmentEnvelope, id: attachmentId)
        }

        // Load the attachment from the database.
        var loadedAttachment: AttachmentDTO? {
            database.viewContext.attachment(id: attachmentId)
        }

        // Assert attachment has valid local URL.
        XCTAssertEqual(loadedAttachment?.localURL, attachmentEnvelope.localFileURL)

        // Save attachment payload with the same id.
        let attachmentPayload: MessageAttachmentPayload = .dummy()
        try database.writeSynchronously { session in
            try session.saveAttachment(payload: attachmentPayload, id: attachmentId)
        }

        // Assert attachment local file URL and state are nil.
        XCTAssertNil(loadedAttachment?.localURL)
        XCTAssertEqual(loadedAttachment?.localState, nil)
    }

    func test_localStateRaw_whenSetToNil_shouldReturnNil() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let attachmentId = AttachmentId(cid: cid, messageId: messageId, index: 0)
        let attachmentEnvelope = AnyAttachmentPayload.mockFile

        // Create channel in the database.
        try database.createChannel(cid: cid, withMessages: false)

        // Create message in the database.
        try database.createMessage(id: messageId, cid: cid)

        // Seed message attachment with localState == nil.
        try database.writeSynchronously { session in
            let attachmentDTO = try session.createNewAttachment(attachment: attachmentEnvelope, id: attachmentId)
            attachmentDTO.localState = nil
        }

        // Load the attachment from the database.
        var loadedAttachment: AttachmentDTO? {
            database.viewContext.attachment(id: attachmentId)
        }

        // Assert attachment has localState == nil, which means the attachment comes from the server.
        XCTAssertEqual(loadedAttachment?.localState, nil)
    }

    func test_attachmentChange_triggerMessageUpdate() throws {
        // Arrange: Store message with attachment in database
        nonisolated(unsafe) var messageId: MessageId!
        nonisolated(unsafe) var attachmentId: AttachmentId!

        let cid: ChannelId = .unique

        try! database.createCurrentUser()
        try! database.createChannel(cid: cid)

        try database.writeSynchronously { session in
            let message = try session.createNewMessage(
                in: cid,
                messageId: .unique,
                text: "Message pending send",
                pinning: nil,
                quotedMessageId: nil,
                isSilent: false,
                isSystem: false,
                skipPush: false,
                skipEnrichUrl: false,
                attachments: [.init(payload: TestAttachmentPayload.unique)],
                extraData: [:]
            )
            message.localMessageState = .pendingSend
            attachmentId = message.attachments.first!.attachmentID
            messageId = message.id
        }

        // Arrange: Observe changes on message
        let observer = StateLayerDatabaseObserver<EntityResult, MessageDTO, MessageDTO>(
            context: database.viewContext,
            fetchRequest: MessageDTO.message(withID: messageId)
        )
        var receivedChange: EntityChange<MessageDTO>?
        try observer.startObserving(onContextDidChange: { receivedChange = $1 })

        // Act: Update attachment
        try database.writeSynchronously { session in
            let attachment = try XCTUnwrap(session.attachment(id: attachmentId))
            attachment.localState = .uploadingFailed
        }

        // Assert: Members should be updated
        XCTAssertNotNil(receivedChange)
    }

    // MARK: - Helpers

    private func saveVoiceRecording(_ attachment: MessageAttachmentPayload) throws -> AttachmentId {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let attachmentId = AttachmentId(cid: cid, messageId: messageId, index: 0)
        try database.createChannel(cid: cid, withMessages: false)
        try database.createMessage(id: messageId, cid: cid)
        try database.writeSynchronously { session in
            try session.saveAttachment(payload: attachment, id: attachmentId)
        }
        return attachmentId
    }

    private func voiceTranscript(_ attachmentId: AttachmentId) throws -> VoiceTranscript? {
        let attachment = try XCTUnwrap(database.viewContext.attachment(id: attachmentId))
        let voiceRecording = try XCTUnwrap(
            attachment.asAnyModel()?.attachment(payloadType: VoiceRecordingAttachmentPayload.self)
        )
        return voiceRecording.payload.voiceTranscript
    }
}
