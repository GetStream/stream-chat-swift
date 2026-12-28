//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class DraftMessagesRepository_Tests: XCTestCase {
    var apiClient: APIClient_Spy!
    var database: DatabaseContainer!
    var repository: DraftMessagesRepository!
    
    override func setUp() {
        super.setUp()
        
        apiClient = APIClient_Spy()
        database = DatabaseContainer_Spy()
        repository = DraftMessagesRepository(database: database, apiClient: apiClient)
    }
    
    override func tearDown() {
        apiClient.cleanUp()
        
        apiClient = nil
        repository = nil
        database = nil
        
        super.tearDown()
    }
    
    // MARK: - Load Drafts Tests
    
    func test_loadDrafts_whenSuccessful() throws {
        let channelId = ChannelId.unique
        try savePreExistingData(channelId: channelId, threadId: nil)

        let query = DraftListQuery()
        let draftPayload1 = DraftPayload.dummy(
            cid: channelId,
            channelPayload: .dummy(cid: channelId),
            message: .dummy(text: "Draft 1")
        )
        let draftPayload2 = DraftPayload.dummy(
            cid: channelId,
            channelPayload: .dummy(cid: channelId),
            message: .dummy(text: "Draft 2")
        )
        
        let payload = DraftListPayloadResponse(drafts: [draftPayload1, draftPayload2], next: "next_page")

        let completionCalled = expectation(description: "completion called")
        repository.loadDrafts(query: query) { result in
            XCTAssertNil(result.error)
            XCTAssertEqual(result.value?.drafts.count, 2)
            XCTAssertEqual(result.value?.next, "next_page")
            completionCalled.fulfill()
        }
        
        apiClient.test_simulateResponse(.success(payload))
        
        wait(for: [completionCalled], timeout: defaultTimeout)
        
        let referenceEndpoint: Endpoint<DraftListPayloadResponse> = .queryDrafts(queryDraftsRequest: query.toRequest())
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(referenceEndpoint))
    }
    
    func test_loadDrafts_whenFailure() {
        let query = DraftListQuery()
        let completionCalled = expectation(description: "completion called")
        
        repository.loadDrafts(query: query) { result in
            XCTAssertNotNil(result.error)
            completionCalled.fulfill()
        }
        
        let error = TestError()
        apiClient.test_simulateResponse(Result<DraftListPayloadResponse, Error>.failure(error))

        wait(for: [completionCalled], timeout: defaultTimeout)
    }
    
    // MARK: - Update Draft Tests
    
    func test_updateDraft_whenSuccessful() throws {
        let channelId = ChannelId.unique
        let text = "Draft message"
        let threadId: MessageId = .unique
        try savePreExistingData(channelId: channelId, threadId: threadId)

        let draftPayload = DraftPayload.dummy(
            cid: channelId,
            channelPayload: .dummy(cid: channelId),
            message: .dummy(
                text: text,
                showReplyInChannel: false,
                isSilent: false
            ),
            parentId: threadId
        )
        
        let completionCalled = expectation(description: "completion called")
        repository.updateDraft(
            for: channelId,
            threadId: threadId,
            text: text,
            isSilent: false,
            showReplyInChannel: true,
            command: nil,
            arguments: nil,
            attachments: [],
            mentionedUserIds: ["leia"],
            quotedMessageId: "quotedID",
            extraData: [:]
        ) { result in
            XCTAssertNil(result.error)
            completionCalled.fulfill()
        }

        wait(for: [apiClient.request_expectation], timeout: defaultTimeout)

        apiClient.test_simulateResponse(.success(CreateDraftResponse.dummy(draft: draftPayload)))

        wait(for: [completionCalled], timeout: defaultTimeout)

        let requestBodyMessage = try XCTUnwrap(apiClient.request_endpoint?.bodyAsDictionary()["message"] as? [String: Any])
        AssertDictionary(ignoringKeys: ["id"], requestBodyMessage, [
            "attachments": [],
            "custom": [:],
            "mentioned_users": ["leia"],
            "parent_id": threadId,
            "show_in_channel": 1,
            "silent": 0,
            "text": text
        ])
    }

    func test_updateDraft_whenCommandAndArguments_thenSentAsCustomData() throws {
        let channelId = ChannelId.unique
        let text = "/giphy hello"
        try savePreExistingData(channelId: channelId, threadId: nil)

        let draftPayload = DraftPayload.dummy(
            cid: channelId,
            channelPayload: .dummy(cid: channelId),
            message: .dummy(text: text, command: "giphy", args: "hello")
        )

        let completionCalled = expectation(description: "completion called")
        repository.updateDraft(
            for: channelId,
            threadId: nil,
            text: text,
            isSilent: false,
            showReplyInChannel: false,
            command: "giphy",
            arguments: "hello",
            attachments: [],
            mentionedUserIds: [],
            quotedMessageId: nil,
            extraData: ["key": .string("value")]
        ) { result in
            XCTAssertNil(result.error)
            completionCalled.fulfill()
        }

        wait(for: [apiClient.request_expectation], timeout: defaultTimeout)

        apiClient.test_simulateResponse(.success(CreateDraftResponse.dummy(draft: draftPayload)))

        wait(for: [completionCalled], timeout: defaultTimeout)

        let requestBodyMessage = try XCTUnwrap(apiClient.request_endpoint?.bodyAsDictionary()["message"] as? [String: Any])
        let custom = try XCTUnwrap(requestBodyMessage["custom"] as? [String: Any])
        XCTAssertEqual(custom["command"] as? String, "giphy")
        XCTAssertEqual(custom["args"] as? String, "hello")
        XCTAssertEqual(custom["key"] as? String, "value")
    }

    func test_updateDraft_whenMixedLocalAndRemoteAttachments_preservesAllAttachments() throws {
        let channelId = ChannelId.unique
        let text = "Draft with local and remote attachments"
        try savePreExistingData(channelId: channelId, threadId: nil)

        let remoteURL = URL(string: "https://getstream.io/remote.pdf")!
        let remoteAttachment = AnyAttachmentPayload(
            payload: FileAttachmentPayload(
                title: "remote.pdf",
                assetRemoteURL: remoteURL,
                file: .init(type: .pdf, size: 1024, mimeType: "application/pdf"),
                extraData: nil
            )
        )
        let attachments: [AnyAttachmentPayload] = [.mockImage, .mockFile, remoteAttachment]

        nonisolated(unsafe) var savedDraft: DraftMessage?
        let completionCalled = expectation(description: "completion called")
        repository.updateDraft(
            for: channelId,
            threadId: nil,
            text: text,
            isSilent: false,
            showReplyInChannel: false,
            command: nil,
            arguments: nil,
            attachments: attachments,
            mentionedUserIds: [],
            quotedMessageId: nil,
            extraData: [:]
        ) { result in
            XCTAssertNil(result.error)
            savedDraft = result.value
            completionCalled.fulfill()
        }

        wait(for: [apiClient.request_expectation], timeout: defaultTimeout)

        let requestBodyMessage = try XCTUnwrap(apiClient.request_endpoint?.bodyAsDictionary()["message"] as? [String: Any])
        let requestDraftId = try XCTUnwrap(requestBodyMessage["id"] as? String)
        let requestAttachments = try XCTUnwrap(requestBodyMessage["attachments"] as? [[String: Any]])
        XCTAssertEqual(requestAttachments.count, 1)

        let serverDraftPayload = DraftPayload.dummy(
            cid: channelId,
            channelPayload: .dummy(cid: channelId),
            message: .dummy(
                id: requestDraftId,
                text: text,
                attachments: [.file(title: "remote.pdf", assetURL: remoteURL)]
            )
        )
        apiClient.test_simulateResponse(.success(CreateDraftResponse.dummy(draft: serverDraftPayload)))

        wait(for: [completionCalled], timeout: defaultTimeout)

        let draft = try XCTUnwrap(savedDraft)
        XCTAssertEqual(draft.attachments.count, 3)
        XCTAssertEqual(
            draft.attachments.compactMap { $0.uploadingState?.localFileURL },
            [AnyAttachmentPayload.mockImage.localFileURL, AnyAttachmentPayload.mockFile.localFileURL]
        )
        let restoredRemote = try XCTUnwrap(
            draft.attachments.last?.attachment(payloadType: FileAttachmentPayload.self)
        )
        XCTAssertEqual(restoredRemote.assetURL, remoteURL)
        XCTAssertNil(restoredRemote.uploadingState)
    }

    func test_updateDraft_whenFailure() {
        let channelId = ChannelId.unique
        let text = "Draft message"
        
        let completionCalled = expectation(description: "completion called")
        repository.updateDraft(
            for: channelId,
            threadId: nil,
            text: text,
            isSilent: false,
            showReplyInChannel: false,
            command: nil,
            arguments: nil,
            attachments: [],
            mentionedUserIds: [],
            quotedMessageId: nil,
            extraData: [:]
        ) { result in
            XCTAssertNotNil(result.error)
            completionCalled.fulfill()
        }
        
        let error = TestError()
        apiClient.test_simulateResponse(Result<CreateDraftResponse, Error>.failure(error))

        wait(for: [completionCalled], timeout: defaultTimeout)
    }
    
    // MARK: - Get Draft Tests
    
    func test_getDraft_whenSuccessful() throws {
        let channelId = ChannelId.unique
        let threadId: MessageId = .unique
        try savePreExistingData(channelId: channelId, threadId: threadId)

        let draftPayload = DraftPayload.dummy(
            cid: channelId,
            channelPayload: .dummy(cid: channelId),
            parentId: threadId
        )
        
        let completionCalled = expectation(description: "completion called")
        repository.getDraft(for: channelId, threadId: threadId) { result in
            XCTAssertNil(result.error)
            completionCalled.fulfill()
        }
        
        apiClient.test_simulateResponse(.success(DraftPayloadResponse(draft: draftPayload)))

        wait(for: [completionCalled], timeout: defaultTimeout)
        
        let referenceEndpoint: Endpoint<DraftPayloadResponse> = .getDraft(type: channelId.type.rawValue, id: channelId.id, parentId: threadId)
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(referenceEndpoint))
    }
    
    func test_getDraft_whenFailure() {
        let channelId = ChannelId.unique
        let threadId: MessageId? = nil
        
        let completionCalled = expectation(description: "completion called")
        repository.getDraft(for: channelId, threadId: threadId) { result in
            XCTAssertNotNil(result.error)
            completionCalled.fulfill()
        }
        
        let error = TestError()
        apiClient.test_simulateResponse(Result<DraftPayloadResponse, Error>.failure(error))

        wait(for: [completionCalled], timeout: defaultTimeout)
    }
    
    // MARK: - Delete Draft Tests
    
    func test_deleteDraft_whenSuccessful() {
        let channelId = ChannelId.unique
        let threadId: MessageId? = .unique
        
        let completionCalled = expectation(description: "completion called")
        repository.deleteDraft(for: channelId, threadId: threadId) { error in
            XCTAssertNil(error)
            completionCalled.fulfill()
        }
        
        apiClient.test_simulateResponse(Result<EmptyResponse, Error>.success(.init()))
        
        wait(for: [completionCalled], timeout: defaultTimeout)
        
        let referenceEndpoint: Endpoint<EmptyResponse> = .deleteDraft(type: channelId.type.rawValue, id: channelId.id, parentId: threadId)
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(referenceEndpoint))
    }
    
    func test_deleteDraft_whenFailure() {
        let channelId = ChannelId.unique
        let threadId: MessageId? = nil
        
        let completionCalled = expectation(description: "completion called")
        repository.deleteDraft(for: channelId, threadId: threadId) { error in
            XCTAssertNotNil(error)
            completionCalled.fulfill()
        }
        
        let error = TestError()
        apiClient.test_simulateResponse(Result<EmptyResponse, Error>.failure(error))
        
        wait(for: [completionCalled], timeout: defaultTimeout)
    }

    private func savePreExistingData(channelId: ChannelId, threadId: MessageId?) throws {
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: .dummy(userId: .unique, role: .user))
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: channelId)))
            if let threadId {
                try session.saveMessage(payload: .dummy(messageId: threadId, cid: channelId), syncOwnReactions: false, cache: nil)
            }
        }
    }
}
