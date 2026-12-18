//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import CoreData
@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class MessageUpdater_Tests: XCTestCase {
    var webSocketClient: WebSocketClient_Mock!
    var apiClient: APIClient_Spy!
    var database: DatabaseContainer_Spy!
    var messageRepository: MessageRepository_Mock!
    var paginationStateHandler: MessagesPaginationStateHandler_Mock!
    var messageUpdater: MessageUpdater!

    // MARK: Setup

    override func setUp() {
        super.setUp()

        webSocketClient = WebSocketClient_Mock()
        apiClient = APIClient_Spy()
        database = DatabaseContainer_Spy()
        messageRepository = MessageRepository_Mock(database: database, apiClient: apiClient)
        paginationStateHandler = MessagesPaginationStateHandler_Mock()
        messageUpdater = MessageUpdater(
            isLocalStorageEnabled: true,
            messageRepository: messageRepository,
            database: database,
            apiClient: apiClient
        )
    }

    override func tearDown() {
        super.tearDown()
        apiClient.cleanUp()
        messageRepository.clear()

        AssertAsync {
            Assert.canBeReleased(&messageRepository)
            Assert.canBeReleased(&messageUpdater)
            Assert.canBeReleased(&webSocketClient)
            Assert.canBeReleased(&apiClient)
            Assert.canBeReleased(&database)
            Assert.canBeReleased(&paginationStateHandler)
        }
    }

    func recreateUpdater(isLocalStorageEnabled: Bool) {
        messageUpdater = MessageUpdater(
            isLocalStorageEnabled: isLocalStorageEnabled,
            messageRepository: messageRepository,
            database: database,
            apiClient: apiClient
        )
    }

    // MARK: Edit message

    func test_editMessage_propagates_CurrentUserDoesNotExist_Error() throws {
        // Simulate `editMessage(messageId:, text:)` call
        let completionResult = try waitFor {
            messageUpdater.editMessage(
                messageId: .unique,
                text: .unique,
                skipEnrichUrl: false,
                skipPush: false,
                restrictedVisibility: [],
                completion: $0
            )
        }

        // Assert `CurrentUserDoesNotExist` is received
        XCTAssertTrue(completionResult.error is ClientError.CurrentUserDoesNotExist)
    }

    func test_editMessage_propagates_MessageDoesNotExist_Error() throws {
        // Create current user is the database
        try database.createCurrentUser()

        // Simulate `editMessage(messageId:, text:)` call
        let completionResult = try waitFor {
            messageUpdater.editMessage(
                messageId: .unique,
                text: .unique,
                skipEnrichUrl: false,
                skipPush: false,
                restrictedVisibility: [],
                completion: $0
            )
        }

        // Assert `MessageDoesNotExist` is received
        XCTAssertTrue(completionResult.error is ClientError.MessageDoesNotExist)
    }

    func test_editMessage_updatesLocalMessageCorrectly() throws {
        let pairs: [(LocalMessageState?, LocalMessageState?)] = [
            (nil, .pendingSync),
            (.pendingSync, .pendingSync),
            (.syncingFailed, .pendingSync),
            (.deletingFailed, .pendingSync),
            (.pendingSend, .pendingSend),
            (.sendingFailed, .pendingSend)
        ]

        for (initialState, expectedState) in pairs {
            let currentUserId: UserId = .unique
            let messageId: MessageId = .unique
            let updatedText: String = .unique

            // Flush the database
            let exp = expectation(description: "removeAllData completion")
            database.removeAllData { error in
                if let error = error {
                    XCTFail("removeAllData failed with \(error)")
                }
                exp.fulfill()
            }
            wait(for: [exp], timeout: defaultTimeout)

            // Create current user is the database
            try database.createCurrentUser(id: currentUserId)

            // Create a new message in the database
            try database.createMessage(
                id: messageId,
                authorId: currentUserId,
                updatedAt: .distantPast,
                localState: initialState
            )

            // Load the message
            let message = try XCTUnwrap(database.viewContext.message(id: messageId))
            let originalMessageUpdatedAt = message.updatedAt

            // Create a new message quoting the message that will be edited
            let quotingMessageId = MessageId.unique
            try database.createMessage(id: quotingMessageId, authorId: currentUserId, quotedMessageId: messageId)

            // Edit created message with new text
            let completionResult = try waitFor {
                messageUpdater.editMessage(
                    messageId: messageId,
                    text: updatedText,
                    skipEnrichUrl: true,
                    skipPush: false,
                    restrictedVisibility: [],
                    completion: $0
                )
            }

            // Load the edited message
            let editedMessage = try XCTUnwrap(database.viewContext.message(id: messageId))

            // Load the message quoting the edited message
            let quotingMessage = try XCTUnwrap(database.viewContext.message(id: quotingMessageId))

            // Assert completion is called without any error
            XCTAssertNil(completionResult.error)
            // Assert message still has expected local state
            XCTAssertEqual(message.localMessageState, expectedState)
            // Assert message text is updated correctly
            XCTAssertEqual(message.text, updatedText)
            // The quoting message should have the same updatedAt so that it triggers a DB Update
            XCTAssertEqual(editedMessage.updatedAt, quotingMessage.updatedAt)
            // The edited message should have a different updatedAt than the original one
            XCTAssertTrue(editedMessage.updatedAt != originalMessageUpdatedAt)
            // The edited message should have the skipEnrichUrl updated.
            XCTAssertEqual(editedMessage.skipEnrichUrl, true)
        }
    }

    func test_editMessage_updatesMentionsCorrectly() throws {
        let currentUserId: UserId = .unique
        let messageId: MessageId = .unique
        let cid: ChannelId = .unique
        let mentionedUserId: UserId = .unique
        let updatedText: String = .unique

        let exp = expectation(description: "removeAllData completion")
        database.removeAllData { error in
            if let error = error {
                XCTFail("removeAllData failed with \(error)")
            }
            exp.fulfill()
        }
        wait(for: [exp], timeout: defaultTimeout)

        try database.createCurrentUser(id: currentUserId)
        try database.createChannel(cid: cid, withMessages: false)
        try database.createUser(id: mentionedUserId)
        try database.createMessage(id: messageId, authorId: currentUserId, cid: cid)

        let completionResult = try waitFor {
            messageUpdater.editMessage(
                messageId: messageId,
                text: updatedText,
                skipEnrichUrl: false,
                skipPush: false,
                mentionedUserIds: [mentionedUserId],
                mentionedHere: true,
                mentionedChannel: true,
                restrictedVisibility: [],
                completion: $0
            )
        }

        XCTAssertNil(completionResult.error)

        let editedMessageDTO = try XCTUnwrap(database.viewContext.message(id: messageId))
        XCTAssertEqual(editedMessageDTO.mentionedUserIds, [mentionedUserId])
        XCTAssertEqual(editedMessageDTO.mentionedUsers.map(\.id), [mentionedUserId])
        XCTAssertTrue(editedMessageDTO.mentionedHere)
        XCTAssertTrue(editedMessageDTO.mentionedChannel)

        let requestBody = editedMessageDTO.asMessageRequest()
        XCTAssertEqual(requestBody.mentionedUsers, [mentionedUserId])
        XCTAssertEqual(requestBody.mentionedHere, true)
        XCTAssertEqual(requestBody.mentionedChannel, true)

        let editedMessage = try editedMessageDTO.asModel()
        XCTAssertEqual(editedMessage.mentionedUsers.map(\.id), [mentionedUserId])
        XCTAssertTrue(editedMessage.mentionedHere)
        XCTAssertTrue(editedMessage.mentionedChannel)
    }

    func test_editMessage_whenMentionsNotProvided_preservesExistingMentions() throws {
        let currentUserId: UserId = .unique
        let messageId: MessageId = .unique
        let cid: ChannelId = .unique
        let mentionedUserId: UserId = .unique
        let updatedText: String = .unique

        let exp = expectation(description: "removeAllData completion")
        database.removeAllData { error in
            if let error = error {
                XCTFail("removeAllData failed with \(error)")
            }
            exp.fulfill()
        }
        wait(for: [exp], timeout: defaultTimeout)

        try database.createCurrentUser(id: currentUserId)
        try database.createChannel(cid: cid, withMessages: false)
        try database.createUser(id: mentionedUserId)
        try database.writeSynchronously { session in
            let messageDTO = try session.createNewMessage(
                in: cid,
                messageId: messageId,
                text: .unique,
                pinning: nil,
                command: nil,
                arguments: nil,
                parentMessageId: nil,
                attachments: [],
                mentionedUserIds: [mentionedUserId],
                showReplyInChannel: false,
                isSilent: false,
                isSystem: false,
                quotedMessageId: nil,
                createdAt: nil,
                skipPush: false,
                skipEnrichUrl: false,
                poll: nil,
                location: nil,
                restrictedVisibility: [],
                extraData: [:]
            )
            messageDTO.mentionedHere = true
            messageDTO.mentionedChannel = true
        }

        let completionResult = try waitFor {
            messageUpdater.editMessage(
                messageId: messageId,
                text: updatedText,
                skipEnrichUrl: false,
                skipPush: false,
                restrictedVisibility: [],
                completion: $0
            )
        }

        XCTAssertNil(completionResult.error)

        let editedMessageDTO = try XCTUnwrap(database.viewContext.message(id: messageId))
        XCTAssertEqual(editedMessageDTO.mentionedUserIds, [mentionedUserId])
        XCTAssertTrue(editedMessageDTO.mentionedHere)
        XCTAssertTrue(editedMessageDTO.mentionedChannel)
    }

    func test_editMessage_whenBounced_shouldResendMessage() throws {
        let currentUserId: UserId = .unique
        let messageId: MessageId = .unique
        let updatedText: String = .unique

        // Flush the database
        let exp = expectation(description: "removeAllData completion")
        database.removeAllData { error in
            if let error = error {
                XCTFail("removeAllData failed with \(error)")
            }
            exp.fulfill()
        }
        wait(for: [exp], timeout: defaultTimeout)

        // Create current user is the database
        try database.createCurrentUser(id: currentUserId)

        // Create a new bounced message in the database
        let channelId = ChannelId.unique
        try database.writeSynchronously { session in
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: channelId)))
            try session.saveMessage(
                payload: .dummy(
                    messageId: messageId,
                    cid: channelId,
                    moderation: .init(
                        action: MessageModerationAction.bounce.rawValue,
                        originalText: ""
                    )
                ),
                syncOwnReactions: false,
                cache: nil
            )
        }

        // Load the message
        let message = try XCTUnwrap(database.viewContext.message(id: messageId))

        // Edit created message with new text
        let completionResult = try waitFor {
            messageUpdater.editMessage(
                messageId: messageId,
                text: updatedText,
                skipEnrichUrl: false,
                skipPush: false,
                restrictedVisibility: [],
                completion: $0
            )
        }

        // Load the edited message
        _ = try XCTUnwrap(database.viewContext.message(id: messageId))

        // Assert completion is called without any error
        XCTAssertNil(completionResult.error)
        // Assert message still has expected local state
        XCTAssertEqual(message.localMessageState, .pendingSend)
        // Assert message text is updated correctly
        XCTAssertEqual(message.text, updatedText)
    }

    func test_editMessage_propogatesMessageEditingError_ifLocalStateIsInvalidForEditing() throws {
        let invalidStates: [LocalMessageState] = [
            .deleting,
            .sending,
            .syncing
        ]

        for state in invalidStates {
            let currentUserId: UserId = .unique
            let messageId: MessageId = .unique
            let initialText: String = .unique
            let updatedText: String = .unique

            // Flush the database
            let exp = expectation(description: "removeAllData completion")
            database.removeAllData { error in
                if let error = error {
                    XCTFail("removeAllData failed with \(error)")
                }
                exp.fulfill()
            }
            wait(for: [exp], timeout: defaultTimeout)

            // Create current user is the database
            try database.createCurrentUser(id: currentUserId)

            // Create a new message in the database
            try database.createMessage(id: messageId, authorId: currentUserId, text: initialText, localState: state)

            // Edit created message with new text
            let completionResult = try waitFor {
                messageUpdater.editMessage(
                    messageId: messageId,
                    text: updatedText,
                    skipEnrichUrl: false,
                    skipPush: false,
                    restrictedVisibility: [],
                    completion: $0
                )
            }

            // Load the message
            let message = try XCTUnwrap(database.viewContext.message(id: messageId))
            let extraData = try XCTUnwrap(
                message.extraData
                    .map { try? JSONDecoder.default.decode([String: RawJSON].self, from: $0) }
            )

            // Assert `MessageEditing` error is received
            XCTAssertTrue(completionResult.error is ClientError.MessageEditing)
            // Assert message stays in the same state
            XCTAssertEqual(message.localMessageState, state)
            // Assert message's text stays the same
            XCTAssertEqual(message.text, initialText)
            // Assert message's extra data stays the same
            XCTAssertEqual(extraData, [:])
        }
    }

    func test_editMessage_updatesLocalMessageCorrectlyWithExtraData() throws {
        let currentUserId: UserId = .unique
        let messageId: MessageId = .unique
        let updatedText: String = .unique
        let extraData: [String: RawJSON] = ["custom": .number(0)]
        let updatedExtraData: [String: RawJSON] = ["custom": .number(1)]

        // Create current user is the database
        try database.createCurrentUser(id: currentUserId)

        // Create a new message in the database
        try database.createMessage(id: messageId, authorId: currentUserId, extraData: extraData)
        let createdMessage = try XCTUnwrap(database.viewContext.message(id: messageId))

        let encodedCreatedExtraData = try XCTUnwrap(
            createdMessage.extraData
                .map { try? JSONDecoder.default.decode([String: RawJSON].self, from: $0) }
        )
        // Assert message's extra data is updated
        XCTAssertEqual(encodedCreatedExtraData, extraData)

        // Edit created message with new text
        let completionResult = try waitFor {
            messageUpdater.editMessage(
                messageId: messageId,
                text: updatedText,
                skipEnrichUrl: false,
                skipPush: false,
                restrictedVisibility: [],
                extraData: updatedExtraData,
                completion: $0
            )
        }

        // Load the message
        let message = try XCTUnwrap(database.viewContext.message(id: messageId))
        let encodedExtraData = try XCTUnwrap(
            message.extraData
                .map { try? JSONDecoder.default.decode([String: RawJSON].self, from: $0) }
        )

        // Assert completion is called without any error
        XCTAssertNil(completionResult.error)
        // Assert message's extra data is updated
        XCTAssertEqual(encodedExtraData, updatedExtraData)
    }

    func test_editMessage_doesntUpdatesLocalMessageIfExtraDataAreNil() throws {
        let currentUserId: UserId = .unique
        let messageId: MessageId = .unique
        let updatedText: String = .unique
        let extraData: [String: RawJSON] = ["custom": .number(0)]

        // Create current user is the database
        try database.createCurrentUser(id: currentUserId)

        // Create a new message in the database
        try database.createMessage(id: messageId, authorId: currentUserId, extraData: extraData)
        let createdMessage = try XCTUnwrap(database.viewContext.message(id: messageId))

        let encodedCreatedExtraData = try XCTUnwrap(
            createdMessage.extraData
                .map { try? JSONDecoder.default.decode([String: RawJSON].self, from: $0) }
        )
        // Assert message's extra data is updated
        XCTAssertEqual(encodedCreatedExtraData, extraData)

        // Edit created message with new text
        let completionResult = try waitFor {
            messageUpdater.editMessage(
                messageId: messageId,
                text: updatedText,
                skipEnrichUrl: false,
                skipPush: false,
                restrictedVisibility: [],
                extraData: nil,
                completion: $0
            )
        }

        // Load the message
        let message = try XCTUnwrap(database.viewContext.message(id: messageId))
        let encodedExtraData = try XCTUnwrap(
            message.extraData
                .map { try? JSONDecoder.default.decode([String: RawJSON].self, from: $0) }
        )

        // Assert completion is called without any error
        XCTAssertNil(completionResult.error)
        // Assert message's extra data is updated
        XCTAssertEqual(encodedExtraData, extraData)
    }

    func test_editMessage_updatesAttachments() throws {
        let currentUserId: UserId = .unique
        let messageId: MessageId = .unique
        let updatedText: String = .unique
        let originalAttachmentTypes: [AttachmentType] = [.audio, .file]
        let updatedAttachmentsTypes: [AttachmentType] = [.voiceRecording, .image]

        // Create current user is the database
        try database.createCurrentUser(id: currentUserId)

        // Create a new message in the database
        try database.createMessage(
            id: messageId,
            authorId: currentUserId,
            attachments: originalAttachmentTypes.map { MessageAttachmentPayload.dummy(type: $0) }
        )
        let createdMessage = try XCTUnwrap(database.viewContext.message(id: messageId))
        let databaseAttachmentTypes = createdMessage.attachments.map(\.attachmentType)

        XCTAssertEqual(databaseAttachmentTypes.sorted { $0.rawValue < $1.rawValue }, originalAttachmentTypes.sorted { $0.rawValue < $1.rawValue })

        // Edit created message with new attaachments
        let completionResult = try waitFor {
            messageUpdater.editMessage(
                messageId: messageId,
                text: updatedText,
                skipEnrichUrl: false,
                skipPush: false,
                attachments: updatedAttachmentsTypes.map { AnyAttachmentPayload.mock(type: $0) },
                restrictedVisibility: [],
                completion: $0
            )
        }

        // Load the message
        let message = try XCTUnwrap(database.viewContext.message(id: messageId))
        let updatedDatabaseAttachmentTypes = message.attachments.map(\.attachmentType)

        // Assert completion is called without any error
        XCTAssertNil(completionResult.error)
        // Assert message's attachments are updated
        XCTAssertEqual(updatedDatabaseAttachmentTypes.sorted { $0.rawValue < $1.rawValue }, updatedAttachmentsTypes.sorted { $0.rawValue < $1.rawValue })
    }

    // MARK: Delete message

    func test_deleteMessage_sendsCorrectAPICall_ifMessageDoesNotExistLocally() throws {
        let messageId: MessageId = .unique

        // Create current user in the database
        try database.createCurrentUser()

        // Simulate `deleteMessage(messageId:)` call
        messageUpdater.deleteMessage(messageId: messageId, hard: false)

        // Assert correct endpoint is called
        let expectedEndpoint: Endpoint<DeleteMessageResponse> = .deleteMessage(id: messageId, hard: false, deleteForMe: nil)
        AssertAsync.willBeEqual(apiClient.request_endpoint, AnyEndpoint(expectedEndpoint))
    }

    func test_deleteMessage_propogatesRequestError() throws {
        let messageId: MessageId = .unique

        // Create current user in the database
        try database.createCurrentUser()

        // Simulate `deleteMessage(messageId:)` call
        nonisolated(unsafe) var completionCalledError: Error?
        messageUpdater.deleteMessage(messageId: messageId, hard: false) {
            completionCalledError = $0
        }

        // Assert correct endpoint is called
        let expectedEndpoint: Endpoint<DeleteMessageResponse> = .deleteMessage(id: messageId, hard: false, deleteForMe: nil)
        AssertAsync.willBeEqual(apiClient.request_endpoint, AnyEndpoint(expectedEndpoint))

        // Simulate API response with error
        let testError = TestError()
        let response: Result<DeleteMessageResponse, Error> = .failure(testError)
        apiClient.test_simulateResponse(response)

        // Assert completion is called without any error
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
    }

    func test_deleteMessage_propogatesDatabaseError_beforeAPICall() throws {
        // Update database container to throw the error on write
        let databaseError = TestError()
        database.write_errorResponse = databaseError

        // Simulate `deleteMessage(messageId:)` call
        let completionError = try waitFor {
            messageUpdater.deleteMessage(messageId: .unique, hard: false, completion: $0)
        }

        // Assert database error is propagated
        XCTAssertEqual(completionError as? TestError, databaseError)
    }

    func test_deleteMessage_propogatesDatabaseError_afterAPICall() throws {
        let messageId: MessageId = .unique

        // Create current user in the database
        try database.createCurrentUser()

        // Simulate `deleteMessage(messageId:)` call
        nonisolated(unsafe) var completionCalledError: Error?
        let expectation = self.expectation(description: "Delete message completion")
        messageUpdater.deleteMessage(messageId: messageId, hard: false) {
            completionCalledError = $0
            expectation.fulfill()
        }

        // Assert correct endpoint is called
        let expectedEndpoint: Endpoint<DeleteMessageResponse> = .deleteMessage(id: messageId, hard: false, deleteForMe: nil)
        AssertAsync.willBeEqual(apiClient.request_endpoint, AnyEndpoint(expectedEndpoint))

        // Update database container to throw the error on write
        let databaseError = TestError()
        messageRepository.saveSuccessfullyDeletedMessageError = databaseError

        // Simulate API response with success
        let response: Result<DeleteMessageResponse, Error> =
            .success(.init(message: .dummy(messageId: .unique, authorUserId: .unique)))
        apiClient.test_simulateResponse(response)

        waitForExpectations(timeout: defaultTimeout, handler: nil)
        // Assert database error is propagated
        XCTAssertEqual(completionCalledError as? TestError, databaseError)
    }

    func test_deleteMessage_whenIsLocalOnly_shouldNotCallAPI_shouldHardDelete() throws {
        recreateUpdater(isLocalStorageEnabled: true)

        let currentUserId: UserId = .unique
        let messageId: MessageId = .unique

        // Flush the database
        let exp = expectation(description: "removeAllData completion")
        database.removeAllData { error in
            if let error = error {
                XCTFail("removeAllData failed with \(error)")
            }
            exp.fulfill()
        }
        wait(for: [exp], timeout: defaultTimeout)

        // Create current user in the database
        try database.createCurrentUser(id: currentUserId)

        // Create a new message in the database
        try database.createMessage(id: messageId, authorId: currentUserId, type: .ephemeral)

        let expectation = expectation(description: "deleteMessage")

        // Simulate `deleteMessage(messageId:)` call
        messageUpdater.deleteMessage(messageId: messageId, hard: false) { error in
            XCTAssertNil(error)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: defaultTimeout)
        let message = try XCTUnwrap(database.viewContext.message(id: messageId))

        XCTAssertNotNil(message.deletedAt)
        XCTAssertEqual(message.type, MessageType.deleted.rawValue)
        XCTAssertEqual(message.isHardDeleted, true)
        XCTAssertNil(apiClient.request_endpoint)
    }

    func test_deleteMessage_updatesMessageStateCorrectly() throws {
        let currentUserId: UserId = .unique
        let messageId: MessageId = .unique

        let pairs: [(Result<DeleteMessageResponse, Error>, LocalMessageState?)] = [
            (.success(.init(message: .dummy(messageId: messageId, authorUserId: currentUserId))), nil),
            (.failure(TestError()), .deletingFailed)
        ]

        for (networkResult, expectedState) in pairs {
            messageRepository.clear()

            // Flush the database
            let exp = expectation(description: "removeAllData completion")
            database.removeAllData { error in
                if let error = error {
                    XCTFail("removeAllData failed with \(error)")
                }
                exp.fulfill()
            }
            wait(for: [exp], timeout: defaultTimeout)

            // Create current user in the database
            try database.createCurrentUser(id: currentUserId)

            // Create message authored by current user in the database
            try database.createMessage(id: messageId, authorId: currentUserId)

            // Simulate `deleteMessage(messageId:)` call
            let expectation = XCTestExpectation()
            messageUpdater.deleteMessage(messageId: messageId, hard: false) { _ in
                expectation.fulfill()
            }
            // Assert message's local state becomes `deleting` after waiting the first DB call to finish
            AssertAsync.willBeEqual(.deleting, database.viewContext.message(id: messageId)?.localMessageState)

            // Simulate API response
            AssertAsync.willBeTrue(apiClient.request_completion != nil)
            apiClient.test_simulateResponse(networkResult)

            wait(for: [expectation], timeout: defaultTimeout)

            // Assert message's local state becomes expected
            if expectedState == nil {
                XCTAssertCall("saveSuccessfullyDeletedMessage(message:completion:)", on: messageRepository, times: 1)
            } else {
                XCTAssertNotCall("saveSuccessfullyDeletedMessage(message:completion:)", on: messageRepository)
            }
        }
    }

    func test_deleteMessage_whenHardDelete_whenSuccess_removesFromDatabase() throws {
        let currentUserId: UserId = .unique
        let messageId: MessageId = .unique

        // Flush the database
        let exp = expectation(description: "removeAllData completion")
        database.removeAllData { error in
            if let error = error {
                XCTFail("removeAllData failed with \(error)")
            }
            exp.fulfill()
        }
        wait(for: [exp], timeout: defaultTimeout)

        // Create current user in the database
        try database.createCurrentUser(id: currentUserId)

        // Create message authored by current user in the database
        try database.createMessage(id: messageId, authorId: currentUserId)

        // Simulate `deleteMessage(messageId:)` call
        messageUpdater.deleteMessage(messageId: messageId, hard: true)

        // Load the message
        let message = try XCTUnwrap(database.viewContext.message(id: messageId))

        // Assert message's local state becomes `deleting`
        AssertAsync.willBeEqual(message.localMessageState, .deleting)

        // The message is marked has being hard deleted
        XCTAssertEqual(message.isHardDeleted, true)

        // Simulate API response
        let networkResult: Result<DeleteMessageResponse, Error> = .success(
            .init(message: .dummy(messageId: messageId, authorUserId: currentUserId))
        )
        apiClient.test_simulateResponse(networkResult)

        // Message will be marked for delete
        XCTAssertCall("saveSuccessfullyDeletedMessage(message:completion:)", on: messageRepository, times: 1)
    }

    func test_deleteMessage_whenHardDelete_whenFailure_resetsIsHardDelete() throws {
        let currentUserId: UserId = .unique
        let messageId: MessageId = .unique

        // Flush the database
        let exp = expectation(description: "removeAllData completion")
        database.removeAllData { error in
            if let error = error {
                XCTFail("removeAllData failed with \(error)")
            }
            exp.fulfill()
        }
        wait(for: [exp], timeout: defaultTimeout)

        // Create current user in the database
        try database.createCurrentUser(id: currentUserId)

        // Create message authored by current user in the database
        try database.createMessage(id: messageId, authorId: currentUserId)

        // Simulate `deleteMessage(messageId:)` call
        messageUpdater.deleteMessage(messageId: messageId, hard: true)

        // Load the message
        let message = try XCTUnwrap(database.viewContext.message(id: messageId))

        // Assert message's local state becomes `deleting`
        AssertAsync.willBeEqual(message.localMessageState, .deleting)

        // The message is marked has being hard deleted
        XCTAssertEqual(message.isHardDeleted, true)

        // Simulate API response
        let networkResult: Result<DeleteMessageResponse, Error> = .failure(TestError())
        apiClient.test_simulateResponse(networkResult)

        // Local message state is set to deleting failed
        AssertAsync.willBeEqual(message.localMessageState, .deletingFailed)

        // isHardDelete state is reset
        let messageAfterHardDelete = database.viewContext.message(id: messageId)
        XCTAssertEqual(messageAfterHardDelete?.isHardDeleted, false)
    }

    func test_deleteBouncedMessage_isDeletedLocally_whenLocalStateIsSendingFailed() throws {
        let currentUserId: UserId = .unique
        let messageId: MessageId = .unique

        // Flush the database
        let exp = expectation(description: "removeAllData completion")
        database.removeAllData { error in
            if let error = error {
                XCTFail("removeAllData failed with \(error)")
            }
            exp.fulfill()
        }
        wait(for: [exp], timeout: defaultTimeout)

        // Create current user in the database
        try database.createCurrentUser(id: currentUserId)

        // Create message authored by current user in the database
        try database.createMessage(id: messageId, authorId: currentUserId)

        // Simulate message on a state where it failed to be sent due to moderation
        try database.writeSynchronously { session in
            guard let messageDTO = session.message(id: messageId) else { return }

            messageDTO.moderationDetails = MessageModerationDetailsDTO.create(
                from: .dummy(originalText: "", action: MessageModerationAction.bounce.rawValue),
                context: self.database.writableContext
            )
            messageDTO.localMessageState = .sendingFailed
        }

        // Simulate `deleteMessage(messageId:)` call
        messageUpdater.deleteMessage(messageId: messageId, hard: false)

        // Load the message
        let message = try XCTUnwrap(database.viewContext.message(id: messageId))

        // Assert Bounced Message Gets locally deleted
        AssertAsync.willBeEqual(message.type, MessageType.deleted.rawValue)

        // The message is marked has being hard deleted
        XCTAssertEqual(message.isHardDeleted, true)
    }

    func test_deleteBouncedMessage_isNotDeletedLocally_whenLocalStateIsNotSendingFailed() throws {
        let currentUserId: UserId = .unique
        let messageId: MessageId = .unique

        // Flush the database
        let exp = expectation(description: "removeAllData completion")
        database.removeAllData { error in
            if let error = error {
                XCTFail("removeAllData failed with \(error)")
            }
            exp.fulfill()
        }
        wait(for: [exp], timeout: defaultTimeout)

        // Create current user in the database
        try database.createCurrentUser(id: currentUserId)

        // Create message authored by current user in the database
        try database.createMessage(id: messageId, authorId: currentUserId)

        // Simulate message on a state where it failed to be sent due to moderation
        try database.writeSynchronously { session in
            guard let messageDTO = session.message(id: messageId) else { return }

            messageDTO.moderationDetails = MessageModerationDetailsDTO.create(
                from: .dummy(originalText: "", action: MessageModerationAction.bounce.rawValue),
                context: self.database.writableContext
            )
        }

        // Simulate `deleteMessage(messageId:)` call
        messageUpdater.deleteMessage(messageId: messageId, hard: false)

        // Load the message
        let message = try XCTUnwrap(database.viewContext.message(id: messageId))

        // Assert Bounced Message Does not get deleted locally
        AssertAsync.willBeEqual(message.type, MessageType.regular.rawValue)
    }

    func test_deleteMessage_withDeleteForMe_sendsCorrectAPICall() throws {
        let messageId: MessageId = .unique

        // Create current user in the database
        try database.createCurrentUser()

        // Simulate `deleteMessage(messageId:, hard:, deleteForMe:)` call
        messageUpdater.deleteMessage(messageId: messageId, hard: false, deleteForMe: true)

        // Assert correct endpoint is called
        let expectedEndpoint: Endpoint<DeleteMessageResponse> = .deleteMessage(id: messageId, hard: false, deleteForMe: true)
        AssertAsync.willBeEqual(apiClient.request_endpoint, AnyEndpoint(expectedEndpoint))
    }

    func test_deleteMessage_withDeleteForMeFalse_sendsCorrectAPICall() throws {
        let messageId: MessageId = .unique

        // Create current user in the database
        try database.createCurrentUser()

        // Simulate `deleteMessage(messageId:, hard:, deleteForMe:)` call
        messageUpdater.deleteMessage(messageId: messageId, hard: false, deleteForMe: false)

        // Assert correct endpoint is called
        let expectedEndpoint: Endpoint<DeleteMessageResponse> = .deleteMessage(id: messageId, hard: false, deleteForMe: false)
        AssertAsync.willBeEqual(apiClient.request_endpoint, AnyEndpoint(expectedEndpoint))
    }

    func test_deleteMessage_withDeleteForMeNil_sendsCorrectAPICall() throws {
        let messageId: MessageId = .unique

        // Create current user in the database
        try database.createCurrentUser()

        // Simulate `deleteMessage(messageId:, hard:, deleteForMe:)` call
        messageUpdater.deleteMessage(messageId: messageId, hard: false, deleteForMe: nil)

        // Assert correct endpoint is called
        let expectedEndpoint: Endpoint<DeleteMessageResponse> = .deleteMessage(id: messageId, hard: false, deleteForMe: nil)
        AssertAsync.willBeEqual(apiClient.request_endpoint, AnyEndpoint(expectedEndpoint))
    }

    // MARK: Message edit and delete windows

    func test_editMessage_whenEditWindowExpired_failsAndKeepsMessage() throws {
        let messageId: MessageId = .unique
        let initialText: String = .unique
        try createMessageOutsideWindows(id: messageId, text: initialText)

        let result = try waitFor {
            messageUpdater.editMessage(
                messageId: messageId,
                text: .unique,
                skipEnrichUrl: false,
                skipPush: false,
                restrictedVisibility: [],
                completion: $0
            )
        }

        XCTAssertTrue(result.error is ClientError.MessageEditWindowExpired)
        let state = try database.readSynchronously { session in
            (session.message(id: messageId)?.text, session.message(id: messageId)?.localMessageState)
        }
        XCTAssertEqual(state.0, initialText)
        XCTAssertNil(state.1)
    }

    func test_deleteMessage_whenDeleteWindowExpired_failsWithoutRequest() throws {
        let messageId: MessageId = .unique
        try createMessageOutsideWindows(id: messageId)

        let error = try waitFor { messageUpdater.deleteMessage(messageId: messageId, hard: false, completion: $0) }

        XCTAssertTrue(error is ClientError.MessageDeleteWindowExpired)
        XCTAssertNil(apiClient.request_endpoint)
        XCTAssertNil(try database.readSynchronously { $0.message(id: messageId)?.localMessageState })
    }

    func test_deleteMessage_whenDeleteForMe_ignoresDeleteWindow() throws {
        let messageId: MessageId = .unique
        try createMessageOutsideWindows(id: messageId)

        messageUpdater.deleteMessage(messageId: messageId, hard: false, deleteForMe: true)

        let expectedEndpoint: Endpoint<DeleteMessageResponse> = .deleteMessage(id: messageId, hard: false, deleteForMe: true)
        XCTAssertEqual(apiClient.waitForRequest(), AnyEndpoint(expectedEndpoint))
    }

    func test_deleteMessage_whenServerRefusesForDeleteWindow_restoresMessageAndFails() throws {
        let currentUserId: UserId = .unique
        let messageId: MessageId = .unique
        try database.createCurrentUser(id: currentUserId)
        try database.createMessage(id: messageId, authorId: currentUserId)

        let completionCalled = expectation(description: "completion called")
        nonisolated(unsafe) var completionError: Error?
        messageUpdater.deleteMessage(messageId: messageId, hard: false) {
            completionError = $0
            completionCalled.fulfill()
        }
        apiClient.waitForRequest()
        apiClient.test_simulateResponse(Result<DeleteMessageResponse, Error>.failure(messageWindowExpiredError))
        wait(for: [completionCalled], timeout: defaultTimeout)

        XCTAssertTrue(completionError is ClientError.MessageDeleteWindowExpired)
        XCTAssertNil(try database.readSynchronously { $0.message(id: messageId)?.localMessageState })
    }

    private var messageWindowExpiredError: ClientError {
        ClientError(with: APIError(code: 142, message: .unique, statusCode: 403))
    }

    /// Creates a message of the current user that is older than the channel's edit and delete windows.
    private func createMessageOutsideWindows(id: MessageId, text: String = .unique) throws {
        let currentUserId: UserId = .unique
        let cid: ChannelId = .unique
        try database.createCurrentUser(id: currentUserId)
        try database.createMessage(id: id, authorId: currentUserId, cid: cid, text: text)
        try database.writeSynchronously { session in
            session.message(id: id)?.createdAt = Date(timeIntervalSinceNow: -120).bridgeDate
            session.channel(cid: cid)?.config.messageEditWindow = 60
            session.channel(cid: cid)?.config.messageDeleteWindow = 60
        }
    }

    // MARK: Get message

    func test_getMessage_shouldForwardSuccess() {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let message = ChatMessage.unique

        messageRepository.getMessageResult = .success(message)
        // Simulate `getMessage(cid:, messageId:)` call
        nonisolated(unsafe) var result: Result<ChatMessage, Error>!
        let expectation = self.expectation(description: "getMessage completes")
        messageUpdater.getMessage(cid: cid, messageId: messageId) {
            result = $0
            expectation.fulfill()
        }

        waitForExpectations(timeout: defaultTimeout)
        XCTAssertEqual(result.value, message)
    }

    func test_getMessage_shouldForwardError() {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let error = ClientError.ConnectionError()

        messageRepository.getMessageResult = .failure(error)
        // Simulate `getMessage(cid:, messageId:)` call
        nonisolated(unsafe) var result: Result<ChatMessage, Error>!
        let expectation = self.expectation(description: "getMessage completes")
        messageUpdater.getMessage(cid: cid, messageId: messageId) {
            result = $0
            expectation.fulfill()
        }

        waitForExpectations(timeout: defaultTimeout)
        XCTAssertEqual(result.error, error)
    }

    // MARK: - Create new reply

    func test_createNewReply_savesMessageToDatabase() throws {
        // Prepare the current user and channel first
        let cid: ChannelId = .unique
        let currentUserId: UserId = .unique

        try database.createCurrentUser(id: currentUserId)
        try database.createChannel(cid: cid)

        // New reply message values
        let text: String = .unique
        let parentMessageId: MessageId = .unique
        let showReplyInChannel = true
        let isSilent = false
        let command: String = .unique
        let arguments: String = .unique
        let extraData: [String: RawJSON] = [:]

        let imageAttachmentEnvelope = AnyAttachmentPayload.mockImage
        let fileAttachmentEnvelope = AnyAttachmentPayload.mockFile
        let customAttachmentEnvelope = AnyAttachmentPayload(payload: TestAttachmentPayload.unique)
        let attachmentEnvelopes: [AnyAttachmentPayload] = [
            imageAttachmentEnvelope,
            fileAttachmentEnvelope,
            customAttachmentEnvelope
        ]
        let mentionedUserIds: [UserId] = [currentUserId]

        // Create new reply message
        let newMessage: ChatMessage = try waitFor { completion in
            messageUpdater.createNewReply(
                in: cid,
                messageId: .unique,
                text: text,
                pinning: MessagePinning(expirationDate: .unique),
                command: command,
                arguments: arguments,
                parentMessageId: parentMessageId,
                attachments: attachmentEnvelopes,
                mentionedUserIds: mentionedUserIds,
                showReplyInChannel: showReplyInChannel,
                isSilent: isSilent,
                quotedMessageId: nil,
                skipPush: true,
                skipEnrichUrl: false,
                extraData: extraData
            ) { result in
                if let newMessage = try? result.get() {
                    completion(newMessage)
                } else {
                    XCTFail("Saving the message failed.")
                }
            }
        }

        func id(for envelope: AnyAttachmentPayload) -> AttachmentId {
            .init(cid: cid, messageId: newMessage.id, index: attachmentEnvelopes.firstIndex(of: envelope)!)
        }

        let messageDTO: MessageDTO = try XCTUnwrap(database.viewContext.message(id: newMessage.id))
        XCTAssertEqual(messageDTO.skipPush, true)
        XCTAssertEqual(messageDTO.skipEnrichUrl, false)
        XCTAssertEqual(messageDTO.showInsideThread, true)
        XCTAssertEqual(messageDTO.mentionedUserIds, [currentUserId])

        let message: ChatMessage = try messageDTO.asModel()
        XCTAssertEqual(message.text, text)
        XCTAssertEqual(message.command, command)
        XCTAssertEqual(message.arguments, arguments)
        XCTAssertEqual(message.parentMessageId, parentMessageId)
        XCTAssertEqual(message.showReplyInChannel, showReplyInChannel)
        XCTAssertEqual(message.attachmentCounts.count, 3)
        XCTAssertEqual(message.imageAttachments, [imageAttachmentEnvelope.attachment(id: id(for: imageAttachmentEnvelope))])
        XCTAssertEqual(message.fileAttachments, [fileAttachmentEnvelope.attachment(id: id(for: fileAttachmentEnvelope))])
        XCTAssertEqual(
            message.attachments(payloadType: TestAttachmentPayload.self),
            [customAttachmentEnvelope.attachment(id: id(for: customAttachmentEnvelope))]
        )
        XCTAssertEqual(message.extraData, [:])
        XCTAssertEqual(message.localState, .pendingSend)
        XCTAssertTrue(message.isPinned)
        XCTAssertEqual(message.isSilent, isSilent)
    }

    func test_createNewMessage_propagatesErrorWhenSavingFails() throws {
        // Prepare the current user and channel first
        let cid: ChannelId = .unique
        let currentUserId: UserId = .unique

        try database.createCurrentUser(id: currentUserId)
        try database.createChannel(cid: cid)

        // Simulate the DB failing with `TestError`
        let testError = TestError()
        database.write_errorResponse = testError

        let result: Result<ChatMessage, Error> = try waitFor { completion in
            messageUpdater.createNewReply(
                in: .unique,
                messageId: .unique,
                text: .unique,
                pinning: nil,
                command: .unique,
                arguments: .unique,
                parentMessageId: .unique,
                attachments: [],
                mentionedUserIds: [.unique],
                showReplyInChannel: false,
                isSilent: false,
                quotedMessageId: nil,
                skipPush: false,
                skipEnrichUrl: false,
                extraData: [:]
            ) { completion($0) }
        }

        AssertResultFailure(result, testError)
    }

    // MARK: Load replies

    func test_loadReplies_makesCorrectAPICall() {
        let repliesPayload: MessageRepliesPayload = .init(messages: [
            .dummy(messageId: .unique, authorUserId: .unique)
        ])
        let messageId: MessageId = .unique
        let pagination: MessagesPagination = .init(pageSize: 25)

        // Simulate `loadReplies` call
        let exp = expectation(description: "load replies should complete")
        messageUpdater.loadReplies(cid: .unique, messageId: messageId, pagination: pagination, paginationStateHandler: paginationStateHandler) { _ in
            exp.fulfill()
        }

        XCTAssertEqual(paginationStateHandler.beginCallCount, 1)
        XCTAssertEqual(paginationStateHandler.beginCalledWith, pagination)
        XCTAssertEqual(paginationStateHandler.endCallCount, 0)

        // Assert correct endpoint is called
        let expectedEndpoint: Endpoint<MessageRepliesPayload> = .getReplies(
            parentId: messageId,
            limit: pagination.pageSize,
            idGte: nil,
            idGt: nil,
            idLte: nil,
            idLt: nil,
            idAround: nil,
            sort: nil,
            memberCustomInclude: nil
        )
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(expectedEndpoint))

        // Simulate API response with success
        apiClient.test_simulateResponse(Result<MessageRepliesPayload, Error>.success(repliesPayload))

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertEqual(paginationStateHandler.endCallCount, 1)
        XCTAssertEqual(paginationStateHandler.endCalledWith?.0, pagination)
        XCTAssertEqual(paginationStateHandler.endCalledWith?.1.value?.count, repliesPayload.messages.count)
    }

    func test_loadReplies_propagatesRequestError() {
        // Simulate `loadReplies` call
        nonisolated(unsafe) var completionCalledError: Error?
        messageUpdater.loadReplies(cid: .unique, messageId: .unique, pagination: .init(pageSize: 25), paginationStateHandler: paginationStateHandler) {
            completionCalledError = $0.error
        }

        // Simulate API response with failure
        let error = TestError()
        apiClient.test_simulateResponse(Result<MessageRepliesPayload, Error>.failure(error))

        // Assert the completion is called with the error
        AssertAsync.willBeEqual(completionCalledError as? TestError, error)
    }

    func test_loadReplies_propagatesDatabaseError() throws {
        let cid = ChannelId.unique
        let repliesPayload: MessageRepliesPayload = .init(messages: [
            .dummy(messageId: .unique, authorUserId: .unique, cid: cid)
        ])

        // Create channel in the database
        try database.createChannel(cid: cid)

        // Update database container to throw the error on write
        let testError = TestError()
        database.write_errorResponse = testError

        // Simulate `loadReplies` call
        nonisolated(unsafe) var completionCalledError: Error?
        messageUpdater.loadReplies(cid: cid, messageId: .unique, pagination: .init(pageSize: 25), paginationStateHandler: paginationStateHandler) {
            completionCalledError = $0.error
        }

        // Simulate API response with success
        apiClient.test_simulateResponse(Result<MessageRepliesPayload, Error>.success(repliesPayload))

        // Assert database error is propagated
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
    }

    func test_loadReplies_savesMessagesToDatabase_savedMessagesShouldAppearInsideThread() throws {
        let currentUserId: UserId = .unique
        let messageIds: [MessageId] = [.unique, .unique, .unique]
        let cid: ChannelId = .unique

        // Create current user in the database
        try database.createCurrentUser(id: currentUserId)

        // Create channel in the database
        try database.createChannel(cid: cid)

        // Simulate `loadReplies` call
        nonisolated(unsafe) var completionCalled = false
        messageUpdater.loadReplies(cid: cid, messageId: .unique, pagination: .init(pageSize: 25), paginationStateHandler: paginationStateHandler) { _ in
            completionCalled = true
        }

        // Simulate API response with success
        let repliesPayload: MessageRepliesPayload = .init(
            messages: messageIds.map { .dummy(messageId: $0, authorUserId: .unique, cid: cid) }
        )
        apiClient.test_simulateResponse(Result<MessageRepliesPayload, Error>.success(repliesPayload))

        // Assert completion is called
        AssertAsync.willBeTrue(completionCalled)

        // Assert fetched message is saved to the database
        let messageDTOs = messageIds.compactMap { database.viewContext.message(id: $0) }
        XCTAssertEqual(messageDTOs.count, 3)
        XCTAssertEqual(messageDTOs.map(\.showInsideThread), [true, true, true])
    }

    func test_loadReplies_shouldSetNewestReplyAt() throws {
        let cid: ChannelId = .unique
        let pagination = MessagesPagination(pageSize: 3, parameter: .around(.unique))
        let expectedNewestReplyAt = Date.unique
        let repliesPayload: MessageRepliesPayload = .init(
            messages: [
                .dummy(cid: cid),
                .dummy(cid: cid),
                .dummy(cid: cid)
            ]
        )

        paginationStateHandler.mockState.newestFetchedMessage = .dummy(createdAt: expectedNewestReplyAt)

        try AssertLoadReplies(cid: cid, expectedNewestReplyAt: expectedNewestReplyAt, for: repliesPayload, with: pagination)
    }

    func test_loadReplies_whenNewestFetchedMessageIsNil_shouldSetNewestReplyAtToNil() throws {
        let cid: ChannelId = .unique
        let pagination = MessagesPagination(pageSize: 3, parameter: nil)
        let repliesPayload: MessageRepliesPayload = .init(
            messages: [
                .dummy(cid: cid),
                .dummy(cid: cid),
                .dummy(cid: cid)
            ]
        )

        paginationStateHandler.mockState.newestFetchedMessage = nil

        try AssertLoadReplies(cid: cid, expectedNewestReplyAt: nil, for: repliesPayload, with: pagination)
    }

    func test_loadReplies_whenIsFirstPage_shouldClearCurrentMessagesExcludingLocalOnly() throws {
        let firstPage = MessagesPagination(pageSize: 25, parameter: nil)
        try AssertLoadReplies(shouldClearCurrentMessagesExcludingLocalOnly: true, for: firstPage)
    }

    func test_loadReplies_whenIsJumpingToMessage_shouldClearCurrentMessagesExcludingLocalOnly() throws {
        let midPage = MessagesPagination(pageSize: 25, parameter: .around(.unique))
        try AssertLoadReplies(shouldClearCurrentMessagesExcludingLocalOnly: true, for: midPage)
    }

    func test_loadReplies_whenIsLoadingPreviousMessages_shouldNotClearCurrentMessages() throws {
        let previousPage = MessagesPagination(pageSize: 25, parameter: .lessThan(.unique))
        try AssertLoadReplies(shouldClearCurrentMessagesExcludingLocalOnly: false, for: previousPage)
    }

    // MARK: - Load reactions

    func test_loadReactions_makesCorrectAPICall() {
        let messageId: MessageId = .unique
        let pagination: Pagination = .init(pageSize: 25)

        messageUpdater.loadReactions(cid: .unique, messageId: messageId, pagination: pagination)

        let expectedEndpoint: Endpoint<MessageReactionsPayload> = .getReactions(
            id: messageId,
            limit: pagination.pageSize,
            offset: pagination.offset
        )
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(expectedEndpoint))
    }

    func test_loadReactions_propagatesRequestError() {
        nonisolated(unsafe) var completionCalledError: Error?
        messageUpdater.loadReactions(cid: .unique, messageId: .unique, pagination: .init(pageSize: 25)) {
            completionCalledError = $0.error
        }

        let error = TestError()
        apiClient.test_simulateResponse(Result<MessageReactionsPayload, Error>.failure(error))

        AssertAsync.willBeEqual(completionCalledError as? TestError, error)
    }

    func test_loadReactions_propagatesDatabaseError() throws {
        let reactionsPayload: MessageReactionsPayload = .init(
            reactions: [
                .dummy(messageId: .unique, user: .dummy(userId: .unique)),
                .dummy(messageId: .unique, user: .dummy(userId: .unique))
            ]
        )

        // Create channel in the database
        let cid = ChannelId.unique
        try database.createChannel(cid: cid)

        // Update database container to throw the error on write
        let testError = TestError()
        database.write_errorResponse = testError

        nonisolated(unsafe) var completionCalledError: Error?
        messageUpdater.loadReactions(cid: cid, messageId: .unique, pagination: .init(pageSize: 25)) {
            completionCalledError = $0.error
        }

        // Simulate API response with success
        apiClient.test_simulateResponse(Result<MessageReactionsPayload, Error>.success(reactionsPayload))

        // Assert database error is propagated
        AssertAsync.willBeEqual(completionCalledError as? TestError, testError)
    }

    func test_loadReactions_savesReactionsToDatabase_andCallsCompletionWithReactions() throws {
        let currentUserId: UserId = .unique
        let messageId: MessageId = .unique
        let cid: ChannelId = .unique

        // Create current user in the database
        try database.createCurrentUser(id: currentUserId)

        // Create channel in the database
        try database.createChannel(cid: cid)

        // Create message in the database
        try database.createMessage(id: messageId)

        let reactionsPayload: MessageReactionsPayload = .init(
            reactions: [
                .dummy(type: "like", messageId: messageId, user: .dummy(userId: currentUserId)),
                .dummy(type: "dislike", messageId: messageId, user: .dummy(userId: currentUserId))
            ]
        )

        nonisolated(unsafe) var completionCalled = false
        messageUpdater.loadReactions(cid: cid, messageId: messageId, pagination: .init(pageSize: 25)) { result in
            XCTAssertEqual(try? result.get().count, reactionsPayload.reactions.count)
            completionCalled = true
        }

        // Simulate API response with success
        apiClient.test_simulateResponse(Result<MessageReactionsPayload, Error>.success(reactionsPayload))

        AssertAsync.willBeTrue(completionCalled)
        XCTAssertNotNil(database.viewContext.reaction(messageId: messageId, userId: currentUserId, type: "like"))
        XCTAssertNotNil(database.viewContext.reaction(messageId: messageId, userId: currentUserId, type: "dislike"))
    }

    // MARK: - Flag message

    func test_flagMessage_happyPath() throws {
        let currentUserId: UserId = .unique
        let messageId: MessageId = .unique
        let cid: ChannelId = .unique
        let reason = "Test"
        let extraData: [String: RawJSON] = ["key": .bool(true)]

        // Create current user in the database
        try database.createCurrentUser(id: currentUserId)

        // Load current user.
        let currentUserDTO = try XCTUnwrap(database.viewContext.currentUser)

        // Create channel in the database.
        try database.createChannel(cid: cid)

        // Simulate message response with success.
        messageRepository.getMessageResult = .success(.mock(id: messageId, cid: cid, text: "", author: .mock(id: currentUserId)))

        // Simulate `flagMessage` call.
        let expectation = self.expectation(description: "Flag message completion")
        messageUpdater.flagMessage(true, with: messageId, in: cid, reason: reason, extraData: extraData) { error in
            XCTAssertNil(error)
            expectation.fulfill()
        }

        // Assert flag endpoint is called.
        let flagEndpoint: Endpoint<EmptyResponse> = .flag(flagRequest: .init(messageId: messageId, reason: reason, custom: extraData))
        AssertAsync.willBeEqual(apiClient.request_endpoint, AnyEndpoint(flagEndpoint))

        // Add it to DB as it is as expected after a successful getMessage call
        try database.writeSynchronously { session in
            try session.saveMessage(
                payload: MessagePayload.dummy(messageId: messageId, authorUserId: currentUserId, cid: cid),
                syncOwnReactions: true,
                cache: nil
            )
        }

        // Simulate flag API response.
        let flagMessagePayload = EmptyResponse()
        apiClient.test_simulateResponse(.success(flagMessagePayload))

        waitForExpectations(timeout: defaultTimeout)

        // Load the message.
        var messageDTO: MessageDTO? {
            database.viewContext.message(id: messageId)
        }

        AssertAsync {
            // Assert current user has the message flagged.
            Assert.willBeTrue(messageDTO.flatMap { currentUserDTO.flaggedMessages.contains($0) } ?? false)
            // Assert message is flagged by current user.
            Assert.willBeEqual(messageDTO?.flaggedBy, currentUserDTO)
        }

        // Simulate `unflagMessage` call.
        apiClient.cleanUp()
        nonisolated(unsafe) var unflagCompletionCalled = false
        messageUpdater.flagMessage(false, with: messageId, in: cid) { error in
            XCTAssertNil(error)
            unflagCompletionCalled = true
        }

        // Assert unflag completion is called.
        AssertAsync.willBeTrue(unflagCompletionCalled)

        AssertAsync {
            // Assert current user doesn't have the message as flagged.
            Assert.willBeFalse(messageDTO.flatMap { currentUserDTO.flaggedMessages.contains($0) } ?? true)
            // Assert message is not flagged by current user anymore.
            Assert.willBeEqual(messageDTO?.flaggedBy, nil)
        }

        // Assert no API call is made because unflagging is not supported.
        XCTAssertNil(apiClient.request_endpoint)
    }

    func test_flagMessage_propagatesError() {
        let messageId: MessageId = .unique
        let cid: ChannelId = .unique
        let reason = "Test"

        let networkError = TestError()
        messageRepository.getMessageResult = .failure(networkError)

        // Simulate `flagMessage` call and catch the error.
        nonisolated(unsafe) var completionCalledError: Error?
        messageUpdater.flagMessage(true, with: messageId, in: cid, reason: reason) {
            completionCalledError = $0
        }

        // Assert the message network error is propagated.
        AssertAsync.willBeEqual(completionCalledError as? TestError, networkError)
    }

    func test_flagMessage_propagatesFlagNetworkError() throws {
        let messageId: MessageId = .unique
        let cid: ChannelId = .unique
        let reason = "Test"

        // Save message to the database.
        try database.createMessage(id: messageId)

        // Simulate `flagMessage` call and catch the error.
        nonisolated(unsafe) var completionCalledError: Error?
        messageUpdater.flagMessage(true, with: messageId, in: cid, reason: reason) {
            completionCalledError = $0
        }

        // Assert flag endpoint is called.
        let flagEndpoint: Endpoint<EmptyResponse> = .flag(flagRequest: .init(messageId: messageId, reason: reason, custom: nil))
        AssertAsync.willBeEqual(apiClient.request_endpoint, AnyEndpoint(flagEndpoint))

        // Simulate flag API response with failure.
        let networkError = TestError()
        apiClient.test_simulateResponse(Result<EmptyResponse, Error>.failure(networkError))

        // Assert the flag database error is propagated.
        AssertAsync.willBeEqual(completionCalledError as? TestError, networkError)
    }

    func test_flagMessage_propagatesFlagDatabaseError() throws {
        let messageId: MessageId = .unique
        let cid: ChannelId = .unique
        let reason = "Test"

        // Save message to the database.
        try database.createMessage(id: messageId)

        // Update database to throw the error on write.
        let databaseError = TestError()
        database.write_errorResponse = databaseError

        // Simulate `flagMessage` call and catch the error.
        nonisolated(unsafe) var completionCalledError: Error?
        messageUpdater.flagMessage(true, with: messageId, in: cid, reason: reason) {
            completionCalledError = $0
        }

        // Assert flag endpoint is called.
        let flagEndpoint: Endpoint<EmptyResponse> = .flag(flagRequest: .init(messageId: messageId, reason: reason, custom: nil))
        AssertAsync.willBeEqual(apiClient.request_endpoint, AnyEndpoint(flagEndpoint))

        // Simulate flag API response with success.
        let payload = EmptyResponse()
        apiClient.test_simulateResponse(.success(payload))

        // Assert the flag database error is propagated.
        AssertAsync.willBeEqual(completionCalledError as? TestError, databaseError)
    }

    func test_flagMessage_propagatesMessageDoesNotExistError() throws {
        let messageId: MessageId = .unique
        let cid: ChannelId = .unique
        let reason = "Test"

        // Save message to the database.
        try database.createMessage(id: messageId)

        // Simulate `flagMessage` call and catch the error.
        nonisolated(unsafe) var completionCalledError: Error?
        messageUpdater.flagMessage(true, with: messageId, in: cid, reason: reason) {
            completionCalledError = $0
        }

        // Assert flag endpoint is called.
        let flagEndpoint: Endpoint<EmptyResponse> = .flag(flagRequest: .init(messageId: messageId, reason: reason, custom: nil))
        AssertAsync.willBeEqual(apiClient.request_endpoint, AnyEndpoint(flagEndpoint))

        // Delete the message from the database.
        try database.writeSynchronously {
            let session = try XCTUnwrap($0 as? NSManagedObjectContext)
            let messageDTO = try XCTUnwrap(session.message(id: messageId))
            session.delete(messageDTO)
        }

        // Simulate flag API response with success.
        let payload = EmptyResponse()
        apiClient.test_simulateResponse(.success(payload))

        // Assert `MessageDoesNotExist` error is propagated.
        AssertAsync.willBeTrue(completionCalledError is ClientError.MessageDoesNotExist)
    }

    // MARK: - Add reaction

    func setupReactionData(userId: UserId = .unique, cid: ChannelId = .unique) throws -> MessageId {
        let messageId: MessageId = .unique
        try database.createCurrentUser(id: userId)
        try database.createMessage(id: messageId, authorId: userId, cid: cid)
        return messageId
    }

    func test_addReaction_makesCorrectAPICall() throws {
        let reactionType: MessageReactionType = "like"
        let reactionScore = 1
        let reactionExtraData: [String: RawJSON] = [:]
        let messageId: MessageId = try setupReactionData()

        let dbCall = XCTestExpectation(description: "database call")

        // Simulate `addReaction` call.
        messageUpdater.addReaction(
            reactionType,
            score: reactionScore,
            enforceUnique: false,
            skipPush: false,
            pushEmojiCode: nil,
            extraData: reactionExtraData,
            messageId: messageId
        ) { error in
            dbCall.fulfill()
            XCTAssertNil(error)
        }

        // wait for the db call to be done
        wait(for: [dbCall], timeout: defaultTimeout)

        let request = apiClient.waitForRequest()

        XCTAssertNotNil(apiClient.request_endpoint)

        // Assert correct endpoint is called.
        XCTAssertEqual(
            request,
            AnyEndpoint(.sendReaction(
                id: messageId,
                sendReactionRequest: SendReactionRequest(
                    enforceUnique: false,
                    reaction: ReactionRequest(
                        custom: reactionExtraData,
                        score: reactionScore,
                        type: reactionType
                    ),
                    skipPush: false
                )
            ))
        )
    }

    func test_addReaction_propagatesSuccessfulResponse() throws {
        let userId: UserId = .unique
        let cid: ChannelId = .unique
        let reactionType: MessageReactionType = .init(rawValue: .unique)
        let messageId: MessageId = try setupReactionData(userId: userId, cid: cid)
        let dbCall = XCTestExpectation(description: "database call")

        // Simulate `addReaction` call
        messageUpdater.addReaction(
            reactionType,
            score: 1,
            enforceUnique: false,
            skipPush: false,
            pushEmojiCode: nil,
            extraData: [:],
            messageId: messageId
        ) { error in
            XCTAssertNil(error)
            dbCall.fulfill()
        }

        wait(for: [dbCall], timeout: defaultTimeout)

        // Requests are sent async so we need to wait for that
        apiClient.waitForRequest()

        // Simulate API response with success
        apiClient.test_simulateResponse(Result<SendReactionResponse, Error>.success(.dummy(
            message: .dummy(messageId: messageId, authorUserId: userId, cid: cid),
            reaction: .dummy(type: reactionType, messageId: messageId, user: .dummy(userId: userId))
        )))
    }

    func test_addReaction_retry() throws {
        let userId: UserId = .unique
        let messageId: MessageId = try setupReactionData(userId: userId)
        let reactionType: MessageReactionType = .init(rawValue: .unique)
        let dbCall = XCTestExpectation(description: "database call")

        // Simulate `addReaction` call
        messageUpdater.addReaction(
            reactionType,
            score: 1,
            enforceUnique: false,
            skipPush: false,
            pushEmojiCode: nil,
            extraData: [:],
            messageId: messageId
        ) { error in
            XCTAssertNil(error)
            dbCall.fulfill()
        }

        // wait for the db call to be done
        wait(for: [dbCall], timeout: defaultTimeout)

        guard let reaction = database.viewContext.reaction(messageId: messageId, userId: userId, type: reactionType) else {
            XCTFail()
            return
        }

        XCTAssertEqual(reaction.localState, .sending)

        // Simulate API response with failure - this kind of error is not retried
        apiClient.test_simulateResponse(Result<SendReactionResponse, Error>.failure(TestError()))
        apiClient.waitForRequest()

        try database.writeSynchronously { _ in
            try self.database.writableContext.save()
        }

        guard let reactionReloaded = database.viewContext.reaction(messageId: messageId, userId: userId, type: reactionType) else {
            XCTFail()
            return
        }

        XCTAssertEqual(reactionReloaded.localState, .sendingFailed)
    }

    func test_addReaction_connectionError_localStorageEnabled() throws {
        let userId: UserId = .unique
        let messageId: MessageId = try setupReactionData(userId: userId)
        let reactionType: MessageReactionType = .init(rawValue: .unique)
        let dbCall = XCTestExpectation(description: "database call")

        recreateUpdater(isLocalStorageEnabled: true)

        // Simulate `addReaction` call
        messageUpdater.addReaction(
            reactionType,
            score: 1,
            enforceUnique: false,
            skipPush: false,
            pushEmojiCode: nil,
            extraData: [:],
            messageId: messageId
        ) { error in
            XCTAssertNil(error)
            dbCall.fulfill()
        }
        // wait for the db call to be done
        wait(for: [dbCall], timeout: defaultTimeout)
        guard let reaction = database.viewContext.reaction(messageId: messageId, userId: userId, type: reactionType) else {
            XCTFail()
            return
        }

        XCTAssertEqual(reaction.localState, .sending)
        // Simulate API response with failure - this kind of error is not retried
        let networkError = NSError(domain: "", code: NSURLErrorNotConnectedToInternet, userInfo: nil)
        apiClient.test_simulateResponse(Result<SendReactionResponse, Error>.failure(networkError))
        apiClient.waitForRequest()

        try database.writeSynchronously { _ in
            try self.database.writableContext.save()
        }

        guard let reactionReloaded = database.viewContext.reaction(messageId: messageId, userId: userId, type: reactionType) else {
            XCTFail()
            return
        }

        // Still sending, we keep it because we have offline queuing
        XCTAssertEqual(reactionReloaded.localState, .sending)
    }

    func test_addReaction_connectionError_localStorageDisabled() throws {
        let userId: UserId = .unique
        let messageId: MessageId = try setupReactionData(userId: userId)
        let reactionType: MessageReactionType = .init(rawValue: .unique)
        let dbCall = XCTestExpectation(description: "database call")

        recreateUpdater(isLocalStorageEnabled: false)

        // Simulate `addReaction` call
        messageUpdater.addReaction(
            reactionType,
            score: 1,
            enforceUnique: false,
            skipPush: false,
            pushEmojiCode: nil,
            extraData: [:],
            messageId: messageId
        ) { error in
            XCTAssertNil(error)
            dbCall.fulfill()
        }
        // wait for the db call to be done
        wait(for: [dbCall], timeout: defaultTimeout)
        guard let reaction = database.viewContext.reaction(messageId: messageId, userId: userId, type: reactionType) else {
            XCTFail()
            return
        }

        XCTAssertEqual(reaction.localState, .sending)
        // Simulate API response with failure - this kind of error is not retried
        let networkError = NSError(domain: "", code: NSURLErrorNotConnectedToInternet, userInfo: nil)
        apiClient.test_simulateResponse(Result<SendReactionResponse, Error>.failure(networkError))
        apiClient.waitForRequest()

        try database.writeSynchronously { _ in
            try self.database.writableContext.save()
        }

        guard let reactionReloaded = database.viewContext.reaction(messageId: messageId, userId: userId, type: reactionType) else {
            XCTFail()
            return
        }

        XCTAssertEqual(reactionReloaded.localState, .sendingFailed)
    }

    // MARK: - Delete reaction

    func test_deleteReaction_makesCorrectAPICall() throws {
        let reactionType: MessageReactionType = "like"
        let messageId: MessageId = try setupReactionData()

        let dbCall = XCTestExpectation(description: "database call")

        // Simulate `deleteReaction` call.
        messageUpdater.deleteReaction(reactionType, messageId: messageId) { error in
            XCTAssertNil(error)
            dbCall.fulfill()
        }

        // wait for the db call to be done
        wait(for: [dbCall], timeout: defaultTimeout)

        // Assert correct endpoint is called.
        apiClient.waitForRequest()
        let referenceEndpoint: Endpoint<DeleteReactionResponse> = .deleteReaction(id: messageId, type: reactionType.rawValue)
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(referenceEndpoint))
    }

    func test_deleteReaction_propagatesSuccessfulResponse() throws {
        let reactionType: MessageReactionType = "like"
        let userId: UserId = .unique
        let cid: ChannelId = .unique
        let messageId: MessageId = try setupReactionData(userId: userId, cid: cid)

        // Simulate `deleteReaction` call.
        let dbCall = XCTestExpectation(description: "database call")
        messageUpdater.deleteReaction(reactionType, messageId: messageId) { error in
            XCTAssertNil(error)
            dbCall.fulfill()
        }

        // wait for the db call to be done
        wait(for: [dbCall], timeout: defaultTimeout)

        // Simulate API response with success.
        apiClient.waitForRequest()
        apiClient.test_simulateResponse(Result<DeleteReactionResponse, Error>.success(.dummy(
            message: .dummy(messageId: messageId, authorUserId: userId, cid: cid),
            reaction: .dummy(type: reactionType, messageId: messageId, user: .dummy(userId: userId))
        )))
    }

    func test_deleteReaction_propagatesError() throws {
        let userId: UserId = .unique
        let messageId: MessageId = try setupReactionData(userId: userId)
        let reactionType: MessageReactionType = .init(rawValue: .unique)

        try database.writeSynchronously { _ in
            try self.database.writableContext
                .saveReaction(payload: .dummy(
                    type: reactionType,
                    messageId: messageId,
                    user: .dummy(userId: userId),
                    extraData: [:]
                ), query: nil, cache: nil)
        }

        // Simulate `deleteReaction` call.
        let dbCall = XCTestExpectation(description: "database call")
        messageUpdater.deleteReaction(reactionType, messageId: messageId) { error in
            XCTAssertNil(error)
            dbCall.fulfill()
        }

        // wait for the db call to be done
        wait(for: [dbCall], timeout: defaultTimeout)

        guard let reaction = database.viewContext.reaction(messageId: messageId, userId: userId, type: reactionType) else {
            XCTFail()
            return
        }

        XCTAssertEqual(reaction.localState, .pendingDelete)

        // Simulate API response with failure.
        let error = TestError()
        apiClient.test_simulateResponse(Result<DeleteReactionResponse, Error>.failure(error))
        apiClient.waitForRequest()

        try database.writeSynchronously { _ in
            try self.database.writableContext.save()
        }

        guard let reactionReloaded = database.viewContext.reaction(messageId: messageId, userId: userId, type: reactionType) else {
            XCTFail()
            return
        }

        XCTAssertEqual(reactionReloaded.localState, .deletingFailed)
    }

    func test_deleteReaction_connectionError_localStorageEnabled() throws {
        let userId: UserId = .unique
        let messageId: MessageId = try setupReactionData(userId: userId)
        let reactionType: MessageReactionType = .init(rawValue: .unique)

        try database.writeSynchronously { _ in
            try self.database.writableContext
                .saveReaction(payload: .dummy(
                    type: reactionType,
                    messageId: messageId,
                    user: .dummy(userId: userId),
                    extraData: [:]
                ), query: nil, cache: nil)
        }

        recreateUpdater(isLocalStorageEnabled: true)

        // Simulate `deleteReaction` call.
        let dbCall = XCTestExpectation(description: "database call")
        messageUpdater.deleteReaction(reactionType, messageId: messageId) { error in
            XCTAssertNil(error)
            dbCall.fulfill()
        }

        // wait for the db call to be done
        wait(for: [dbCall], timeout: defaultTimeout)

        guard let reaction = database.viewContext.reaction(messageId: messageId, userId: userId, type: reactionType) else {
            XCTFail()
            return
        }

        XCTAssertEqual(reaction.localState, .pendingDelete)

        // Simulate API response with failure.
        let networkError = NSError(domain: "", code: NSURLErrorNotConnectedToInternet, userInfo: nil)
        apiClient.test_simulateResponse(Result<DeleteReactionResponse, Error>.failure(networkError))
        apiClient.waitForRequest()

        try database.writeSynchronously { _ in
            try self.database.writableContext.save()
        }

        guard let reactionReloaded = database.viewContext.reaction(messageId: messageId, userId: userId, type: reactionType) else {
            XCTFail()
            return
        }

        // Still pending, we keep it because we have offline queuing
        XCTAssertEqual(reactionReloaded.localState, .pendingDelete)
    }

    func test_deleteReaction_connectionError_localStorageDisabled() throws {
        let userId: UserId = .unique
        let messageId: MessageId = try setupReactionData(userId: userId)
        let reactionType: MessageReactionType = .init(rawValue: .unique)

        try database.writeSynchronously { _ in
            try self.database.writableContext
                .saveReaction(payload: .dummy(
                    type: reactionType,
                    messageId: messageId,
                    user: .dummy(userId: userId),
                    extraData: [:]
                ), query: nil, cache: nil)
        }

        recreateUpdater(isLocalStorageEnabled: false)

        // Simulate `deleteReaction` call.
        let dbCall = XCTestExpectation(description: "database call")
        messageUpdater.deleteReaction(reactionType, messageId: messageId) { error in
            XCTAssertNil(error)
            dbCall.fulfill()
        }

        // wait for the db call to be done
        wait(for: [dbCall], timeout: defaultTimeout)

        guard let reaction = database.viewContext.reaction(messageId: messageId, userId: userId, type: reactionType) else {
            XCTFail()
            return
        }

        XCTAssertEqual(reaction.localState, .pendingDelete)

        // Simulate API response with failure.
        let networkError = NSError(domain: "", code: NSURLErrorNotConnectedToInternet, userInfo: nil)
        apiClient.test_simulateResponse(Result<DeleteReactionResponse, Error>.failure(networkError))
        apiClient.waitForRequest()

        try database.writeSynchronously { _ in
            try self.database.writableContext.save()
        }

        guard let reactionReloaded = database.viewContext.reaction(messageId: messageId, userId: userId, type: reactionType) else {
            XCTFail()
            return
        }

        XCTAssertEqual(reactionReloaded.localState, .deletingFailed)
    }

    func test_deleteReaction_clientError_localStorageEnabled_doesNotUndoDeletion() throws {
        let userId: UserId = .unique
        let messageId: MessageId = try setupReactionData(userId: userId)
        let reactionType: MessageReactionType = .init(rawValue: .unique)

        try database.writeSynchronously { _ in
            try self.database.writableContext
                .saveReaction(payload: .dummy(
                    type: reactionType,
                    messageId: messageId,
                    user: .dummy(userId: userId),
                    extraData: [:]
                ), query: nil, cache: nil)
        }

        recreateUpdater(isLocalStorageEnabled: true)

        // Simulate `deleteReaction` call.
        let dbCall = XCTestExpectation(description: "database call")
        messageUpdater.deleteReaction(reactionType, messageId: messageId) { error in
            XCTAssertNil(error)
            dbCall.fulfill()
        }

        // wait for the db call to be done
        wait(for: [dbCall], timeout: defaultTimeout)

        guard let reaction = database.viewContext.reaction(messageId: messageId, userId: userId, type: reactionType) else {
            XCTFail()
            return
        }

        XCTAssertEqual(reaction.localState, .pendingDelete)

        // Simulate API response with a 4xx client error.
        let clientError = ClientError(with: APIError(
            code: 400,
            message: .unique,
            statusCode: 400
        ))
        apiClient.test_simulateResponse(Result<DeleteReactionResponse, Error>.failure(clientError))
        apiClient.waitForRequest()

        try database.writeSynchronously { _ in
            try self.database.writableContext.save()
        }

        guard let reactionReloaded = database.viewContext.reaction(messageId: messageId, userId: userId, type: reactionType) else {
            XCTFail()
            return
        }

        // Should keep pendingDelete, not undo to deletingFailed
        XCTAssertEqual(reactionReloaded.localState, .pendingDelete)
    }

    func test_deleteReaction_clientError_localStorageDisabled_doesNotUndoDeletion() throws {
        let userId: UserId = .unique
        let messageId: MessageId = try setupReactionData(userId: userId)
        let reactionType: MessageReactionType = .init(rawValue: .unique)

        try database.writeSynchronously { _ in
            try self.database.writableContext
                .saveReaction(payload: .dummy(
                    type: reactionType,
                    messageId: messageId,
                    user: .dummy(userId: userId),
                    extraData: [:]
                ), query: nil, cache: nil)
        }

        recreateUpdater(isLocalStorageEnabled: false)

        // Simulate `deleteReaction` call.
        let dbCall = XCTestExpectation(description: "database call")
        messageUpdater.deleteReaction(reactionType, messageId: messageId) { error in
            XCTAssertNil(error)
            dbCall.fulfill()
        }

        // wait for the db call to be done
        wait(for: [dbCall], timeout: defaultTimeout)

        guard let reaction = database.viewContext.reaction(messageId: messageId, userId: userId, type: reactionType) else {
            XCTFail()
            return
        }

        XCTAssertEqual(reaction.localState, .pendingDelete)

        // Simulate API response with a 4xx client error.
        let clientError = ClientError(with: APIError(
            code: 404,
            message: .unique,
            statusCode: 404
        ))
        apiClient.test_simulateResponse(Result<DeleteReactionResponse, Error>.failure(clientError))
        apiClient.waitForRequest()

        try database.writeSynchronously { _ in
            try self.database.writableContext.save()
        }

        guard let reactionReloaded = database.viewContext.reaction(messageId: messageId, userId: userId, type: reactionType) else {
            XCTFail()
            return
        }

        // Should keep pendingDelete even with local storage disabled
        XCTAssertEqual(reactionReloaded.localState, .pendingDelete)
    }

    // MARK: - Pinning message

    func test_pinMessage_propagates_MessageDoesNotExist_Error() throws {
        try database.createCurrentUser()

        let completionResult = try waitFor {
            messageUpdater.pinMessage(messageId: .unique, pinning: .expirationDate(.unique), completion: $0)
        }

        XCTAssertTrue(completionResult.error is ClientError.MessageDoesNotExist)
    }
    
    func test_pinMessage_propagatesSuccessfulResponse() throws {
        let messageId: MessageId = .unique
        let userId: UserId = .unique
        try database.createCurrentUser(id: userId)
        try database.createMessage(id: messageId, authorId: userId)
        
        apiClient.test_mockResponseResult(.success(UpdateMessagePartialResponse.dummy(message: nil)))

        let expiration: MessagePinning = .expirationDate(.unique)
        let result = try waitFor {
            messageUpdater.pinMessage(messageId: messageId, pinning: expiration, completion: $0)
        }

        XCTAssertNil(result.error)
        
        let message = try XCTUnwrap(database.viewContext.message(id: messageId)?.asModel())
        XCTAssertTrue(message.isPinned)
        XCTAssertEqual(expiration.expirationDate, message.pinDetails?.expiresAt)
    }
    
    func test_pinMessage_propagatesFailedResponse() throws {
        let messageId: MessageId = .unique
        let userId: UserId = .unique
        try database.createCurrentUser(id: userId)
        try database.createMessage(id: messageId, authorId: userId)
        
        let expectedError = TestError()
        apiClient.test_mockResponseResult(Result<UpdateMessagePartialResponse, Error>.failure(expectedError))

        let completionResult = try waitFor {
            messageUpdater.pinMessage(messageId: messageId, pinning: .expirationDate(.unique), completion: $0)
        }

        XCTAssertEqual(completionResult.error, expectedError)
        
        let message = try XCTUnwrap(database.viewContext.message(id: messageId)?.asModel())
        XCTAssertFalse(message.isPinned)
        XCTAssertEqual(nil, message.pinDetails?.pinnedAt)
        XCTAssertEqual(nil, message.pinDetails?.pinnedBy)
        XCTAssertEqual(nil, message.pinDetails?.expiresAt)
    }

    // MARK: - Unpinning message

    func test_unpinMessage_propogates_MessageDoesNotExist_Error() throws {
        try database.createCurrentUser()

        let completionResult = try waitFor {
            messageUpdater.unpinMessage(messageId: .unique, completion: $0)
        }

        XCTAssertTrue(completionResult.error is ClientError.MessageDoesNotExist)
    }
    
    func test_unpinMessage_propagatesSuccessfulResponse() throws {
        let messageId: MessageId = .unique
        let userId: UserId = .unique
        try database.createCurrentUser(id: userId)
        try database.createMessage(id: messageId, authorId: userId)
        
        apiClient.test_mockResponseResult(.success(UpdateMessagePartialResponse.dummy(message: nil)))

        let result = try waitFor {
            messageUpdater.unpinMessage(messageId: messageId, completion: $0)
        }

        XCTAssertNil(result.error)
        
        let message = try XCTUnwrap(database.viewContext.message(id: messageId)?.asModel())
        XCTAssertFalse(message.isPinned)
        XCTAssertEqual(nil, message.pinDetails?.pinnedAt)
        XCTAssertEqual(nil, message.pinDetails?.pinnedBy)
        XCTAssertEqual(nil, message.pinDetails?.expiresAt)
    }
    
    func test_unpinMessage_propagatesFailedResponse() throws {
        let pinExpires: Date = .unique
        let messageId: MessageId = .unique
        let userId: UserId = .unique
        try database.createCurrentUser(id: userId)
        try database.createMessage(
            id: messageId,
            authorId: userId,
            pinned: true,
            pinExpires: pinExpires
        )
        
        let expectedError = TestError()
        apiClient.test_mockResponseResult(Result<UpdateMessagePartialResponse, Error>.failure(expectedError))

        let completionResult = try waitFor {
            messageUpdater.unpinMessage(messageId: messageId, completion: $0)
        }

        XCTAssertEqual(completionResult.error, expectedError)
        
        let message = try XCTUnwrap(database.viewContext.message(id: messageId)?.asModel())
        XCTAssertTrue(message.isPinned)
        XCTAssertEqual(pinExpires, message.pinDetails?.expiresAt)
    }
    
    // MARK: - Download Attachments
    
    func test_downloadAttachment_propagatesDownloadError() throws {
        let attachment = try setUpAttachment(attachment: ChatMessageAudioAttachment.mock(id: .unique))
        let testError = TestError()
        apiClient.downloadFile_completion_result = .failure(testError)
        let result = try waitFor { messageUpdater.downloadAttachment(attachment, completion: $0) }
        let error = try XCTUnwrap(result.error)
        XCTAssertEqual(testError, error as? TestError)
    }
    
    func test_downloadAttachment_audioAttachment_success() throws {
        let attachment = try setUpAttachment(attachment: ChatMessageAudioAttachment.mock(id: .unique))
        apiClient.downloadFile_completion_result = .success(())
        let result = try waitFor { messageUpdater.downloadAttachment(attachment, completion: $0) }
        let value = try XCTUnwrap(result.value)
        XCTAssertEqual("Sample.wav", apiClient.downloadFile_localURL?.lastPathComponent)
        XCTAssertEqual("http://asset.url/file.wav", apiClient.downloadFile_request?.url?.absoluteString)
        XCTAssertEqual(attachment.id, value.id)
        XCTAssertEqual(LocalAttachmentDownloadState.downloaded, value.downloadingState?.state)
        XCTAssertEqual(URL.streamAttachmentLocalStorageURL(forRelativePath: value.relativeStoragePath), value.downloadingState?.localFileURL)
    }
    
    func test_downloadAttachment_fileAttachment_success() throws {
        let attachment = try setUpAttachment(
            attachment: ChatMessageFileAttachment.mock(id: .unique)
        )
        apiClient.downloadFile_completion_result = .success(())
        let result = try waitFor { messageUpdater.downloadAttachment(attachment, completion: $0) }
        let value = try XCTUnwrap(result.value)
        XCTAssertEqual("Sample.pdf", apiClient.downloadFile_localURL?.lastPathComponent)
        XCTAssertEqual("http://asset.url", apiClient.downloadFile_request?.url?.absoluteString)
        XCTAssertEqual(attachment.id, value.id)
        XCTAssertEqual(LocalAttachmentDownloadState.downloaded, value.downloadingState?.state)
        XCTAssertEqual(URL.streamAttachmentLocalStorageURL(forRelativePath: value.relativeStoragePath), value.downloadingState?.localFileURL)
    }
    
    func test_downloadAttachment_imageAttachment_success() throws {
        let attachment = try setUpAttachment(
            attachment: ChatMessageImageAttachment.mock(
                id: .unique,
                imageURL: .localYodaImage,
                localState: nil
            )
        )
        apiClient.downloadFile_completion_result = .success(())
        let result = try waitFor { messageUpdater.downloadAttachment(attachment, completion: $0) }
        let value = try XCTUnwrap(result.value)
        XCTAssertEqual("yoda.jpg", apiClient.downloadFile_localURL?.lastPathComponent)
        XCTAssertEqual(URL.localYodaImage, apiClient.downloadFile_request?.url)
        XCTAssertEqual(attachment.id, value.id)
        XCTAssertEqual(LocalAttachmentDownloadState.downloaded, value.downloadingState?.state)
        XCTAssertEqual(URL.streamAttachmentLocalStorageURL(forRelativePath: value.relativeStoragePath), value.downloadingState?.localFileURL)
    }
    
    func test_downloadAttachment_videoAttachment_success() throws {
        let attachment = try setUpAttachment(
            attachment: ChatMessageVideoAttachment.mock(id: .unique)
        )
        apiClient.downloadFile_completion_result = .success(())
        let result = try waitFor { messageUpdater.downloadAttachment(attachment, completion: $0) }
        let value = try XCTUnwrap(result.value)
        XCTAssertEqual("Sample.mp4", apiClient.downloadFile_localURL?.lastPathComponent)
        XCTAssertEqual("http://asset.url/video.mp4", apiClient.downloadFile_request?.url?.absoluteString)
        XCTAssertEqual(attachment.id, value.id)
        XCTAssertEqual(LocalAttachmentDownloadState.downloaded, value.downloadingState?.state)
        XCTAssertEqual(URL.streamAttachmentLocalStorageURL(forRelativePath: value.relativeStoragePath), value.downloadingState?.localFileURL)
    }
    
    func test_downloadAttachment_voiceRecordingAttachment_success() throws {
        let attachment = try setUpAttachment(
            attachment: ChatMessageVoiceRecordingAttachment.mock(
                id: .unique,
                assetURL: URL(string: "http://asset.url/myrecording.aac")!
            )
        )
        apiClient.downloadFile_completion_result = .success(())
        let result = try waitFor { messageUpdater.downloadAttachment(attachment, completion: $0) }
        let value = try XCTUnwrap(result.value)
        XCTAssertEqual("recording.aac", apiClient.downloadFile_localURL?.lastPathComponent)
        XCTAssertEqual("http://asset.url/myrecording.aac", apiClient.downloadFile_request?.url?.absoluteString)
        XCTAssertEqual(attachment.id, value.id)
        XCTAssertEqual(LocalAttachmentDownloadState.downloaded, value.downloadingState?.state)
        XCTAssertEqual(URL.streamAttachmentLocalStorageURL(forRelativePath: value.relativeStoragePath), value.downloadingState?.localFileURL)
    }
    
    func test_downloadAttachment_customAttachment_success() throws {
        let attachment = try setUpAttachment(
            attachment: ChatMessageCustomLocationAttachment(
                id: .unique,
                type: .customLocation,
                payload: .init(
                    coordinate: .init(latitude: 52.3676, longitude: 4.9041),
                    mapURL: URL(string: "https://asset.url/map_preview")!
                ),
                downloadingState: nil,
                uploadingState: nil
            )
        )
        apiClient.downloadFile_completion_result = .success(())
        let result = try waitFor { messageUpdater.downloadAttachment(attachment, completion: $0) }
        let value = try XCTUnwrap(result.value)
        XCTAssertEqual("52.3676-4.9041", apiClient.downloadFile_localURL?.lastPathComponent)
        XCTAssertEqual("https://asset.url/map_preview", apiClient.downloadFile_request?.url?.absoluteString)
        XCTAssertEqual(attachment.id, value.id)
        XCTAssertEqual(LocalAttachmentDownloadState.downloaded, value.downloadingState?.state)
        XCTAssertEqual(URL.streamAttachmentLocalStorageURL(forRelativePath: value.relativeStoragePath), value.downloadingState?.localFileURL)
    }
    
    func test_downloadAttachment_usesRequestWhenProvided() throws {
        let attachment = try setUpAttachment(
            attachment: ChatMessageFileAttachment.mock(id: .unique)
        )
        let signedURL = URL(string: "https://cdn.example.com/signed?token=abc123")!
        let signedRequest = URLRequest(url: signedURL)
        apiClient.downloadFile_completion_result = .success(())
        let result = try waitFor { messageUpdater.downloadAttachment(attachment, request: signedRequest, completion: $0) }
        let value = try XCTUnwrap(result.value)
        XCTAssertEqual(signedURL, apiClient.downloadFile_request?.url)
        XCTAssertEqual(attachment.id, value.id)
        XCTAssertEqual(LocalAttachmentDownloadState.downloaded, value.downloadingState?.state)
    }

    func test_downloadAttachment_usesOriginalURLWhenRequestIsNil() throws {
        let attachment = try setUpAttachment(
            attachment: ChatMessageFileAttachment.mock(id: .unique)
        )
        apiClient.downloadFile_completion_result = .success(())
        let result = try waitFor { messageUpdater.downloadAttachment(attachment, request: nil, completion: $0) }
        let value = try XCTUnwrap(result.value)
        XCTAssertEqual("http://asset.url", apiClient.downloadFile_request?.url?.absoluteString)
        XCTAssertEqual(attachment.id, value.id)
        XCTAssertEqual(LocalAttachmentDownloadState.downloaded, value.downloadingState?.state)
    }

    // MARK: - Delete Attachments
    
    func test_deleteLocalAttachmentDownload_propagatesAttachmentDoesNotExistError() throws {
        let attachmentId = AttachmentId.unique
        let error = try XCTUnwrap(waitFor { messageUpdater.deleteLocalAttachmentDownload(for: attachmentId, completion: $0) })
        XCTAssertEqual(ClientError.AttachmentDoesNotExist(id: attachmentId), error)
    }
    
    func test_deleteLocalAttachmentDownload_success() throws {
        let attachment = try setUpAttachment(
            attachment: ChatMessageFileAttachment.mock(id: .unique)
        )

        // Download
        apiClient.downloadFile_completion_result = .success(())
        let downloadResult = try waitFor { messageUpdater.downloadAttachment(attachment, completion: $0) }
        let localFileURL = try XCTUnwrap(downloadResult.value?.downloadingState?.localFileURL)
        
        // Dummy file
        try FileManager.default.createDirectory(at: localFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try UUID().uuidString.write(to: localFileURL, atomically: false, encoding: .utf8)
        XCTAssertTrue(FileManager.default.fileExists(atPath: localFileURL.path))
        
        // Delete
        let error = try waitFor { messageUpdater.deleteLocalAttachmentDownload(for: attachment.id, completion: $0) }
        XCTAssertNil(error)
        try database.readSynchronously { session in
            guard let dto = session.attachment(id: attachment.id) else {
                throw ClientError.AttachmentDoesNotExist(id: attachment.id)
            }
            XCTAssertEqual(nil, dto.localDownloadState)
            XCTAssertEqual(nil, dto.localState)
            XCTAssertEqual(nil, dto.localRelativePath)
            XCTAssertEqual(nil, dto.localURL)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: localFileURL.path))
    }

    // MARK: - Restart failed attachment uploading

    func test_restartFailedAttachmentUploading_propagatesAttachmentDoesNotExistError() throws {
        let error = try waitFor {
            messageUpdater.restartFailedAttachmentUploading(with: .unique, completion: $0)
        }

        // Assert `ClientError.AttachmentDoesNotExist` is propagated.
        XCTAssertTrue(error is ClientError.AttachmentDoesNotExist)
    }

    func test_restartFailedAttachmentUploading_propagatesAttachmentEditingError() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let attachmentId: AttachmentId = .init(cid: cid, messageId: messageId, index: 0)

        // Create channel in database.
        try database.createChannel(cid: cid, withMessages: false)
        // Create message in database.
        try database.createMessage(id: messageId, cid: cid)
        // Create attachment in database.
        try database.writeSynchronously {
            try $0.createNewAttachment(
                attachment: .mockFile,
                id: attachmentId
            )
        }

        let rejectedStates: [LocalAttachmentState?] = [
            .pendingUpload,
            .uploading(progress: .random(in: 0...1)),
            .uploaded,
            nil
        ]

        // Iterate through rejected for uploading restart states.
        for state in rejectedStates {
            // Apply rejected state.
            try database.writeSynchronously {
                $0.attachment(id: attachmentId)?.localState = state
            }

            // Try to restart uploading and catch the error.
            let error = try waitFor {
                messageUpdater.restartFailedAttachmentUploading(with: attachmentId, completion: $0)
            }

            // Assert `ClientError.AttachmentEditing` is propagated.
            XCTAssertTrue(error is ClientError.AttachmentEditing)
        }
    }

    func test_restartFailedAttachmentUploading_propagatesDatabaseError() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let attachmentId: AttachmentId = .init(cid: cid, messageId: messageId, index: 0)

        // Create channel in database.
        try database.createChannel(cid: cid, withMessages: false)
        // Create message in database.
        try database.createMessage(id: messageId, cid: cid)
        // Create attachment in database in `.uploadingFailed` state.
        try database.writeSynchronously {
            let attachmentDTO = try $0.createNewAttachment(
                attachment: .mockFile,
                id: attachmentId
            )
            attachmentDTO.localState = .uploadingFailed
        }

        // Make database throw error on write.
        let databaseError = TestError()
        database.write_errorResponse = databaseError

        // Try to restart uploading and catch the error.
        let error = try waitFor {
            messageUpdater.restartFailedAttachmentUploading(with: attachmentId, completion: $0)
        }

        // Assert database error is propagated.
        XCTAssertEqual(error as? TestError, databaseError)
    }

    func test_restartFailedAttachmentUploading_propagatesNilError() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let attachmentId: AttachmentId = .init(cid: cid, messageId: messageId, index: 0)

        // Create channel in database.
        try database.createChannel(cid: cid, withMessages: false)
        // Create message in database.
        try database.createMessage(id: messageId, cid: cid)
        // Create attachment in database in `.uploadingFailed` state.
        try database.writeSynchronously {
            let attachmentDTO = try $0.createNewAttachment(
                attachment: .mockFile,
                id: attachmentId
            )
            attachmentDTO.localState = .uploadingFailed
        }

        // Try to restart uploading and catch the error.
        let error = try waitFor {
            messageUpdater.restartFailedAttachmentUploading(with: attachmentId, completion: $0)
        }

        // Assert successful result is propagated.
        XCTAssertNil(error)
    }

    // MARK: - Resend message

    func test_resendMessage_propagatesCurrentUserDoesNotExist_Error() throws {
        // Simulate `resendMessage` call
        let completionError = try waitFor {
            messageUpdater.resendMessage(with: .unique, completion: $0)
        }

        // Assert `CurrentUserDoesNotExist` is received
        XCTAssertTrue(completionError is ClientError.CurrentUserDoesNotExist)
    }

    func test_resendMessage_propagatesMessageDoesNotExist_Error() throws {
        // Create current user is the database
        try database.createCurrentUser()

        // Simulate `resendMessage` call
        let completionError = try waitFor {
            messageUpdater.resendMessage(with: .unique, completion: $0)
        }

        // Assert `MessageDoesNotExist` is received
        XCTAssertTrue(completionError is ClientError.MessageDoesNotExist)
    }

    func test_resendMessage_propagatesMessageEditingError() throws {
        let currentUserId: UserId = .unique

        // Create current user is the database
        try database.createCurrentUser(id: currentUserId)

        let invalidStates: [LocalMessageState] = [
            .deleting,
            .deletingFailed,
            .pendingSend,
            .sending,
            .pendingSync,
            .syncing,
            .syncingFailed
        ]

        for state in invalidStates {
            let messageId: MessageId = .unique

            // Create a new message in the database in `sendingFailed` state
            try database.createMessage(id: messageId, authorId: currentUserId, localState: state)

            // Try to resend the message
            let completionError = try waitFor {
                messageUpdater.resendMessage(with: messageId, completion: $0)
            }

            // Assert `MessageEditing` error is received
            XCTAssertTrue(completionError is ClientError.MessageEditing)
        }
    }

    func test_resendMessage_propagatesDatabaseError() throws {
        let messageId: MessageId = .unique
        let currentUserId: UserId = .unique

        // Create current user is the database
        try database.createCurrentUser(id: currentUserId)
        // Create a new message in the database in `sendingFailed` state
        try database.createMessage(id: messageId, authorId: currentUserId, localState: .sendingFailed)

        // Update database container to throw the error on write
        let databaseError = TestError()
        database.write_errorResponse = databaseError

        // Try to resend the message
        let completionError = try waitFor {
            messageUpdater.resendMessage(with: messageId, completion: $0)
        }

        // Assert database error is propagated
        AssertAsync.willBeEqual(completionError as? TestError, databaseError)
    }

    func test_resendMessage_whenSendingFailed_thenStateChangedToPendingSync() throws {
        let currentUserId: UserId = .unique
        let messageId: MessageId = .unique

        // Create current user is the database
        try database.createCurrentUser(id: currentUserId)

        // Create a new message in the database
        try database.createMessage(id: messageId, authorId: currentUserId, localState: .sendingFailed)

        // Resend failed message
        let completionError = try waitFor {
            messageUpdater.resendMessage(with: messageId, completion: $0)
        }

        // Load the message
        let message = try XCTUnwrap(database.viewContext.message(id: messageId))

        // Assert completion is called without any error
        XCTAssertNil(completionError)
        // Assert message state is changed to `.pendingSend`
        XCTAssertEqual(message.localMessageState, .pendingSend)
    }

    func test_resendMessage_whenBounced_thenStateChangedToPendingSync() throws {
        let currentUserId: UserId = .unique
        let messageId: MessageId = .unique

        // Create current user is the database
        try database.createCurrentUser(id: currentUserId)

        // Create a new message in the database
        try database.writeSynchronously { session in
            let channelId = ChannelId.unique
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: channelId)))
            try session.saveMessage(
                payload: .dummy(
                    messageId: messageId,
                    cid: channelId,
                    moderation: .init(
                        action: MessageModerationAction.bounce.rawValue,
                        originalText: ""
                    )
                ),
                syncOwnReactions: false,
                cache: nil
            )
        }

        // Resend bounced message
        let completionError = try waitFor {
            messageUpdater.resendMessage(with: messageId, completion: $0)
        }

        // Load the message
        let message = try XCTUnwrap(database.viewContext.message(id: messageId))

        // Assert completion is called without any error
        XCTAssertNil(completionError)
        // Assert message state is changed to `.pendingSend`
        XCTAssertEqual(message.localMessageState, .pendingSend)
    }

    func test_resendMessage_whenSendingFailed_thenSetFailedAttachmentsToPendingUpload() throws {
        let currentUserId: UserId = .unique
        let messageId: MessageId = .unique
        let cid: ChannelId = .unique
        let attachmentId1 = AttachmentId(cid: cid, messageId: messageId, index: 1)
        let attachmentId2 = AttachmentId(cid: cid, messageId: messageId, index: 2)
        let attachmentId3 = AttachmentId(cid: cid, messageId: messageId, index: 3)

        // Create current user is the database
        try database.createCurrentUser(id: currentUserId)

        // Create a new message in the database
        try database.createMessage(id: messageId, authorId: currentUserId, cid: cid, localState: .sendingFailed)

        // Create failed attachments
        try database.writeSynchronously { session in
            let attachment1 = try session.saveAttachment(
                payload: .audio(),
                id: attachmentId1
            )
            let attachment2 = try session.saveAttachment(
                payload: .audio(),
                id: attachmentId2
            )
            let attachment3 = try session.saveAttachment(
                payload: .audio(),
                id: attachmentId3
            )

            attachment1.localState = .uploadingFailed
            attachment2.localState = .uploadingFailed
            attachment3.localState = .uploaded
        }

        // Resend failed message
        let completionError = try waitFor {
            messageUpdater.resendMessage(with: messageId, completion: $0)
        }

        // Load the message
        let message = try XCTUnwrap(database.viewContext.message(id: messageId))

        // Assert completion is called without any error
        XCTAssertNil(completionError)
        
        // Assert failed attachments resent
        let attachment: (AttachmentId) -> AttachmentDTO? = { id in
            message.attachments.first(where: { $0.attachmentID == id })
        }
        XCTAssertEqual(attachment(attachmentId1)?.localState, .pendingUpload)
        XCTAssertEqual(attachment(attachmentId2)?.localState, .pendingUpload)
        XCTAssertEqual(attachment(attachmentId3)?.localState, .uploaded)
    }

    // MARK: - Dispatch ephemeral message action

    func test_dispatchEphemeralMessageAction_cancel_happyPath() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let currentUserId: UserId = .unique

        // Create current user is the database
        try database.createCurrentUser(id: currentUserId)
        // Create channel is the database
        try database.createChannel(cid: cid, withMessages: false)
        // Create a new `ephemeral` message in the database
        try database.createMessage(id: messageId, authorId: currentUserId, type: .ephemeral)

        let cancelAction = AttachmentAction(
            name: .unique,
            value: "cancel",
            style: .default,
            type: .button,
            text: .unique
        )

        // Simulate `dispatchEphemeralMessageAction`
        let completionError = try waitFor {
            messageUpdater.dispatchEphemeralMessageAction(
                messageId: messageId,
                action: cancelAction,
                completion: $0
            )
        }

        // Assert error is `nil`
        XCTAssertNil(completionError)
        // Assert `apiClient` is not invoked, message is updated locally.
        XCTAssertNil(apiClient.request_endpoint)

        // Load message
        let message = try XCTUnwrap(database.viewContext.message(id: messageId))

        // Assert message has `deletedAt` field but stays in `ephemeral` state.
        XCTAssertEqual(message.type, MessageType.ephemeral.rawValue)
        XCTAssertNotNil(message.deletedAt)
    }

    func test_dispatchEphemeralMessageAction_happyPath() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let currentUserId: UserId = .unique

        // Create current user is the database
        try database.createCurrentUser(id: currentUserId)
        // Create channel is the database
        try database.createChannel(cid: cid, withMessages: false)
        // Create a new `ephemeral` message in the database
        try database.createMessage(id: messageId, authorId: currentUserId, type: .ephemeral)

        let action = AttachmentAction(
            name: .unique,
            value: .unique,
            style: .primary,
            type: .button,
            text: .unique
        )

        // Simulate `dispatchEphemeralMessageAction`
        nonisolated(unsafe) var completionCalledError: Error?
        nonisolated(unsafe) var completionCalled = false
        messageUpdater.dispatchEphemeralMessageAction(
            messageId: messageId,
            action: action
        ) { error in
            completionCalledError = error
            completionCalled = true
        }

        // Assert endpoint is called.
        let endpoint: Endpoint<MessageActionResponse> = .runMessageAction(
            id: messageId,
            messageActionRequest: MessageActionRequest(formData: [action.name: action.value])
        )
        AssertAsync.willBeEqual(apiClient.request_endpoint, AnyEndpoint(endpoint))

        // Simulate message response.
        let messagePayload: MessagePayload = .dummy(
            messageId: messageId,
            authorUserId: currentUserId,
            cid: cid
        )
        apiClient.test_simulateResponse(.success(MessageActionResponse.dummy(message: messagePayload)))

        // Load message
        let message = try XCTUnwrap(database.viewContext.message(id: messageId))

        AssertAsync {
            // Assert completion is called without any error.
            Assert.willBeTrue(completionCalled)
            Assert.staysTrue(completionCalledError == nil)
            // Assert message is updated.
            Assert.willBeEqual(message.type, messagePayload.type)
            Assert.willBeEqual(message.text, messagePayload.text)
        }
    }

    func test_dispatchEphemeralMessageAction_propagatesRequestError() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let currentUserId: UserId = .unique

        // Create current user is the database
        try database.createCurrentUser(id: currentUserId)
        // Create channel is the database
        try database.createChannel(cid: cid, withMessages: false)
        // Create a new `ephemeral` message in the database
        try database.createMessage(id: messageId, authorId: currentUserId, type: .ephemeral)

        let action = AttachmentAction(
            name: .unique,
            value: .unique,
            style: .primary,
            type: .button,
            text: .unique
        )

        // Simulate `dispatchEphemeralMessageAction`
        nonisolated(unsafe) var completionCalledError: Error?
        nonisolated(unsafe) var completionCalled = false
        messageUpdater.dispatchEphemeralMessageAction(
            messageId: messageId,
            action: action
        ) { error in
            completionCalledError = error
            completionCalled = true
        }

        // Assert endpoint is called.
        let endpoint: Endpoint<MessageActionResponse> = .runMessageAction(
            id: messageId,
            messageActionRequest: MessageActionRequest(formData: [action.name: action.value])
        )
        AssertAsync.willBeEqual(apiClient.request_endpoint, AnyEndpoint(endpoint))

        // Simulate error response.
        let networkError = TestError()
        let result: Result<MessageActionResponse, Error> = .failure(networkError)
        apiClient.test_simulateResponse(result)

        AssertAsync {
            // Assert completion is called.
            Assert.willBeTrue(completionCalled)
            // Assert networking error is propagated.
            Assert.willBeEqual(completionCalledError as? TestError, networkError)
        }
    }

    func test_dispatchEphemeralMessageAction_propagatesCurrentUserDoesNotExist_Error() throws {
        // Simulate `dispatchEphemeralMessageAction` call
        let completionError = try waitFor {
            messageUpdater.dispatchEphemeralMessageAction(
                messageId: .unique,
                action: .unique,
                completion: $0
            )
        }

        // Assert `CurrentUserDoesNotExist` is received
        XCTAssertTrue(completionError is ClientError.CurrentUserDoesNotExist)
    }

    func test_dispatchEphemeralMessageAction_propagatesMessageDoesNotExist_Error() throws {
        // Create current user is the database
        try database.createCurrentUser()

        // Simulate `dispatchEphemeralMessageAction` call
        let completionError = try waitFor {
            messageUpdater.dispatchEphemeralMessageAction(
                messageId: .unique,
                action: .unique,
                completion: $0
            )
        }

        // Assert `MessageDoesNotExist` is received
        XCTAssertTrue(completionError is ClientError.MessageDoesNotExist)
    }

    func test_dispatchEphemeralMessageAction_propagatesMessageEditingError_forNonEphemeralMessage() throws {
        let cid: ChannelId = .unique
        let currentUserId: UserId = .unique

        // Create current user is the database
        try database.createCurrentUser(id: currentUserId)

        // Create channel is the database
        try database.createChannel(cid: cid, withMessages: false)

        let invalidTypes: [MessageType] = [
            .regular,
            .error,
            .reply,
            .system,
            .deleted
        ]

        for type in invalidTypes {
            let messageId: MessageId = .unique

            // Create a new message in the database with specific type
            try database.createMessage(id: messageId, authorId: currentUserId, type: type)

            // Simulate `dispatchEphemeralMessageAction` call
            let completionError = try waitFor {
                messageUpdater.dispatchEphemeralMessageAction(
                    messageId: messageId,
                    action: .unique,
                    completion: $0
                )
            }

            // Assert `MessageEditing` error is received
            XCTAssertTrue(completionError is ClientError.MessageEditing)
        }
    }

    func test_dispatchEphemeralMessageAction_propagatesDatabaseError_beforeAPICall() throws {
        // Update database container to throw the error on write
        let databaseError = TestError()
        database.write_errorResponse = databaseError

        // Simulate `dispatchEphemeralMessageAction` call
        let completionError = try waitFor {
            messageUpdater.dispatchEphemeralMessageAction(
                messageId: .unique,
                action: .unique,
                completion: $0
            )
        }

        // Assert database error is propagated
        XCTAssertEqual(completionError as? TestError, databaseError)
    }

    func test_dispatchEphemeralMessageAction_propagatesDatabaseError_afterAPICall() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let currentUserId: UserId = .unique

        // Create current user is the database
        try database.createCurrentUser(id: currentUserId)
        // Create channel is the database
        try database.createChannel(cid: cid, withMessages: false)
        // Create a new `ephemeral` message in the database
        try database.createMessage(id: messageId, authorId: currentUserId, type: .ephemeral)

        let action = AttachmentAction(
            name: .unique,
            value: .unique,
            style: .primary,
            type: .button,
            text: .unique
        )

        // Simulate `dispatchEphemeralMessageAction`
        nonisolated(unsafe) var completionCalledError: Error?
        messageUpdater.dispatchEphemeralMessageAction(
            messageId: messageId,
            action: action
        ) { error in
            completionCalledError = error
        }

        // Assert endpoint is called.
        let endpoint: Endpoint<MessageActionResponse> = .runMessageAction(
            id: messageId,
            messageActionRequest: MessageActionRequest(formData: [action.name: action.value])
        )
        AssertAsync.willBeEqual(apiClient.request_endpoint, AnyEndpoint(endpoint))

        // Update database container to throw the error on write
        let databaseError = TestError()
        database.write_errorResponse = databaseError

        // Simulate message response.
        let messagePayload: MessageActionResponse = .dummy(
            message: .dummy(
                messageId: messageId,
                authorUserId: currentUserId,
                cid: cid
            )
        )
        apiClient.test_simulateResponse(.success(messagePayload))

        // Assert database error is propagated.
        AssertAsync.willBeEqual(completionCalledError as? TestError, databaseError)
    }

    // MARK: - Transcribe

    func test_transcribe_makesCorrectAPICallAndMarksUntranscribedRecordingsPending() throws {
        let messageId: MessageId = .unique
        try createMessageWithVoiceRecordings(messageId: messageId)

        messageUpdater.transcribe(messageId: messageId)

        XCTAssertEqual(apiClient.waitForRequest(), AnyEndpoint(.transcribeMessage(id: messageId)))
        let transcripts = try voiceTranscripts(messageId: messageId)
        XCTAssertEqual(transcripts[0]?.status, .pending)
        XCTAssertEqual(transcripts[1]?.status, .completed)
        XCTAssertEqual(transcripts[1]?.text, "Already transcribed")
    }

    func test_transcribe_whenSuccess_thenKeepsPendingTranscripts() throws {
        let messageId: MessageId = .unique
        try createMessageWithVoiceRecordings(messageId: messageId)
        apiClient.test_mockResponseResult(Result<EmptyResponse, Error>.success(EmptyResponse()))

        let completionError = try waitFor { messageUpdater.transcribe(messageId: messageId, completion: $0) }

        XCTAssertNil(completionError)
        XCTAssertEqual(try voiceTranscripts(messageId: messageId)[0]?.status, .pending)
    }

    func test_transcribe_whenFailure_thenRemovesPendingTranscriptsAndPropagatesError() throws {
        let messageId: MessageId = .unique
        try createMessageWithVoiceRecordings(messageId: messageId)
        let testError = TestError()
        apiClient.test_mockResponseResult(Result<EmptyResponse, Error>.failure(testError))

        let completionError = try waitFor { messageUpdater.transcribe(messageId: messageId, completion: $0) }

        XCTAssertEqual(completionError as? TestError, testError)
        let transcripts = try voiceTranscripts(messageId: messageId)
        XCTAssertNil(transcripts[0])
        XCTAssertEqual(transcripts[1]?.status, .completed)
    }

    func test_transcribe_whenMessageIsNotStored_thenMakesAPICall() throws {
        let messageId: MessageId = .unique
        let testError = TestError()
        apiClient.test_mockResponseResult(Result<EmptyResponse, Error>.failure(testError))

        let completionError = try waitFor { messageUpdater.transcribe(messageId: messageId, completion: $0) }

        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(.transcribeMessage(id: messageId)))
        XCTAssertEqual(completionError as? TestError, testError)
    }

    func test_transcribe_whenEveryVoiceRecordingHasTranscript_thenFailsWithoutAPICall() throws {
        let messageId: MessageId = .unique
        try createMessageWithVoiceRecordings(
            messageId: messageId,
            attachments: [
                .voiceRecording(voiceTranscript: AttachmentTranscriptResponse(status: "completed", text: "Already transcribed")),
                .voiceRecording(voiceTranscript: AttachmentTranscriptResponse(status: "pending")),
                .voiceRecording(voiceTranscript: AttachmentTranscriptResponse(error: "too_large", status: "failed")),
                .audio()
            ]
        )

        let completionError = try waitFor { messageUpdater.transcribe(messageId: messageId, completion: $0) }

        XCTAssertTrue(completionError is ClientError.MessageAlreadyTranscribed)
        XCTAssertNil(apiClient.request_endpoint)
        let transcripts = try voiceTranscripts(messageId: messageId)
        XCTAssertEqual(transcripts.map(\.?.status), [.completed, .pending, .failed])
    }

    func test_transcribe_whenEveryVoiceRecordingHasTranscript_thenAsyncThrows() async throws {
        let messageId: MessageId = .unique
        try createMessageWithVoiceRecordings(
            messageId: messageId,
            attachments: [.voiceRecording(voiceTranscript: AttachmentTranscriptResponse(status: "completed", text: "Done"))]
        )

        await XCTAssertAsyncFailure(
            try await messageUpdater.transcribe(messageId: messageId),
            expectedErrorHandler: { $0 is ClientError.MessageAlreadyTranscribed }
        )
        XCTAssertNil(apiClient.request_endpoint)
    }

    func test_transcribe_whenMessageHasNoVoiceRecording_thenMakesAPICall() throws {
        let messageId: MessageId = .unique
        try createMessageWithVoiceRecordings(messageId: messageId, attachments: [.audio()])

        messageUpdater.transcribe(messageId: messageId)

        XCTAssertEqual(apiClient.waitForRequest(), AnyEndpoint(.transcribeMessage(id: messageId)))
    }

    private func createMessageWithVoiceRecordings(
        messageId: MessageId,
        attachments: [MessageAttachmentPayload] = [
            .voiceRecording(),
            .voiceRecording(voiceTranscript: AttachmentTranscriptResponse(status: "completed", text: "Already transcribed")),
            .audio()
        ]
    ) throws {
        let cid: ChannelId = .unique
        try database.createChannel(cid: cid)
        try database.createMessage(id: messageId, cid: cid, attachments: attachments)
    }

    /// The transcripts of the message's voice recordings, in the order they were created.
    private func voiceTranscripts(messageId: MessageId) throws -> [VoiceTranscript?] {
        try database.readSynchronously { session in
            let message = try XCTUnwrap(session.message(id: messageId)).asModel()
            return message.voiceRecordingAttachments
                .sorted { $0.id.index < $1.id.index }
                .map(\.payload.voiceTranscript)
        }
    }

    // MARK: - Translate message

    func test_translate_makesCorrectAPICall() throws {
        let messageId: MessageId = .unique
        let language = TranslationLanguage.allCases.randomElement()!

        // Make translate call
        messageUpdater.translate(messageId: messageId, to: language)

        // Assert correct endpoint is called.
        XCTAssertEqual(
            apiClient.request_endpoint,
            AnyEndpoint(
                .translateMessage(
                    id: messageId,
                    translateMessageRequest: TranslateMessageRequest(language: language)
                )
            )
        )
    }

    func test_translate_propagatesSuccessfulResponse() throws {
        let messageId: MessageId = .unique
        let language = TranslationLanguage.allCases.randomElement()!
        let cid: ChannelId = .unique

        try database.createChannel(cid: cid)

        // Make translate call
        nonisolated(unsafe) var completionCalled = false
        messageUpdater.translate(messageId: messageId, to: language) { result in
            completionCalled = true
            XCTAssertNil(result.error)
        }

        // Simulate successful response
        apiClient.test_simulateResponse(
            Result<TranslateMessageResponse, Error>.success(
                .dummy(
                    message: .dummy(
                        messageId: messageId,
                        authorUserId: .unique,
                        cid: cid
                    )
                )
            )
        )

        AssertAsync.willBeTrue(completionCalled)
    }

    func test_translate_propagatesRequestError() throws {
        let messageId: MessageId = .unique
        let language = TranslationLanguage.allCases.randomElement()!

        // Make translate call
        nonisolated(unsafe) var completionCalled = false
        let testError = TestError()
        messageUpdater.translate(messageId: messageId, to: language) { result in
            completionCalled = true
            XCTAssertEqual(result.error as? TestError, testError)
        }

        // Simulate failure response
        apiClient.test_simulateResponse(
            Result<TranslateMessageResponse, Error>.failure(testError)
        )

        AssertAsync.willBeTrue(completionCalled)
    }

    func test_translate_propagatesDatabaseError() throws {
        let messageId: MessageId = .unique
        let language = TranslationLanguage.allCases.randomElement()!
        let cid: ChannelId = .unique

        try database.createChannel(cid: cid)

        // Update database container to throw the error on write
        let testError = TestError()
        database.write_errorResponse = testError

        // Make translate call
        nonisolated(unsafe) var completionCalled = false
        messageUpdater.translate(messageId: messageId, to: language) { result in
            completionCalled = true
            XCTAssertEqual(result.error as? TestError, testError)
        }

        // Simulate successful response
        apiClient.test_simulateResponse(
            Result<TranslateMessageResponse, Error>.success(
                .dummy(
                    message: .dummy(
                        messageId: messageId,
                        authorUserId: .unique,
                        cid: cid
                    )
                )
            )
        )

        AssertAsync.willBeTrue(completionCalled)
    }

    // MARK: - Marks

    func test_addMark_makesCorrectAPICall() {
        let messageId: MessageId = .unique

        messageUpdater.addMark(.played, cid: .unique, messageId: messageId)

        XCTAssertEqual(
            apiClient.waitForRequest(),
            AnyEndpoint(
                .createMessageMark(
                    id: messageId,
                    createMessageMarkRequest: CreateMessageMarkRequest(type: "played")
                )
            )
        )
    }

    func test_addMark_whenSuccess_savesOwnMark() throws {
        let currentUserId: UserId = .unique
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let markedAt = Date(timeIntervalSince1970: 100)
        try database.createCurrentUser(id: currentUserId)
        try database.createMessage(id: messageId, cid: cid)
        try saveChannelAllowingMarks(cid: cid)

        let error = try waitFor { done in
            messageUpdater.addMark(.played, cid: cid, messageId: messageId, completion: done)
            _ = apiClient.waitForRequest()
            apiClient.test_simulateResponse(
                Result<CreateMessageMarkResponse, Error>.success(
                    CreateMessageMarkResponse(
                        created: true,
                        mark: MessageMarkResponse(createdAt: markedAt, messageId: messageId, type: "played", userId: currentUserId)
                    )
                )
            )
        }

        XCTAssertNil(error)
        let message = try XCTUnwrap(database.viewContext.message(id: messageId)?.asModel())
        XCTAssertEqual(
            message.currentUserMarks,
            [MessageMark(type: .played, messageId: messageId, userId: currentUserId, createdAt: markedAt)]
        )
    }

    func test_addMark_whenMessageIsSentByCurrentUser_sendsNothing() throws {
        let currentUserId: UserId = .unique
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        try database.createCurrentUser(id: currentUserId)
        try database.createMessage(id: messageId, authorId: currentUserId, cid: cid)
        try saveChannelAllowingMarks(cid: cid)

        try assertAddMarkSendsNothing(.played, cid: cid, messageId: messageId)
    }

    func test_addMark_whenMessageHasCurrentUserMarkOfType_sendsNothing() throws {
        let currentUserId: UserId = .unique
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        try database.createCurrentUser(id: currentUserId)
        try database.createMessage(id: messageId, cid: cid)
        try saveChannelAllowingMarks(cid: cid)
        try database.writeSynchronously { session in
            session.message(id: messageId)?.addMark(
                MessageMark(type: .played, messageId: messageId, userId: currentUserId, createdAt: .unique),
                currentUserId: currentUserId
            )
        }

        try assertAddMarkSendsNothing(.played, cid: cid, messageId: messageId)
    }

    func test_addMark_whenChannelTypeDoesNotListType_sendsNothing() throws {
        let cid: ChannelId = .unique
        try saveChannelAllowingMarks(cid: cid, markTypes: [.played])

        try assertAddMarkSendsNothing("acme.viewed", cid: cid, messageId: .unique)
    }

    func test_addMark_whenUserLacksCapability_sendsNothing() throws {
        let cid: ChannelId = .unique
        try saveChannelAllowingMarks(cid: cid, ownCapabilities: [])

        try assertAddMarkSendsNothing(.played, cid: cid, messageId: .unique)
    }

    func test_addMark_whenFailure_propagatesError() throws {
        let messageId: MessageId = .unique
        try database.createMessage(id: messageId)
        let testError = TestError()

        let error = try waitFor { done in
            messageUpdater.addMark(.played, cid: .unique, messageId: messageId, completion: done)
            _ = apiClient.waitForRequest()
            apiClient.test_simulateResponse(Result<CreateMessageMarkResponse, Error>.failure(testError))
        }

        XCTAssertEqual(error as? TestError, testError)
        XCTAssertEqual(try database.viewContext.message(id: messageId)?.asModel().currentUserMarks, [])
    }

    func test_loadMarks_makesCorrectAPICall() {
        let messageId: MessageId = .unique

        messageUpdater.loadMarks(messageId: messageId, type: .played, limit: 50, next: "cursor") { _ in }

        XCTAssertEqual(
            apiClient.request_endpoint,
            AnyEndpoint(
                .queryMessageMarks(
                    id: messageId,
                    queryMessageMarksRequest: QueryMessageMarksRequest(
                        filter: QueryMessageMarksFilter(type: "played"),
                        limit: 50,
                        next: "cursor"
                    )
                )
            )
        )
    }

    func test_loadMarks_whenSuccess_returnsMarksWithUsers() throws {
        let messageId: MessageId = .unique
        let userId: UserId = .unique
        let markedAt = Date(timeIntervalSince1970: 100)

        let result = try waitFor { done in
            messageUpdater.loadMarks(messageId: messageId, type: nil, limit: nil, next: nil, completion: done)
            apiClient.test_simulateResponse(
                Result<QueryMessageMarksResponse, Error>.success(
                    QueryMessageMarksResponse(
                        marks: [
                            MessageMarkWithUserResponse(
                                createdAt: markedAt,
                                messageId: messageId,
                                type: "played",
                                user: .dummy(userId: userId),
                                userId: userId
                            )
                        ],
                        next: "next"
                    )
                )
            )
        }

        let page = try result.get()
        XCTAssertEqual(page.next, "next")
        XCTAssertEqual(page.marks.map(\.type), [.played])
        XCTAssertEqual(page.marks.map(\.messageId), [messageId])
        XCTAssertEqual(page.marks.map(\.userId), [userId])
        XCTAssertEqual(page.marks.map(\.createdAt), [markedAt])
        XCTAssertEqual(page.marks.map(\.user?.id), [userId])
    }

    func test_loadMarks_whenFailure_propagatesError() throws {
        let testError = TestError()

        let result = try waitFor { done in
            messageUpdater.loadMarks(messageId: .unique, type: nil, limit: nil, next: nil, completion: done)
            apiClient.test_simulateResponse(Result<QueryMessageMarksResponse, Error>.failure(testError))
        }

        XCTAssertEqual(result.error as? TestError, testError)
    }

    private func saveChannelAllowingMarks(
        cid: ChannelId,
        markTypes: [MessageMarkType] = [.played],
        ownCapabilities: [String] = [ChannelCapability.sendMessageMark.rawValue]
    ) throws {
        try database.writeSynchronously { session in
            try session.saveChannel(
                payload: self.dummyPayload(
                    with: cid,
                    numberOfMessages: 0,
                    channelConfig: ChannelConfig(markTypes: markTypes),
                    ownCapabilities: ownCapabilities
                )
            )
        }
    }

    private func assertAddMarkSendsNothing(
        _ type: MessageMarkType,
        cid: ChannelId,
        messageId: MessageId,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let error = try waitFor { done in
            messageUpdater.addMark(type, cid: cid, messageId: messageId, completion: done)
        }

        XCTAssertNil(error, file: file, line: line)
        XCTAssertNil(apiClient.request_endpoint, file: file, line: line)
    }

    // MARK: - Mark read

    func test_markThreadRead_whenSuccess() throws {
        let exp = expectation(description: "mark thread completion")
        let threadId = MessageId.unique
        let cid = ChannelId.unique

        messageUpdater.markThreadRead(cid: cid, threadId: threadId) { error in
            XCTAssertNil(error)
            exp.fulfill()
        }

        apiClient.test_simulateResponse(.success(EmptyResponse()))

        wait(for: [exp], timeout: defaultTimeout)

        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(.markRead(type: cid.type.rawValue, id: cid.id, markReadRequest: MarkReadRequest(threadId: threadId))))
    }

    func test_markThreadRead_whenFailure() throws {
        let exp = expectation(description: "mark thread completion")
        let threadId = MessageId.unique
        let cid = ChannelId.unique

        messageUpdater.markThreadRead(cid: cid, threadId: threadId) { error in
            XCTAssertNotNil(error)
            exp.fulfill()
        }

        let response = Result<EmptyResponse, Error>.failure(TestError())
        apiClient.test_simulateResponse(response)

        wait(for: [exp], timeout: defaultTimeout)

        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(.markRead(type: cid.type.rawValue, id: cid.id, markReadRequest: MarkReadRequest(threadId: threadId))))
    }

    // MARK: Mark unread

    func test_markThreadUnread_whenSuccess() throws {
        let exp = expectation(description: "mark thread completion")
        let threadId = MessageId.unique
        let cid = ChannelId.unique

        messageUpdater.markThreadUnread(cid: cid, threadId: threadId) { error in
            XCTAssertNil(error)
            exp.fulfill()
        }

        apiClient.test_simulateResponse(.success(EmptyResponse()))

        wait(for: [exp], timeout: defaultTimeout)

        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(.markUnread(type: cid.type.rawValue, id: cid.id, markUnreadRequest: MarkUnreadRequest(threadId: threadId))))
    }

    func test_markThreadUnread_whenFailure() throws {
        let exp = expectation(description: "mark thread completion")
        let threadId = MessageId.unique
        let cid = ChannelId.unique

        messageUpdater.markThreadUnread(cid: cid, threadId: threadId) { error in
            XCTAssertNotNil(error)
            exp.fulfill()
        }

        let response = Result<EmptyResponse, Error>.failure(TestError())
        apiClient.test_simulateResponse(response)

        wait(for: [exp], timeout: defaultTimeout)

        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(.markUnread(type: cid.type.rawValue, id: cid.id, markUnreadRequest: MarkUnreadRequest(threadId: threadId))))
    }

    // MARK: updateThread

    func test_updateThread_whenSuccess() throws {
        let exp = expectation(description: "update thread completion")
        let threadId = MessageId.unique

        messageUpdater.updateThread(
            for: threadId,
            request: ThreadPartialUpdateRequest(set: ["title": .string("test")], unset: nil)
        ) { result in
            XCTAssertNil(result.error)
            XCTAssertEqual(result.value?.parentMessageId, threadId)
            exp.fulfill()
        }

        apiClient.test_simulateResponse(.success(ThreadPartialUpdateResponse(thread: .dummy(parentMessageId: threadId))))

        wait(for: [exp], timeout: defaultTimeout)
    }

    func test_updateThread_whenFailure() throws {
        let exp = expectation(description: "update thread completion")
        let threadId = MessageId.unique

        messageUpdater.updateThread(
            for: threadId,
            request: ThreadPartialUpdateRequest(set: ["title": .string("test")], unset: nil)
        ) { result in
            XCTAssertNotNil(result.error)
            exp.fulfill()
        }

        let response = Result<ThreadPartialUpdateResponse, Error>.failure(TestError())
        apiClient.test_simulateResponse(response)

        wait(for: [exp], timeout: defaultTimeout)
    }

    // MARK: loadThread

    func test_loadThread_sendsCorrectAPICall() throws {
        let threadId = MessageId.unique
        let query = ThreadQuery(
            messageId: threadId,
            watch: true,
            replyLimit: 5,
            participantLimit: 15,
            memberLimit: 20
        )

        messageUpdater.loadThread(query: query) { _ in }

        let expectedEndpoint: Endpoint<ThreadPayloadResponse> = .getThread(
            messageId: threadId,
            watch: true,
            replyLimit: 5,
            participantLimit: 15,
            memberLimit: 20,
            requiresConnectionId: true
        )
        AssertAsync.willBeEqual(apiClient.request_endpoint, AnyEndpoint(expectedEndpoint))
    }

    func test_loadThread_whenMemberLimitIsNotSet_thenMemberLimitIsNotSent() throws {
        let threadId = MessageId.unique

        messageUpdater.loadThread(query: .init(messageId: threadId)) { _ in }

        AssertAsync.willBeTrue(apiClient.request_endpoint != nil)
        let queryItems = try XCTUnwrap(apiClient.request_endpoint).queryItemsAsDictionary()
        XCTAssertNil(queryItems["member_limit"])
        XCTAssertEqual(queryItems["reply_limit"] as? String, "3")
        XCTAssertEqual(queryItems["participant_limit"] as? String, "10")
    }

    func test_loadThread_whenSuccess() throws {
        let exp = expectation(description: "load thread completion")
        let threadId = MessageId.unique

        messageUpdater.loadThread(query: .init(messageId: threadId)) { result in
            XCTAssertNil(result.error)
            XCTAssertEqual(result.value?.parentMessageId, threadId)
            XCTAssertEqual(result.value?.title, "TEST")
            exp.fulfill()
        }

        apiClient.test_simulateResponse(.success(ThreadPayloadResponse(thread: .dummy(parentMessageId: threadId, title: "TEST"))))

        wait(for: [exp], timeout: defaultTimeout)
    }

    func test_loadThread_whenFailure() throws {
        let exp = expectation(description: "load thread completion")
        let threadId = MessageId.unique

        messageUpdater.loadThread(query: .init(messageId: threadId)) { result in
            XCTAssertNotNil(result.error)
            exp.fulfill()
        }

        let response = Result<ThreadPayloadResponse, Error>.failure(TestError())
        apiClient.test_simulateResponse(response)

        wait(for: [exp], timeout: defaultTimeout)
    }

    // MARK: - Update Partial Message Tests

    func test_updatePartialMessage_makesCorrectAPICall() throws {
        let messageId: MessageId = .unique
        let text: String = .unique
        let extraData: [String: RawJSON] = ["custom": .number(1)]
        let attachments: [AnyAttachmentPayload] = [.mockImage]
        
        let expectedAttachmentPayloads: [RawJSON] = attachments.compactMap { attachment in
            guard var payload = attachment.payload.rawJSON?.dictionaryValue else { return nil }
            payload["type"] = .string(attachment.type.rawValue)
            return .dictionary(payload)
        }

        let exp = expectation(description: "updatePartialMessage completes")
        
        // Call updatePartialMessage
        messageUpdater.updatePartialMessage(
            messageId: messageId,
            text: text,
            attachments: attachments,
            extraData: extraData
        ) { _ in
            exp.fulfill()
        }

        // Simulate successful API response
        apiClient.test_simulateResponse(
            .success(UpdateMessagePartialResponse.dummy(message: .dummy(messageId: messageId)))
        )

        // Assert correct endpoint is called
        var expectedSet: [String: RawJSON] = extraData
        expectedSet["text"] = .string(text)
        expectedSet["attachments"] = .array(expectedAttachmentPayloads)
        let expectedEndpoint: Endpoint<UpdateMessagePartialResponse> = .updateMessagePartial(
            id: messageId,
            updateMessagePartialRequest: UpdateMessagePartialRequest(set: expectedSet)
        )
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(expectedEndpoint))
        
        wait(for: [exp], timeout: defaultTimeout)
    }

    // The backend parses the `set` map with flattened semantics, therefore attachment
    // custom fields must not be nested under `custom`.
    func test_updatePartialMessage_encodesSetWithFlattenedCustomFields() throws {
        let messageId: MessageId = .unique
        let text: String = .unique
        let extraData: [String: RawJSON] = ["secret": .number(42)]
        let attachmentPayload = TestAttachmentPayload.unique

        let exp = expectation(description: "updatePartialMessage completes")
        messageUpdater.updatePartialMessage(
            messageId: messageId,
            text: text,
            attachments: [AnyAttachmentPayload(payload: attachmentPayload)],
            extraData: extraData
        ) { _ in
            exp.fulfill()
        }

        apiClient.test_simulateResponse(
            .success(UpdateMessagePartialResponse.dummy(message: .dummy(messageId: messageId)))
        )
        wait(for: [exp], timeout: defaultTimeout)

        let body = try XCTUnwrap(apiClient.request_endpoint?.body)
        let encodedBody = try JSONEncoder.default.encode(body)
        let json = try JSONDecoder.default.decode(RawJSON.self, from: encodedBody)

        let set = try XCTUnwrap(json["set"])
        XCTAssertEqual(.string(text), set["text"])
        XCTAssertEqual(.number(42), set["secret"])

        let encodedAttachment = try XCTUnwrap(set["attachments"]?[0])
        XCTAssertEqual(.string(TestAttachmentPayload.type.rawValue), encodedAttachment["type"])
        XCTAssertEqual(.string(attachmentPayload.name), encodedAttachment["name"])
        XCTAssertEqual(.number(Double(attachmentPayload.number)), encodedAttachment["number"])
        XCTAssertNil(encodedAttachment["custom"])
    }

    func test_updatePartialMessage_propagatesNetworkError() throws {
        let messageId: MessageId = .unique
        let networkError = TestError()

        let exp = expectation(description: "updatePartialMessage completes")
        
        // Call updatePartialMessage and store result
        nonisolated(unsafe) var completionCalledError: Error?
        messageUpdater.updatePartialMessage(messageId: messageId) { result in
            if case let .failure(error) = result {
                completionCalledError = error
            }
            exp.fulfill()
        }

        // Simulate API response with error
        apiClient.test_simulateResponse(Result<UpdateMessagePartialResponse, Error>.failure(networkError))

        wait(for: [exp], timeout: defaultTimeout)
        
        // Assert error is propagated
        XCTAssertEqual(completionCalledError as? TestError, networkError)
    }

    func test_updatePartialMessage_savesMessageToDatabase() throws {
        let currentUserId: UserId = .unique
        let messageId: MessageId = .unique
        let cid: ChannelId = .unique
        let text: String = .unique

        try database.createCurrentUser(id: currentUserId)
        try database.createChannel(cid: cid)

        let exp = expectation(description: "updatePartialMessage completes")
        
        // Call updatePartialMessage
        nonisolated(unsafe) var receivedMessage: ChatMessage?
        messageUpdater.updatePartialMessage(
            messageId: messageId,
            text: text
        ) { result in
            if case let .success(message) = result {
                receivedMessage = message
            }
            exp.fulfill()
        }

        // Simulate successful API response
        let messagePayload = MessagePayload.dummy(
            messageId: messageId,
            authorUserId: currentUserId,
            text: text,
            cid: cid
        )
        apiClient.test_simulateResponse(Result<UpdateMessagePartialResponse, Error>.success(.dummy(message: messagePayload)))

        wait(for: [exp], timeout: defaultTimeout)
        
        // Assert message is saved and returned correctly
        XCTAssertNotNil(receivedMessage)
        XCTAssertEqual(receivedMessage?.id, messageId)
        XCTAssertEqual(receivedMessage?.text, text)
        XCTAssertEqual(receivedMessage?.author.id, currentUserId)
    }

    // MARK: - Live Location

    func test_updateLiveLocation_success() throws {
        let currentUserId: UserId = .unique
        let deviceId = "device-123"
        let messageId: MessageId = .unique
        let userId: UserId = .unique
        let cid: ChannelId = .unique
        let initialLatitude = 10.0
        let initialLongitude = 20.0
        let updatedLatitude = 30.0
        let updatedLongitude = 40.0

        // Create current user and device
        try database.createCurrentUser(id: currentUserId, currentDeviceId: deviceId)
        try database.createChannel(cid: cid)
        // Create a message with a live location
        try database.createMessage(
            id: messageId,
            cid: cid,
            location: .dummy(
                endAt: Date().addingTimeInterval(1000),
                latitude: initialLatitude,
                longitude: initialLongitude
            )
        )

        // Prepare API response
        let payload = SharedLocation.dummy(
            channelId: cid,
            createdByDeviceId: deviceId,
            endAt: Date().addingTimeInterval(1000),
            latitude: updatedLatitude,
            longitude: updatedLongitude,
            messageId: messageId,
            userId: userId
        )
        apiClient.test_mockResponseResult(.success(payload))

        let exp = expectation(description: "updateLiveLocation completes")
        nonisolated(unsafe) var result: Result<SharedLocation, Error>?
        messageUpdater.updateLiveLocation(
            messageId: messageId,
            locationInfo: .init(latitude: updatedLatitude, longitude: updatedLongitude)
        ) {
            result = $0
            exp.fulfill()
        }
        wait(for: [exp], timeout: defaultTimeout)
        let sharedLocation = try result?.get()
        XCTAssertEqual(sharedLocation?.latitude, updatedLatitude)
        XCTAssertEqual(sharedLocation?.longitude, updatedLongitude)
        XCTAssertEqual(sharedLocation?.messageId, messageId)
        XCTAssertEqual(sharedLocation?.channelId, cid)
        XCTAssertEqual(sharedLocation?.userId, userId)
        XCTAssertEqual(sharedLocation?.createdByDeviceId, deviceId)
    }

    func test_updateLiveLocation_liveLocationExpired_propagatesError() throws {
        let currentUserId: UserId = .unique
        let deviceId = "device-123"
        let messageId: MessageId = .unique
        let cid: ChannelId = .unique
        try database.createCurrentUser(id: currentUserId, currentDeviceId: deviceId)
        try database.createChannel(cid: cid)
        // Create a message with a static location (no endAt)
        try database.createMessage(
            id: messageId,
            cid: cid,
            location: .dummy(
                endAt: .distantPast,
                latitude: 1,
                longitude: 1
            )
        )
        let result = try waitFor {
            messageUpdater.updateLiveLocation(
                messageId: messageId,
                locationInfo: .init(latitude: 3, longitude: 4),
                completion: $0
            )
        }
        XCTAssertTrue(result.error is ClientError.MessageDoesNotHaveLiveLocationAttachment)
    }

    func test_updateLiveLocation_noCurrentUserDevice_propagatesError() throws {
        let currentUserId: UserId = .unique
        let messageId: MessageId = .unique
        let cid: ChannelId = .unique
        try database.createCurrentUser(id: currentUserId, currentDeviceId: nil)
        try database.createChannel(cid: cid)
        try database.createMessage(
            id: messageId,
            cid: cid,
            location: .dummy(
                endAt: Date().addingTimeInterval(1000),
                latitude: 2,
                longitude: 3
            )
        )
        let result = try waitFor {
            messageUpdater.updateLiveLocation(
                messageId: messageId,
                locationInfo: .init(latitude: 1, longitude: 2),
                completion: $0
            )
        }
        XCTAssertTrue(result.error is ClientError.CurrentUserDoesNotExist)
    }

    func test_updateLiveLocation_apiFailure_propagatesError() throws {
        let currentUserId: UserId = .unique
        let deviceId = "device-123"
        let messageId: MessageId = .unique
        let cid: ChannelId = .unique
        try database.createCurrentUser(id: currentUserId, currentDeviceId: deviceId)
        try database.createChannel(cid: cid)
        try database.createMessage(
            id: messageId,
            cid: cid,
            location: .dummy(
                endAt: Date().addingTimeInterval(1000),
                latitude: 2,
                longitude: 3
            )
        )

        let testError = TestError()
        apiClient.test_mockResponseResult(Result<SharedLocation, Error>.failure(testError))

        let result = try waitFor {
            messageUpdater.updateLiveLocation(
                messageId: messageId,
                locationInfo: .init(latitude: 1, longitude: 2),
                completion: $0
            )
        }
        XCTAssertEqual(result.error as? TestError, testError)
    }

    func test_stopLiveLocationSharing_success() throws {
        let currentUserId: UserId = .unique
        let deviceId = "device-123"
        let messageId: MessageId = .unique
        let cid: ChannelId = .unique
        let latitude = 10.0
        let longitude = 20.0
        let endAt = Date().addingTimeInterval(1000)
        try database.createCurrentUser(id: currentUserId, currentDeviceId: deviceId)
        try database.createChannel(cid: cid)
        // Create a message with a live location
        try database.createMessage(
            id: messageId,
            cid: cid,
            location: .dummy(
                endAt: endAt,
                latitude: latitude,
                longitude: longitude
            )
        )

        // Prepare API response
        let payload = SharedLocation.dummy(
            channelId: cid,
            createdByDeviceId: deviceId,
            endAt: Date(),
            latitude: latitude,
            longitude: longitude,
            messageId: messageId,
            userId: .unique
        )
        apiClient.test_mockResponseResult(.success(payload))

        let exp = expectation(description: "stopLiveLocationSharing completes")
        nonisolated(unsafe) var result: Result<SharedLocation, Error>?
        messageUpdater.stopLiveLocationSharing(messageId: messageId) {
            result = $0
            exp.fulfill()
        }
        wait(for: [exp], timeout: defaultTimeout)

        let sharedLocation = try result?.get()
        XCTAssertEqual(sharedLocation?.latitude, latitude)
        XCTAssertEqual(sharedLocation?.longitude, longitude)
        XCTAssertEqual(sharedLocation?.messageId, messageId)
        XCTAssertEqual(sharedLocation?.channelId, cid)
        XCTAssertEqual(sharedLocation?.createdByDeviceId, deviceId)
        XCTAssertEqual(sharedLocation?.isLiveSharingActive, false)
    }

    func test_stopLiveLocationSharing_noCurrentUserDevice_propagatesError() throws {
        let currentUserId: UserId = .unique
        let messageId: MessageId = .unique
        let cid: ChannelId = .unique
        try database.createCurrentUser(id: currentUserId, currentDeviceId: nil)
        try database.createChannel(cid: cid)
        try database.createMessage(
            id: messageId,
            cid: cid,
            location: .dummy(
                endAt: Date().addingTimeInterval(1000),
                latitude: 2,
                longitude: 3
            )
        )
        let result = try waitFor {
            messageUpdater.stopLiveLocationSharing(messageId: messageId, completion: $0)
        }
        XCTAssertTrue(result.error is ClientError.CurrentUserDoesNotExist)
    }

    func test_stopLiveLocationSharing_apiFailure_revertsOptimisticUpdate() throws {
        let currentUserId: UserId = .unique
        let deviceId = "device-123"
        let messageId: MessageId = .unique
        let cid: ChannelId = .unique
        let originalEndAt = Date.distantFuture
        try database.createCurrentUser(id: currentUserId, currentDeviceId: deviceId)
        try database.createChannel(cid: cid)
        // Create a message with a live location
        try database.createMessage(
            id: messageId,
            cid: cid,
            location: .dummy(
                endAt: originalEndAt,
                latitude: 2,
                longitude: 3
            )
        )
        let testError = TestError()
        apiClient.test_mockResponseResult(Result<SharedLocation, Error>.failure(testError))
        let result = try waitFor {
            messageUpdater.stopLiveLocationSharing(messageId: messageId, completion: $0)
        }
        XCTAssertEqual(result.error as? TestError, testError)
        // The optimistic update should be reverted
        let message = try XCTUnwrap(database.viewContext.message(id: messageId))
        let newEndAt = message.location?.endAt?.bridgeDate
        AssertAsync.willBeEqual(newEndAt?.timeIntervalSince1970, originalEndAt.timeIntervalSince1970)
    }
}

// MARK: - Helpers

extension MessageUpdater_Tests {
    private func AssertLoadReplies(
        cid: ChannelId,
        expectedNewestReplyAt: Date?,
        for repliesPayload: MessageRepliesPayload,
        with pagination: MessagesPagination,
        line: UInt = #line,
        file: StaticString = #filePath
    ) throws {
        // GIVEN
        let parentMessageId = MessageId.unique
        try database.createChannel(cid: cid)
        try database.writeSynchronously { session in
            try session.saveMessage(
                payload: .dummy(messageId: parentMessageId, text: "Example", cid: cid),
                syncOwnReactions: false,
                cache: nil
            )
        }

        // WHEN
        let exp = expectation(description: "load replies completes")
        messageUpdater.loadReplies(cid: cid, messageId: parentMessageId, pagination: pagination, paginationStateHandler: paginationStateHandler) { _ in
            exp.fulfill()
        }
        apiClient.test_simulateResponse(Result<MessageRepliesPayload, Error>.success(repliesPayload))
        waitForExpectations(timeout: defaultTimeout)

        // THEN
        let parentMessageDTO = try XCTUnwrap(database.viewContext.message(id: parentMessageId))
        XCTAssertEqual(parentMessageDTO.newestReplyAt?.bridgeDate, expectedNewestReplyAt)
    }

    private func AssertLoadReplies(
        shouldClearCurrentMessagesExcludingLocalOnly shouldClear: Bool,
        for pagination: MessagesPagination,
        line: UInt = #line,
        file: StaticString = #filePath
    ) throws {
        func showsInsideThread(messageIds: [MessageId]) throws -> [Bool] {
            try database.readSynchronously { session in
                messageIds
                    .compactMap { session.message(id: $0) }
                    .map(\.showInsideThread)
            }
        }
        
        let parentMessageId = MessageId.unique
        let currentUserId: UserId = .unique
        let currentMessageIds: [MessageId] = [.unique, .unique, .unique]
        let messageIds: [MessageId] = [.unique, .unique, .unique]
        let cid: ChannelId = .unique

        // Save current messages
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: .dummy(userId: currentUserId, role: .user))
            let channelDTO = try session.saveChannel(payload: .dummy(channel: .dummy(cid: cid)))
            let parentMessage = try session.saveMessage(
                payload: .dummy(messageId: parentMessageId, cid: cid),
                channelDTO: channelDTO,
                syncOwnReactions: false,
                cache: nil
            )
            try currentMessageIds.enumerated().forEach { index, message in
                let currentMessage = try session.saveMessage(
                    payload: .dummy(type: index == 0 ? .error : .regular, messageId: message, cid: cid),
                    channelDTO: channelDTO,
                    syncOwnReactions: false,
                    cache: nil
                )
                currentMessage.showInsideThread = true
                parentMessage.replies.insert(currentMessage)
            }
        }

        try XCTAssertEqual(showsInsideThread(messageIds: currentMessageIds), [true, true, true])

        // Simulate `loadReplies` call
        let exp = expectation(description: "should load replies")
        messageUpdater.loadReplies(cid: cid, messageId: parentMessageId, pagination: pagination, paginationStateHandler: paginationStateHandler) { _ in
            exp.fulfill()
        }

        // Simulate API response with success
        let repliesPayload: MessageRepliesPayload = .init(
            messages: messageIds.map { .dummy(messageId: $0, authorUserId: .unique, cid: cid) }
        )
        apiClient.test_simulateResponse(Result<MessageRepliesPayload, Error>.success(repliesPayload))

        waitForExpectations(timeout: defaultTimeout)

        if shouldClear {
            // Previous current messages are not shown (excluding local messages).
            try XCTAssertEqual(
                showsInsideThread(messageIds: currentMessageIds).filter { $0 }.count,
                1,
                file: file,
                line: line
            )
        } else {
            // Previous current messages are not discarded.
            try XCTAssertEqual(
                showsInsideThread(messageIds: currentMessageIds),
                [true, true, true],
                file: file,
                line: line
            )
        }

        // Newly fetched messages are shown.
        try XCTAssertEqual(
            showsInsideThread(messageIds: messageIds),
            [true, true, true],
            file: file,
            line: line
        )
    }
    
    private func setUpAttachment<PayloadData>(
        attachment: ChatMessageAttachment<PayloadData>,
        messageId: MessageId = .unique,
        cid: ChannelId = .unique
    ) throws -> ChatMessageAttachment<PayloadData> where PayloadData: DownloadableAttachmentPayload {
        let attachmentId: AttachmentId = .init(cid: cid, messageId: messageId, index: 0)
        try database.createChannel(cid: cid, withMessages: false)
        try database.createMessage(id: messageId, cid: cid)
        nonisolated(unsafe) var result: ChatMessageAttachment<PayloadData>!
        try database.writeSynchronously { session in
            let anyPayload = AnyAttachmentPayload(type: attachment.type, payload: attachment.payload, localFileURL: nil)
            let dto = try session.createNewAttachment(attachment: anyPayload, id: attachmentId)
            guard let anyModel = dto.asAnyModel() else { throw ClientError.AttachmentDecoding() }
            guard let model = anyModel.attachment(payloadType: PayloadData.self) else { throw ClientError.AttachmentDecoding() }
            result = model
        }
        return result
    }
}

private extension AttachmentType {
    static let customLocation = Self(rawValue: "custom_location")
}

private struct LocationCoordinate: Codable, Hashable {
    let latitude: Double
    let longitude: Double
}

private struct CustomLocationAttachmentPayload: AttachmentPayload {
    static var type: AttachmentType = .customLocation

    var coordinate: LocationCoordinate
    
    var mapURL: URL
}

extension CustomLocationAttachmentPayload: AttachmentPayloadDownloading {
    var localStorageFileName: String {
        "\(coordinate.latitude)-\(coordinate.longitude)"
    }
    
    var remoteURL: URL {
        mapURL
    }
}

private typealias ChatMessageCustomLocationAttachment = ChatMessageAttachment<CustomLocationAttachmentPayload>
