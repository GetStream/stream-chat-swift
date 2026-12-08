//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation
@testable import StreamChat

class ChatMessageController_Mock: ChatMessageController, @unchecked Sendable {
    /// Creates a new mock instance of `ChatMessageController`.
    static func mock(
        currentUserId: UserId = "ID",
        cid: ChannelId? = nil,
        messageId: String = "MockMessage"
    ) -> ChatMessageController_Mock {
        let chatClient = ChatClient_Mock.mock
        if let authenticationRepository = chatClient.authenticationRepository as? AuthenticationRepository_Mock {
            authenticationRepository.mockedCurrentUserId = currentUserId
        }
        var channelId = cid
        if channelId == nil {
            channelId = try! .init(cid: "mock:channel")
        }
        return .init(client: chatClient, cid: channelId!, messageId: messageId, replyPaginationHandler: MessagesPaginationStateHandler_Mock())
    }

    var message_mock: ChatMessage?
    override var message: ChatMessage? {
        message_mock ?? super.message
    }

    var replies_mock: [ChatMessage]?
    override var replies: [ChatMessage] {
        replies_mock ?? super.replies
    }

    var state_mock: State?
    override var state: DataController.State {
        get { state_mock ?? super.state }
        set { super.state = newValue }
    }

    var startObserversIfNeeded_mock: (() -> Void)?
    override func startObserversIfNeeded() {
        if let mock = startObserversIfNeeded_mock {
            mock()
            return
        }

        super.startObserversIfNeeded()
    }

    var synchronize_callCount = 0
    var synchronize_completion: (@MainActor (Error?) -> Void)?
    override func synchronize(_ completion: (@MainActor (Error?) -> Void)? = nil) {
        synchronize_callCount += 1
        synchronize_completion = completion
    }

    var loadPageAroundReplyId_callCount = 0
    var loadPageAroundReplyId_completion: (@MainActor (Error?) -> Void)?
    override func loadPageAroundReplyId(
        _ replyId: MessageId,
        limit: Int? = nil,
        completion: (@MainActor (Error?) -> Void)? = nil
    ) {
        loadPageAroundReplyId_callCount += 1
        loadPageAroundReplyId_completion = completion
    }

    @Atomic var scheduleReplyCallCount = 0
    @Atomic var scheduleReply_messageId: MessageId?
    @Atomic var scheduleReply_text: String?
    @Atomic var scheduleReply_showReplyInChannel: Bool?
    @Atomic var scheduleReply_scheduledAt: Date?
    @Atomic var scheduleReply_completion: (@MainActor (Result<ScheduledMessage, Error>) -> Void)?
    override func scheduleReply(
        messageId: MessageId? = nil,
        text: String,
        attachments: [AnyAttachmentPayload] = [],
        mentionedUserIds: [UserId] = [],
        mentionedHere: Bool = false,
        mentionedChannel: Bool = false,
        mentionedGroupIds: [String] = [],
        mentionedRoles: [String] = [],
        showReplyInChannel: Bool = false,
        silent: Bool = false,
        quotedMessageId: MessageId? = nil,
        skipPush: Bool = false,
        scheduledAt: Date,
        extraData: [String: RawJSON] = [:],
        completion: (@MainActor (Result<ScheduledMessage, Error>) -> Void)? = nil
    ) {
        scheduleReplyCallCount += 1
        scheduleReply_messageId = messageId
        scheduleReply_text = text
        scheduleReply_showReplyInChannel = showReplyInChannel
        scheduleReply_scheduledAt = scheduledAt
        scheduleReply_completion = completion
    }

    @Atomic var updateScheduledReplyCallCount = 0
    @Atomic var updateScheduledReply_id: String?
    @Atomic var updateScheduledReply_text: String?
    @Atomic var updateScheduledReply_showReplyInChannel: Bool?
    @Atomic var updateScheduledReply_completion: (@MainActor (Result<ScheduledMessage, Error>) -> Void)?
    override func updateScheduledReply(
        id: String,
        text: String,
        attachments: [AnyAttachmentPayload] = [],
        mentionedUserIds: [UserId] = [],
        mentionedHere: Bool = false,
        mentionedChannel: Bool = false,
        mentionedGroupIds: [String] = [],
        mentionedRoles: [String] = [],
        showReplyInChannel: Bool = false,
        silent: Bool = false,
        quotedMessageId: MessageId? = nil,
        scheduledAt: Date? = nil,
        extraData: [String: RawJSON] = [:],
        completion: (@MainActor (Result<ScheduledMessage, Error>) -> Void)? = nil
    ) {
        updateScheduledReplyCallCount += 1
        updateScheduledReply_id = id
        updateScheduledReply_text = text
        updateScheduledReply_showReplyInChannel = showReplyInChannel
        updateScheduledReply_completion = completion
    }

    var hasLoadedAllNextReplies_mock: Bool?
    override var hasLoadedAllNextReplies: Bool {
        hasLoadedAllNextReplies_mock ?? super.hasLoadedAllNextReplies
    }

    var loadFirstPageCallCount = 0
    override func loadFirstPage(limit: Int? = nil, _ completion: (@MainActor (_ error: Error?) -> Void)? = nil) {
        loadFirstPageCallCount += 1
    }

    var addReaction_types: [MessageReactionType] = []
    var addReaction_enforceUnique: Bool?
    override func addReaction(
        _ type: MessageReactionType,
        score: Int = 1,
        enforceUnique: Bool = false,
        skipPush: Bool = false,
        pushEmojiCode: String? = nil,
        extraData: [String: RawJSON] = [:],
        completion: (@MainActor (Error?) -> Void)? = nil
    ) {
        addReaction_types.append(type)
        addReaction_enforceUnique = enforceUnique
    }

    var deleteReaction_types: [MessageReactionType] = []
    override func deleteReaction(
        _ type: MessageReactionType,
        completion: (@MainActor (Error?) -> Void)? = nil
    ) {
        deleteReaction_types.append(type)
    }
}

extension ChatMessageController_Mock {
    /// Simulates the initial conditions. Setting these values doesn't trigger any observer callback.
    func simulateInitial(message: ChatMessage, replies: [ChatMessage], state: DataController.State) {
        message_mock = message
        replies_mock = replies
        state_mock = state
        // Initial simulation should also have a user pre-created
        try? client.databaseContainer.createCurrentUser()
    }

    /// Simulates a change of the `message` value. Observers are notified with the provided `change` value.
    func simulate(message: ChatMessage?, change: EntityChange<ChatMessage>) {
        message_mock = message
        delegateCallback {
            $0.messageController(self, didChangeMessage: change)
        }
    }

    /// Simulates changes in the `replies` array. Observers are notified with the provided `changes` value.
    func simulate(replies: [ChatMessage], changes: [ListChange<ChatMessage>]) {
        replies_mock = replies
        delegateCallback {
            $0.messageController(self, didChangeReplies: changes)
        }
    }

    /// Simulates changes of `state`. Observers are notified with the new value.
    func simulate(state: DataController.State) {
        state_mock = state
        delegateCallback {
            $0.controller(self, didChangeState: state)
        }
    }
}
