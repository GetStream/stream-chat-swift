//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
@testable import StreamChatUI
import StreamSwiftTestHelpers
import XCTest

@MainActor final class ChatChannelVC_Tests: XCTestCase {
    var vc: ChatChannelVC!
    fileprivate var mockComposer: ComposerVC_Mock!
    var channelControllerMock: ChatChannelController_Mock!
    var cid: ChannelId!

    override func setUp() {
        super.setUp()
        Appearance.default = Appearance()
        var components = Components.mock
        components.channelHeaderView = ChatChannelHeaderViewMock.self
        components.messageComposerVC = ComposerVC_Mock.self
        components.messageListView = ChatMessageListView_Mock.self
        vc = ChatChannelVC()
        vc.mockIsViewVisible(true)
        vc.components = components
        vc.markReadThrottler = ThrottlerMock()
        cid = .unique
        channelControllerMock = ChatChannelController_Mock.mock()
        channelControllerMock.mockCid = cid
        channelControllerMock.channel_mock = .mock(cid: cid, ownCapabilities: [.markRead])
        vc.channelController = channelControllerMock
        let mockedComposer = vc.messageComposerVC as! ComposerVC_Mock
        mockedComposer.mockChannelController = channelControllerMock
    }

    override func tearDown() {
        super.tearDown()
        vc = nil
        channelControllerMock = nil
    }

    func test_emptyAppearance() {
        channelControllerMock.simulateInitial(
            channel: .mock(cid: .unique),
            messages: [],
            state: .localDataFetched
        )
        AssertSnapshot(vc, isEmbeddedInNavigationController: true)
    }

    func test_defaultAppearance() {
        channelControllerMock.simulateInitial(
            channel: .mock(cid: .unique),
            messages: [
                .mock(id: .unique, cid: .unique, text: "One", author: .mock(id: .unique)),
                .mock(id: .unique, cid: .unique, text: "Two", author: .mock(id: .unique)),
                .mock(id: .unique, cid: .unique, text: "Three", author: .mock(id: .unique))
            ],
            state: .localDataFetched
        )
        AssertSnapshot(
            vc,
            isEmbeddedInNavigationController: true,
            variants: [.defaultLight]
        )
    }

    func test_deletedMessagesWithAttachmentsAppearance() {
        let imageAttachment = ChatMessageImageAttachment.mock(
            id: .unique,
            imageURL: TestImages.yoda.url
        ).asAnyAttachment

        let linkAttachment = ChatMessageLinkAttachment.mock(
            id: .unique,
            originalURL: URL(string: "https://www.yoda.com")!,
            assetURL: .unique(),
            previewURL: TestImages.yoda.url
        ).asAnyAttachment

        channelControllerMock.simulateInitial(
            channel: .mock(cid: .unique),
            messages: [
                .mock(id: .unique, cid: .unique, text: "One", author: .mock(id: .unique)),
                .mock(
                    id: .unique,
                    cid: .unique,
                    text: "Two",
                    author: .mock(id: .unique),
                    deletedAt: Date(timeIntervalSince1970: 800),
                    attachments: [imageAttachment],
                    isSentByCurrentUser: true
                ),
                .mock(
                    id: .unique,
                    cid: .unique,
                    text: "Three",
                    author: .mock(id: .unique),
                    deletedAt: Date(timeIntervalSince1970: 1800),
                    attachments: [linkAttachment],
                    isSentByCurrentUser: true
                )
            ],
            state: .localDataFetched
        )
        AssertSnapshot(
            vc,
            isEmbeddedInNavigationController: true,
            variants: [.defaultLight]
        )
    }

    func test_staticDateSeparatorsAppearance() {
        vc.components.messageListDateSeparatorEnabled = true

        channelControllerMock.simulateInitial(
            channel: .mock(cid: .unique),
            messages: [
                .mock(
                    id: .unique,
                    cid: .unique,
                    text: "One",
                    author: .mock(id: .unique),
                    createdAt: Date(timeIntervalSince1970: 100_000_000)
                ),
                .mock(
                    id: .unique,
                    cid: .unique,
                    text: "Two",
                    author: .mock(id: .unique),
                    createdAt: Date(timeIntervalSince1970: 1_000_000)
                ),
                .mock(
                    id: .unique,
                    cid: .unique,
                    text: "Three",
                    author: .mock(id: .unique),
                    createdAt: Date(timeIntervalSince1970: 1_000_000)
                ),
                .mock(
                    id: .unique,
                    cid: .unique,
                    text: "Four",
                    author: .mock(id: .unique),
                    createdAt: Date(timeIntervalSince1970: 800)
                )
            ],
            state: .localDataFetched
        )
        AssertSnapshot(
            vc,
            isEmbeddedInNavigationController: true,
            variants: [.defaultLight]
        )
    }

    func test_setUp_whenChannelControllerSynchronizeCompletes_shouldUpdateComposer() {
        var components = Components.mock
        components.messageComposerVC = ComposerVC_Mock.self
        vc.components = components

        let composer = vc.messageComposerVC as! ComposerVC_Mock
        composer.callUpdateContent = false

        vc.setUp()

        // When channel controller synchronize completes
        channelControllerMock.synchronize_completion?(nil)

        XCTAssertEqual(composer.updateContentCallCount, 1)
    }

    func test_onlyEmojiMessageAppearance() {
        channelControllerMock.simulateInitial(
            channel: .mock(cid: .unique),
            messages: [
                .mock(id: .unique, cid: .unique, text: "😍", author: .mock(id: .unique)),
                .mock(id: .unique, cid: .unique, text: "👍🏻💯", author: .mock(id: .unique)),
                .mock(id: .unique, cid: .unique, text: "Simple text", author: .mock(id: .unique), isSentByCurrentUser: true),
                .mock(
                    id: .unique,
                    cid: .unique,
                    text: "🚀",
                    author: .mock(id: .unique),
                    isSentByCurrentUser: false
                )
            ],
            state: .localDataFetched
        )
        AssertSnapshot(
            vc,
            isEmbeddedInNavigationController: true
        )
    }

    func test_onlyEmojiMessageAppearance_whenQuotingMessage() {
        let quotedMessage = ChatMessage.mock(text: "Hello")
        channelControllerMock.simulateInitial(
            channel: .mock(cid: .unique),
            messages: [
                .mock(id: .unique, cid: .unique, text: "👍🏻💯", author: .mock(id: .unique), quotedMessage: quotedMessage),
                .mock(id: .unique, cid: .unique, text: "Simple text", author: .mock(id: .unique), isSentByCurrentUser: true),
                .mock(
                    id: .unique,
                    cid: .unique,
                    text: "🚀",
                    author: .mock(id: .unique),
                    quotedMessage: quotedMessage,
                    isSentByCurrentUser: true
                ),
                quotedMessage
            ],
            state: .localDataFetched
        )
        AssertSnapshot(
            vc,
            isEmbeddedInNavigationController: true
        )
    }

    func test_whenShouldMessagesStartAtTheTopIsTrue() {
        var components = Components.mock
        components.shouldMessagesStartAtTheTop = true
        vc.components = components

        channelControllerMock.simulateInitial(
            channel: .mock(cid: .unique),
            messages: [
                .mock(id: .unique, cid: .unique, text: "Hello", author: .mock(id: .unique)),
                .mock(id: .unique, cid: .unique, text: "Cool", author: .mock(id: .unique))
            ],
            state: .localDataFetched
        )

        AssertSnapshot(
            vc,
            variants: [.smallDark]
        )
    }

    func test_childControllersUseComponentsTakenFromResponderChain() {
        // Declare custom message list used by `ChatMessageListVC`
        class TestMessageListView: ChatMessageListView {}

        // Declare custom composer view used by `ComposerVC`
        class TestComposerView: ComposerView {}

        // Create and inject components with test view types
        var components = Components.mock
        components.messageListView = TestMessageListView.self
        components.messageComposerView = TestComposerView.self
        vc.components = components
        vc.messageListVC.components = components
        vc.messageComposerVC.components = components

        // Simulate view loading
        _ = vc.view

        // Assert child controllers have subviews of injected view types
        XCTAssertTrue(vc.messageListVC.listView is TestMessageListView)
        XCTAssertTrue(vc.messageComposerVC.composerView is TestComposerView)
    }

    func test_whenReactionIsAddedByCurrentUserWithSameType_shouldUpdateReactionColor() {
        channelControllerMock.simulateInitial(
            channel: .mock(cid: .unique),
            messages: [
                .mock(
                    id: "1",
                    text: "One",
                    reactionScores: ["love": 1],
                    reactionCounts: ["love": 1],
                    reactionGroups: [
                        "love": .init(type: "love", sumScores: 1, count: 1, firstReactionAt: .unique, lastReactionAt: .unique)
                    ],
                    latestReactions: [.mock(type: "love")]
                )
            ],
            state: .localDataFetched
        )
        channelControllerMock.mockFirstUnreadMessageId = "non-existent"

        // Load the view with the initial messages
        _ = vc.view

        AssertSnapshot(
            vc,
            isEmbeddedInNavigationController: true,
            variants: [.defaultLight],
            suffix: "before-current-user-reaction"
        )

        // Fake an update of the message, to add a reaction of the same type from the current user
        channelControllerMock.messages_mock = [
            .mock(
                id: "1",
                text: "One",
                reactionScores: ["love": 2],
                reactionCounts: ["love": 2],
                reactionGroups: [
                    "love": .init(type: "love", sumScores: 2, count: 2, firstReactionAt: .unique, lastReactionAt: .unique)
                ],
                latestReactions: [.mock(type: "love"), .mock(type: "love")],
                currentUserReactions: [.mock(type: "love")]
            )
        ]
        vc.channelController(channelControllerMock, didUpdateMessages: [])

        // Verify that the reaction was updated
        AssertSnapshot(
            vc,
            isEmbeddedInNavigationController: true,
            variants: [.defaultLight],
            suffix: "after-current-user-reaction"
        )
    }

    // MARK: - Message grouping

    private var maxTimeInterval: TimeInterval { 60 }

    func test_whenTimeIntervalBetween2MessagesFromTheCurrentUserIs1minOrLess_messagesAreGrouped() {
        let channel: ChatChannel = .mock(cid: .unique)
        let user: ChatUser = .mock(id: .unique)

        let closingGroupMessage: ChatMessage = .mock(
            id: .unique,
            cid: channel.cid,
            text: "Closes the group",
            author: user,
            isSentByCurrentUser: true
        )
        let groupMessage: ChatMessage = .mock(
            id: .unique,
            cid: channel.cid,
            text: "Included into the group",
            author: user,
            createdAt: closingGroupMessage.createdAt.addingTimeInterval(-maxTimeInterval / 2),
            isSentByCurrentUser: true
        )
        let openingGroupMessage: ChatMessage = .mock(
            id: .unique,
            cid: channel.cid,
            text: "Opens the group",
            author: user,
            createdAt: groupMessage.createdAt.addingTimeInterval(-maxTimeInterval),
            isSentByCurrentUser: true
        )

        channelControllerMock.simulateInitial(
            channel: channel,
            messages: [
                closingGroupMessage,
                groupMessage,
                openingGroupMessage
            ],
            state: .localDataFetched
        )

        AssertSnapshot(vc, variants: [.defaultLight])
    }

    func test_whenTimeIntervalBetween2MessagesFromTheCurrentUserIsMoreThan1min_messagesAreNotGrouped() {
        let channel: ChatChannel = .mock(cid: .unique)
        let user: ChatUser = .mock(id: .unique)

        let message1: ChatMessage = .mock(
            id: .unique,
            cid: channel.cid,
            text: "Separate message 1",
            author: user,
            isSentByCurrentUser: true
        )
        let message2: ChatMessage = .mock(
            id: .unique,
            cid: channel.cid,
            text: "Separate message 2",
            author: user,
            createdAt: message1.createdAt.addingTimeInterval(-2 * maxTimeInterval),
            isSentByCurrentUser: true
        )

        channelControllerMock.simulateInitial(
            channel: channel,
            messages: [
                message1,
                message2
            ],
            state: .localDataFetched
        )

        AssertSnapshot(vc, variants: [.defaultLight])
    }

    func test_whenTimeIntervalBetween2MessagesFromAnotherUserIs1minOrLess_messagesAreGrouped() {
        let channel: ChatChannel = .mock(cid: .unique)
        let user: ChatUser = .mock(id: .unique)

        let closingGroupMessage: ChatMessage = .mock(
            id: .unique,
            cid: channel.cid,
            text: "Closes the group",
            author: user
        )
        let groupMessage: ChatMessage = .mock(
            id: .unique,
            cid: channel.cid,
            text: "Included into the group",
            author: user,
            createdAt: closingGroupMessage.createdAt.addingTimeInterval(-maxTimeInterval / 2)
        )
        let openingGroupMessage: ChatMessage = .mock(
            id: .unique,
            cid: channel.cid,
            text: "Opens the group",
            author: user,
            createdAt: groupMessage.createdAt.addingTimeInterval(-maxTimeInterval)
        )

        channelControllerMock.simulateInitial(
            channel: channel,
            messages: [
                closingGroupMessage,
                groupMessage,
                openingGroupMessage
            ],
            state: .localDataFetched
        )

        AssertSnapshot(vc, variants: [.defaultLight])
    }

    func test_whenTimeIntervalBetween2MessagesFromAnotherUserIsMoreThan1min_messagesAreNotGrouped() {
        let channel: ChatChannel = .mock(cid: .unique)
        let user: ChatUser = .mock(id: .unique)

        let message1: ChatMessage = .mock(
            id: .unique,
            cid: channel.cid,
            text: "Separate message 1",
            author: user
        )
        let message2: ChatMessage = .mock(
            id: .unique,
            cid: channel.cid,
            text: "Separate message 2",
            author: user,
            createdAt: message1.createdAt.addingTimeInterval(-2 * maxTimeInterval)
        )

        channelControllerMock.simulateInitial(
            channel: channel,
            messages: [
                message1,
                message2
            ],
            state: .localDataFetched
        )

        AssertSnapshot(vc, variants: [.defaultLight])
    }

    func test_whenMessageFromCurrentUserIsFollowedByErrorMessage_messagesAreNotGrouped() {
        let channel: ChatChannel = .mock(cid: .unique)
        let user: ChatUser = .mock(id: .unique)

        let errorMessage: ChatMessage = .mock(
            id: .unique,
            cid: channel.cid,
            text: "Message didn't pass moderation",
            type: .error,
            author: user,
            isSentByCurrentUser: true
        )
        let message: ChatMessage = .mock(
            id: .unique,
            cid: channel.cid,
            text: "When the message is followed by error message, it ends the group",
            author: user,
            createdAt: errorMessage.createdAt.addingTimeInterval(-(maxTimeInterval / 2)),
            isSentByCurrentUser: true
        )

        channelControllerMock.simulateInitial(
            channel: channel,
            messages: [
                errorMessage,
                message
            ],
            state: .localDataFetched
        )

        AssertSnapshot(vc, variants: [.defaultLight])
    }

    func test_whenMessageFromCurrentUserIsFollowedBySystemMessage_messagesAreNotGrouped() {
        let channel: ChatChannel = .mock(cid: .unique)
        let user: ChatUser = .mock(id: .unique)

        let systemMessage: ChatMessage = .mock(
            id: .unique,
            cid: channel.cid,
            text: "Cooldown was changed to 10 sec",
            type: .system,
            author: user,
            isSentByCurrentUser: true
        )
        let message: ChatMessage = .mock(
            id: .unique,
            cid: channel.cid,
            text: "When the message is followed by system message, it ends the group",
            author: user,
            createdAt: systemMessage.createdAt.addingTimeInterval(-(maxTimeInterval / 2)),
            isSentByCurrentUser: true
        )

        channelControllerMock.simulateInitial(
            channel: channel,
            messages: [
                systemMessage,
                message
            ],
            state: .localDataFetched
        )

        AssertSnapshot(vc, variants: [.defaultLight])
    }

    func test_whenMessageFromCurrentUserIsFollowedByEphemeralMessage_messagesAreNotGrouped() {
        let channel: ChatChannel = .mock(cid: .unique)
        let user: ChatUser = .mock(id: .unique)

        let ephemeralMessage: ChatMessage = .mock(
            id: .unique,
            cid: channel.cid,
            text: "/giffy wow",
            type: .ephemeral,
            author: user,
            attachments: [
                ChatMessageGiphyAttachment(
                    id: .unique,
                    type: .giphy,
                    payload: GiphyAttachmentPayload(
                        title: "wow",
                        previewURL: .localYodaImage,
                        actions: [
                            .init(
                                name: "Send",
                                value: "Send",
                                style: .primary,
                                type: .button,
                                text: "Send"
                            ),
                            .init(
                                name: "Shuffle",
                                value: "Shuffle",
                                style: .default,
                                type: .button,
                                text: "Shuffle"
                            ),
                            .init(
                                name: "Cancel",
                                value: "Cancel",
                                style: .default,
                                type: .button,
                                text: "Cancel"
                            )
                        ]
                    ),
                    downloadingState: nil,
                    uploadingState: nil
                ).asAnyAttachment
            ],
            isSentByCurrentUser: true
        )
        let message: ChatMessage = .mock(
            id: .unique,
            cid: channel.cid,
            text: "When the message is followed by ephemeral message, it ends the group",
            author: user,
            createdAt: ephemeralMessage.createdAt.addingTimeInterval(-(maxTimeInterval / 2)),
            isSentByCurrentUser: true
        )

        channelControllerMock.simulateInitial(
            channel: channel,
            messages: [
                ephemeralMessage,
                message
            ],
            state: .localDataFetched
        )

        AssertSnapshot(vc, variants: [.defaultLight])
    }

    func test_whenMessageEditedAt_editedMessageIsNotGrouped() {
        let channel: ChatChannel = .mock(cid: .unique)
        let user: ChatUser = .mock(id: .unique)

        let closingGroupMessage: ChatMessage = .mock(
            id: .unique,
            cid: channel.cid,
            text: "Closes the group",
            author: user,
            isSentByCurrentUser: true
        )
        let editedMessage: ChatMessage = .mock(
            id: .unique,
            cid: channel.cid,
            text: "Ignores group because it is edited",
            author: user,
            createdAt: closingGroupMessage.createdAt.addingTimeInterval(-maxTimeInterval / 2),
            isSentByCurrentUser: true,
            textUpdatedAt: .unique
        )
        let openingGroupMessage: ChatMessage = .mock(
            id: .unique,
            cid: channel.cid,
            text: "Opens the group",
            author: user,
            createdAt: editedMessage.createdAt.addingTimeInterval(-maxTimeInterval),
            isSentByCurrentUser: true
        )

        channelControllerMock.simulateInitial(
            channel: channel,
            messages: [
                closingGroupMessage,
                editedMessage,
                openingGroupMessage
            ],
            state: .localDataFetched
        )

        vc.components.isMessageEditedLabelEnabled = true

        // Also update the default because in snapshot tests, message cells are created before they are in the responder chain
        defer { Components.default.isMessageEditedLabelEnabled = false }
        Components.default.isMessageEditedLabelEnabled = true
        
        AssertSnapshot(vc, variants: [.defaultLight])
    }

    func test_messageListHeaderViewAppearance() {
        channelControllerMock.simulateInitial(
            channel: .mock(cid: .unique),
            messages: [
                .mock(id: .unique, cid: .unique, text: "One", author: .mock(id: .unique)),
                .mock(id: .unique, cid: .unique, text: "Two", author: .mock(id: .unique)),
                .mock(id: .unique, cid: .unique, text: "Three", author: .mock(id: .unique))
            ],
            state: .localDataFetched
        )

        let loadingIndicatorView: UIActivityIndicatorView = {
            let indicator = UIActivityIndicatorView(style: .medium)
            indicator.frame = .init(x: 0, y: 0, width: 50, height: 50)
            indicator.startAnimating()
            return indicator
        }()
        vc.messageListVC.headerView = loadingIndicatorView
        
        AssertSnapshot(
            vc,
            isEmbeddedInNavigationController: true,
            variants: [.defaultLight]
        )
    }

    func test_messageListFooterViewAppearance() {
        channelControllerMock.simulateInitial(
            channel: .mock(cid: .unique),
            messages: [
                .mock(id: .unique, cid: .unique, text: "One", author: .mock(id: .unique)),
                .mock(id: .unique, cid: .unique, text: "Two", author: .mock(id: .unique)),
                .mock(id: .unique, cid: .unique, text: "Three", author: .mock(id: .unique))
            ],
            state: .localDataFetched
        )

        let loadingIndicatorView: UIActivityIndicatorView = {
            let indicator = UIActivityIndicatorView(style: .medium)
            indicator.frame = .init(x: 0, y: 0, width: 50, height: 50)
            indicator.startAnimating()
            return indicator
        }()
        vc.messageListVC.footerView = loadingIndicatorView

        AssertSnapshot(
            vc,
            isEmbeddedInNavigationController: true,
            variants: [.defaultLight]
        )
    }

    func test_didReceiveNewMessagePendingEvent_whenFirstPageNotLoaded_whenMessageSentByCurrentUser_whenMessageNotPartOfThread_thenLoadsFirstPage() {
        channelControllerMock.hasLoadedAllNextMessages_mock = false
        let message = ChatMessage.mock(
            parentMessageId: nil,
            isSentByCurrentUser: true
        )
        
        let pendingEvent = NewMessagePendingEvent(message: message, cid: cid)
        vc.eventsController(vc.eventsController, didReceiveEvent: pendingEvent)

        XCTAssertEqual(channelControllerMock.loadFirstPageCallCount, 1)
    }

    func test_didReceiveNewMessagePendingEvent_whenIsFirstPageLoaded_thenDoestNotLoadFirstPage() {
        channelControllerMock.hasLoadedAllNextMessages_mock = true
        let message = ChatMessage.mock(
            parentMessageId: nil,
            isSentByCurrentUser: true
        )

        let pendingEvent = NewMessagePendingEvent(message: message, cid: cid)
        vc.eventsController(vc.eventsController, didReceiveEvent: pendingEvent)

        XCTAssertEqual(channelControllerMock.loadFirstPageCallCount, 0)
    }

    func test_didReceiveNewMessagePendingEvent_whenMessageSentByOtherUser_thenDoestNotLoadFirstPage() {
        channelControllerMock.hasLoadedAllNextMessages_mock = false
        let message = ChatMessage.mock(
            parentMessageId: nil,
            isSentByCurrentUser: false
        )

        let pendingEvent = NewMessagePendingEvent(message: message, cid: cid)
        vc.eventsController(vc.eventsController, didReceiveEvent: pendingEvent)

        XCTAssertEqual(channelControllerMock.loadFirstPageCallCount, 0)
    }

    func test_didReceiveNewMessagePendingEvent_whenMessageIsPartOfThread_thenDoestNotLoadFirstPage() {
        channelControllerMock.hasLoadedAllNextMessages_mock = false
        let message = ChatMessage.mock(
            parentMessageId: .unique,
            isSentByCurrentUser: true
        )

        let pendingEvent = NewMessagePendingEvent(message: message, cid: cid)
        vc.eventsController(vc.eventsController, didReceiveEvent: pendingEvent)

        XCTAssertEqual(channelControllerMock.loadFirstPageCallCount, 0)
    }

    func test_didReceiveNewMessagePendingEvent_whenFirstPageNotLoaded_thenScrollsToBottomAfterFirstPageLoads() {
        channelControllerMock.hasLoadedAllNextMessages_mock = false
        let mockedListView = makeMockMessageListView()
        let message = ChatMessage.mock(
            parentMessageId: nil,
            isSentByCurrentUser: true
        )

        let pendingEvent = NewMessagePendingEvent(message: message, cid: cid)
        vc.eventsController(vc.eventsController, didReceiveEvent: pendingEvent)

        XCTAssertEqual(channelControllerMock.loadFirstPageCallCount, 1)
        XCTAssertEqual(mockedListView.scrollToBottomCallCount, 0)

        channelControllerMock.hasLoadedAllNextMessages_mock = true
        vc.channelController(channelControllerMock, didUpdateMessages: [
            .insert(.mock(isSentByCurrentUser: false), index: .init(item: 1, section: 0)),
            .insert(message, index: .init(item: 0, section: 0))
        ])
        mockedListView.updateMessagesCompletion?()

        XCTAssertEqual(mockedListView.scrollToBottomCallCount, 1)
    }

    func test_didReceiveNewMessagePendingEvent_whenFirstPageNotLoaded_whenMessagesUpdateBeforeFirstPage_thenDoesNotScrollToBottom() {
        channelControllerMock.hasLoadedAllNextMessages_mock = false
        let mockedListView = makeMockMessageListView()
        let message = ChatMessage.mock(
            parentMessageId: nil,
            isSentByCurrentUser: true
        )

        let pendingEvent = NewMessagePendingEvent(message: message, cid: cid)
        vc.eventsController(vc.eventsController, didReceiveEvent: pendingEvent)

        vc.channelController(channelControllerMock, didUpdateMessages: [
            .insert(.mock(isSentByCurrentUser: false), index: .init(item: 1, section: 0)),
            .insert(message, index: .init(item: 0, section: 0))
        ])
        mockedListView.updateMessagesCompletion?()

        XCTAssertEqual(mockedListView.scrollToBottomCallCount, 0)
    }

    func test_shouldLoadFirstPage_thenLoadFirstPage() {
        vc.chatMessageListVCShouldLoadFirstPage(vc.messageListVC)
        XCTAssertEqual(channelControllerMock.loadFirstPageCallCount, 1)
    }

    func test_shouldLoadPageAroundMessageId_thenLoadPageAroundMessageId() {
        let messageId: MessageId = .unique
        vc.chatMessageListVC(vc.messageListVC, shouldLoadPageAroundMessageId: messageId) { _ in }
        XCTAssertEqual(channelControllerMock.loadPageAroundMessageIdCallCount, 1)
        XCTAssertEqual(channelControllerMock.loadPageAroundMessageId_messageId, messageId)
    }

    // This test is temporary until we support jumping to inside a thread.
    func test_shouldLoadPageAroundMessageId_whenMessageIsInsideThread_thenDontLoadPageAroundMessageId() throws {
        let cid = self.cid!
        let messageInsideThread = MessagePayload.dummy(
            parentId: .unique,
            showReplyInChannel: false,
            cid: cid
        )
        try channelControllerMock.client.databaseContainer.writeSynchronously { [cid] session in
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: cid)))
            try session.saveMessage(
                payload: messageInsideThread,
                syncOwnReactions: false,
                cache: nil
            )
        }

        vc.chatMessageListVC(vc.messageListVC, shouldLoadPageAroundMessageId: messageInsideThread.id) { _ in }
        XCTAssertEqual(channelControllerMock.loadPageAroundMessageIdCallCount, 0)
    }

    // MARK: Unread banner

    func test_whenThereIsAnUnreadMessage_whenFeatureIsEnabled_shouldShowABannerOnTopOfIt() {
        let unreadMessageId = MessageId.unique
        vc.components.isUnreadMessagesSeparatorEnabled = true
        channelControllerMock.simulateInitial(
            channel: .mock(cid: .unique, unreadCount: .mock(messages: 1)),
            messages: [
                .mock(id: .unique, text: "Read message", createdAt: Date(timeIntervalSince1970: 1)),
                .mock(id: unreadMessageId, text: "Unread message", createdAt: Date(timeIntervalSince1970: 2))
            ].reversed(), // We reverse it because the table is inverted. This way is readable in tests.
            state: .localDataFetched
        )
        channelControllerMock.mockFirstUnreadMessageId = unreadMessageId
        vc.didFinishSynchronizing(with: nil)
        vc.channelController(channelControllerMock, didUpdateMessages: [])

        AssertSnapshot(
            vc,
            isEmbeddedInNavigationController: true,
            variants: [.defaultLight]
        )
    }

    func test_whenThereIsAnUnreadMessage_whenFeatureIsDisabled_shouldShowABannerOnTopOfIt() {
        let unreadMessageId = MessageId.unique
        vc.components.isUnreadMessagesSeparatorEnabled = false
        channelControllerMock.simulateInitial(
            channel: .mock(cid: .unique),
            messages: [
                .mock(id: .unique, text: "Read message", createdAt: Date(timeIntervalSince1970: 1)),
                .mock(id: unreadMessageId, text: "Unread message", createdAt: Date(timeIntervalSince1970: 2))
            ].reversed(), // We reverse it because the table is inverted. This way is readable in tests.
            state: .localDataFetched
        )
        channelControllerMock.mockFirstUnreadMessageId = unreadMessageId
        vc.didFinishSynchronizing(with: nil)
        vc.channelController(channelControllerMock, didUpdateMessages: [])

        AssertSnapshot(
            vc,
            isEmbeddedInNavigationController: true,
            variants: [.defaultLight]
        )
    }

    // MARK: Jump to unread pill

    func test_whenThereIsAnUnreadMessageOutOfScreen_shouldShowJumpToUnreadPill_whenJumpToUnreadIsEnabled() {
        vc.components.isJumpToUnreadEnabled = true
        let unreadMessageId = MessageId.unique
        let longText = "Hello\nHello\nHello\nHello\nHello\nHello\nHello\nHello\nHello\nHello\nHello\nHello\nHello\nHello"
        channelControllerMock.simulateInitial(
            channel: .mock(cid: .unique, unreadCount: ChannelUnreadCount(messages: 4, mentions: 0)),
            messages: [
                .mock(id: unreadMessageId, text: longText, createdAt: Date(timeIntervalSince1970: 1)),
                .mock(id: .unique, text: longText, createdAt: Date(timeIntervalSince1970: 2)),
                .mock(id: .unique, text: longText, createdAt: Date(timeIntervalSince1970: 3)),
                .mock(id: .unique, text: "All the messages above are unread", createdAt: Date(timeIntervalSince1970: 4))
            ].reversed(), // We reverse it because the table is inverted. This way is readable in tests.
            state: .localDataFetched
        )
        channelControllerMock.mockFirstUnreadMessageId = unreadMessageId
        vc.view.layoutIfNeeded()
        vc.channelController(channelControllerMock, didUpdateMessages: [])
        AssertSnapshot(
            vc,
            isEmbeddedInNavigationController: true,
            variants: [.defaultLight]
        )
    }

    func test_whenThereIsAnUnreadMessageOutOfScreen_shouldShowJumpToUnreadPill_whenJumpToUnreadIsDisabled() {
        vc.components.isJumpToUnreadEnabled = false
        let unreadMessageId = MessageId.unique
        let longText = "Hello\nHello\nHello\nHello\nHello\nHello\nHello\nHello\nHello\nHello\nHello\nHello\nHello\nHello"
        channelControllerMock.simulateInitial(
            channel: .mock(cid: .unique, unreadCount: ChannelUnreadCount(messages: 4, mentions: 0)),
            messages: [
                .mock(id: unreadMessageId, text: longText, createdAt: Date(timeIntervalSince1970: 1)),
                .mock(id: .unique, text: longText, createdAt: Date(timeIntervalSince1970: 2)),
                .mock(id: .unique, text: longText, createdAt: Date(timeIntervalSince1970: 3)),
                .mock(id: .unique, text: "All the messages above are unread", createdAt: Date(timeIntervalSince1970: 4))
            ].reversed(), // We reverse it because the table is inverted. This way is readable in tests.
            state: .localDataFetched
        )
        channelControllerMock.mockFirstUnreadMessageId = unreadMessageId
        vc.view.layoutIfNeeded()
        vc.channelController(channelControllerMock, didUpdateMessages: [])
        AssertSnapshot(
            vc,
            isEmbeddedInNavigationController: true,
            variants: [.defaultLight]
        )
    }

    // MARK: Channel read

    func test_shouldMarkChannelRead_jumpToUnreadDisabled_viewIsVisible_remoteDataFetched_lastMessageVisible_hasLoadedAllNextMessages_hasNotMarkedMessageAsUnread_shouldReturnTrue() {
        let mockedListView = makeMockMessageListView()
        vc.mockIsViewVisible(true)
        vc.components.isJumpToUnreadEnabled = false
        channelControllerMock.state_mock = .remoteDataFetched
        mockedListView.mockIsLastCellFullyVisible = true
        channelControllerMock.hasLoadedAllNextMessages_mock = true
        channelControllerMock.markedAsUnread_mock = false

        XCTAssertTrue(vc.shouldMarkChannelRead)
    }

    func test_shouldMarkChannelRead_whenMarkReadCapabilityIsMissing_shouldReturnFalse() {
        let mockedListView = makeMockMessageListView()
        vc.mockIsViewVisible(true)
        vc.components.isJumpToUnreadEnabled = false
        channelControllerMock.channel_mock = .mock(cid: cid, ownCapabilities: [.readEvents])
        channelControllerMock.state_mock = .remoteDataFetched
        mockedListView.mockIsLastCellFullyVisible = true
        channelControllerMock.hasLoadedAllNextMessages_mock = true
        channelControllerMock.markedAsUnread_mock = false

        XCTAssertFalse(vc.shouldMarkChannelRead)
    }

    func test_shouldMarkChannelRead_jumpToUnreadEnabled_viewIsVisible_remoteDataFetched_lastMessageVisible_hasLoadedAllNextMessages_hasNotMarkedMessageAsUnread_withCurrentUserReadLessThanLastMessage_shouldReturnTrue() throws {
        let mockedListView = makeMockMessageListView()
        let currentUserId = UserId.unique
        vc.mockIsViewVisible(true)
        vc.components.isJumpToUnreadEnabled = true
        vc.messages = [.mock()]
        channelControllerMock.state_mock = .remoteDataFetched
        channelControllerMock.channel_mock = .mock(cid: .unique, ownCapabilities: [.markRead], reads: [.mock(lastReadAt: .distantPast, lastReadMessageId: .unique, unreadMessagesCount: 0, user: .mock(id: currentUserId))])
        mockedListView.mockIsLastCellFullyVisible = true
        channelControllerMock.hasLoadedAllNextMessages_mock = true
        channelControllerMock.markedAsUnread_mock = false
        try XCTUnwrap(channelControllerMock.client as? ChatClient_Mock).currentUserId_mock = currentUserId

        // Simulate didUpdateMessages to update hasSeenFirstUnreadMessage (unreadCount == 0, firstUnreadMessageId == nil)
        vc.channelController(channelControllerMock, didUpdateMessages: [])
        mockedListView.updateMessagesCompletion?()
        channelControllerMock.markReadCallCount = 0

        // Simulate scroll to update hasSeenLastMessage
        vc.chatMessageListVC(ChatMessageListVC_Mock(), scrollViewDidScroll: UIScrollView())
        channelControllerMock.markReadCallCount = 0

        XCTAssertTrue(vc.shouldMarkChannelRead)
    }
    
    func test_shouldMarkChannelRead_jumpToUnreadEnabled_viewIsVisible_remoteDataFetched_lastMessageVisible_hasLoadedAllNextMessages_hasNotMarkedMessageAsUnread_withoutCurrentUserRead_shouldReturnTrue() throws {
        let mockedListView = makeMockMessageListView()
        let currentUserId = UserId.unique
        vc.mockIsViewVisible(true)
        vc.components.isJumpToUnreadEnabled = true
        vc.messages = [.mock()]
        channelControllerMock.state_mock = .remoteDataFetched
        channelControllerMock.channel_mock = .mock(cid: .unique, ownCapabilities: [.markRead], reads: [])
        mockedListView.mockIsLastCellFullyVisible = true
        channelControllerMock.hasLoadedAllNextMessages_mock = true
        channelControllerMock.markedAsUnread_mock = false
        try XCTUnwrap(channelControllerMock.client as? ChatClient_Mock).currentUserId_mock = currentUserId

        // Simulate didUpdateMessages to update hasSeenFirstUnreadMessage (unreadCount == 0, firstUnreadMessageId == nil)
        vc.channelController(channelControllerMock, didUpdateMessages: [])
        mockedListView.updateMessagesCompletion?()
        channelControllerMock.markReadCallCount = 0

        // Simulate scroll to update hasSeenLastMessage
        vc.chatMessageListVC(ChatMessageListVC_Mock(), scrollViewDidScroll: UIScrollView())
        channelControllerMock.markReadCallCount = 0

        XCTAssertTrue(vc.shouldMarkChannelRead)
    }
    
    func test_shouldMarkChannelRead_jumpToUnreadEnabled_viewIsVisible_remoteDataFetched_lastMessageVisible_hasLoadedAllNextMessages_hasNotMarkedMessageAsUnread_withCurrentUserReadGreaterThanLastMessage_shouldReturnFalse() throws {
        let mockedListView = makeMockMessageListView()
        let currentUserId = UserId.unique
        vc.mockIsViewVisible(true)
        vc.components.isJumpToUnreadEnabled = true
        vc.messages = [.mock()]
        channelControllerMock.state_mock = .remoteDataFetched
        channelControllerMock.channel_mock = .mock(cid: .unique, ownCapabilities: [.markRead], reads: [.mock(lastReadAt: .distantFuture, lastReadMessageId: .unique, unreadMessagesCount: 0, user: .mock(id: currentUserId))])
        mockedListView.mockIsLastCellFullyVisible = true
        channelControllerMock.hasLoadedAllNextMessages_mock = true
        channelControllerMock.markedAsUnread_mock = false
        try XCTUnwrap(channelControllerMock.client as? ChatClient_Mock).currentUserId_mock = currentUserId

        // Simulate didUpdateMessages to update hasSeenFirstUnreadMessage (unreadCount == 0, firstUnreadMessageId == nil)
        vc.channelController(channelControllerMock, didUpdateMessages: [])
        mockedListView.updateMessagesCompletion?()

        // Simulate scroll to update hasSeenLastMessage
        vc.chatMessageListVC(ChatMessageListVC_Mock(), scrollViewDidScroll: UIScrollView())

        XCTAssertFalse(vc.shouldMarkChannelRead)
    }

    func test_shouldMarkChannelRead_jumpToUnreadEnabled_whenNotSeenLastMessage_whenNotSeenFirstUnreadMessage_shouldReturnFalse() {
        let mockedListView = makeMockMessageListView()
        vc.mockIsViewVisible(true)
        vc.components.isJumpToUnreadEnabled = true
        channelControllerMock.state_mock = .remoteDataFetched
        mockedListView.mockIsLastCellFullyVisible = true
        channelControllerMock.hasLoadedAllNextMessages_mock = true
        channelControllerMock.markedAsUnread_mock = false

        XCTAssertFalse(vc.shouldMarkChannelRead)
    }

    func test_shouldMarkChannelRead_jumpToUnreadEnabled_whenSeenLastMessage_whenNotSeenFirstUnreadMessage_shouldReturnFalse() throws {
        let mockedListView = makeMockMessageListView()
        let currentUserId = UserId.unique
        vc.mockIsViewVisible(true)
        vc.components.isJumpToUnreadEnabled = true
        vc.messages = [.mock()]
        channelControllerMock.state_mock = .remoteDataFetched
        channelControllerMock.channel_mock = .mock(cid: .unique, ownCapabilities: [.markRead], reads: [.mock(lastReadAt: .distantPast, lastReadMessageId: .unique, unreadMessagesCount: 0, user: .mock(id: currentUserId))])
        mockedListView.mockIsLastCellFullyVisible = true
        channelControllerMock.hasLoadedAllNextMessages_mock = true
        channelControllerMock.markedAsUnread_mock = false
        try XCTUnwrap(channelControllerMock.client as? ChatClient_Mock).currentUserId_mock = currentUserId

        // Simulate scroll to update hasSeenLastMessage, but NOT hasSeenFirstUnreadMessage
        vc.chatMessageListVC(ChatMessageListVC_Mock(), scrollViewDidScroll: UIScrollView())
        channelControllerMock.markReadCallCount = 0

        XCTAssertFalse(vc.shouldMarkChannelRead)
    }

    func test_shouldMarkChannelRead_jumpToUnreadEnabled_localTrackingChannel_withoutHavingSeenFirstUnreadMessage_shouldReturnTrue() throws {
        var config = ChatClient_Mock.defaultMockedConfig
        config.isLocalUnreadCountEnabled = true
        channelControllerMock = ChatChannelController_Mock.mock(chatClientConfig: config)
        vc.channelController = channelControllerMock

        let mockedListView = makeMockMessageListView()
        let currentUserId = UserId.unique
        vc.mockIsViewVisible(true)
        vc.components.isJumpToUnreadEnabled = true
        vc.messages = [.mock()]
        channelControllerMock.state_mock = .remoteDataFetched
        channelControllerMock.channel_mock = .mock(
            cid: .unique,
            config: .mock(readEventsEnabled: false),
            reads: [.mock(lastReadAt: .distantPast, lastReadMessageId: .unique, unreadMessagesCount: 0, user: .mock(id: currentUserId))]
        )
        mockedListView.mockIsLastCellFullyVisible = true
        channelControllerMock.hasLoadedAllNextMessages_mock = true
        channelControllerMock.markedAsUnread_mock = false
        try XCTUnwrap(channelControllerMock.client as? ChatClient_Mock).currentUserId_mock = currentUserId

        // hasSeenFirstUnreadMessage stays false — local tracking bypass should allow read
        XCTAssertTrue(vc.shouldMarkChannelRead)
    }

    func test_shouldMarkChannelRead_jumpToUnreadEnabled_regularChannel_withoutHavingSeenFirstUnreadMessage_shouldReturnFalse() throws {
        var config = ChatClient_Mock.defaultMockedConfig
        config.isLocalUnreadCountEnabled = true
        channelControllerMock = ChatChannelController_Mock.mock(chatClientConfig: config)
        vc.channelController = channelControllerMock

        let mockedListView = makeMockMessageListView()
        let currentUserId = UserId.unique
        vc.mockIsViewVisible(true)
        vc.components.isJumpToUnreadEnabled = true
        vc.messages = [.mock()]
        channelControllerMock.state_mock = .remoteDataFetched
        channelControllerMock.channel_mock = .mock(
            cid: .unique,
            config: .mock(readEventsEnabled: true),
            reads: [.mock(lastReadAt: .distantPast, lastReadMessageId: .unique, unreadMessagesCount: 0, user: .mock(id: currentUserId))]
        )
        mockedListView.mockIsLastCellFullyVisible = true
        channelControllerMock.hasLoadedAllNextMessages_mock = true
        channelControllerMock.markedAsUnread_mock = false
        try XCTUnwrap(channelControllerMock.client as? ChatClient_Mock).currentUserId_mock = currentUserId

        // readEventsEnabled = true means local bypass doesn't apply; hasSeenFirstUnreadMessage = false → false
        XCTAssertFalse(vc.shouldMarkChannelRead)
    }

    func test_shouldMarkChannelRead_viewIsNotVisible_remoteDataNotFetched_lastMessageNotVisible_hasNotLoadedAllNextMessages_hasMarkedMessageAsUnread_shouldReturnFalse() {
        let mockedListView = makeMockMessageListView()
        vc.mockIsViewVisible(false)
        channelControllerMock.state_mock = .initialized
        mockedListView.mockIsLastCellFullyVisible = false
        channelControllerMock.hasLoadedAllNextMessages_mock = false
        channelControllerMock.markedAsUnread_mock = true

        // Simulate display to update hasSeenLastMessage
        vc.chatMessageListVC(ChatMessageListVC_Mock(), willDisplayMessageAt: IndexPath(item: 0, section: 0))

        XCTAssertFalse(vc.shouldMarkChannelRead)
    }

    func test_shouldMarkChannelRead_whenJumpToUnreadDisabled_otherCombinations_shouldReturnFalse() {
        struct MarkUnreadStatePreconditions {
            let isViewVisible: Bool
            let state: DataController.State
            let isLastCellFullyVisible: Bool
            let hasLoadedAllNextMessages: Bool
            let markedAsUnread: Bool
        }

        let options: [MarkUnreadStatePreconditions] = [
            .init(isViewVisible: false, state: .remoteDataFetched, isLastCellFullyVisible: true, hasLoadedAllNextMessages: true, markedAsUnread: false),
            .init(isViewVisible: true, state: .initialized, isLastCellFullyVisible: true, hasLoadedAllNextMessages: true, markedAsUnread: false),
            .init(isViewVisible: true, state: .remoteDataFetched, isLastCellFullyVisible: false, hasLoadedAllNextMessages: true, markedAsUnread: false),
            .init(isViewVisible: true, state: .remoteDataFetched, isLastCellFullyVisible: true, hasLoadedAllNextMessages: false, markedAsUnread: false),
            .init(isViewVisible: true, state: .remoteDataFetched, isLastCellFullyVisible: true, hasLoadedAllNextMessages: true, markedAsUnread: true)
        ]

        options.forEach { option in
            // We are recreating the vc so there is no shared state between the options
            let vc = ChatChannelVC()
            vc.mockIsViewVisible(true)
            vc.components = self.vc.components
            vc.components.isJumpToUnreadEnabled = true
            vc.channelController = self.vc.channelController

            let mockedListView = makeMockMessageListView(channelVC: vc)
            vc.mockIsViewVisible(option.isViewVisible)
            channelControllerMock.state_mock = option.state
            mockedListView.mockIsLastCellFullyVisible = option.isLastCellFullyVisible
            channelControllerMock.hasLoadedAllNextMessages_mock = option.hasLoadedAllNextMessages
            channelControllerMock.markedAsUnread_mock = option.markedAsUnread

            // Simulate display to update hasSeenLastMessage
            vc.chatMessageListVC(ChatMessageListVC_Mock(), willDisplayMessageAt: IndexPath(item: 0, section: 0))

            if vc.shouldMarkChannelRead {
                debugPrint(option)
            }
            XCTAssertFalse(vc.shouldMarkChannelRead)
        }
    }
    
    func test_shouldMarkChannelRead_whenJumpToUnreadDisabled_whenMarkedAsUnreadTrueOrFalse_shouldReturnTrue() {
        struct MarkUnreadStatePreconditions {
            let isViewVisible: Bool
            let state: DataController.State
            let isLastCellFullyVisible: Bool
            let hasLoadedAllNextMessages: Bool
            let markedAsUnread: Bool
        }

        let options: [MarkUnreadStatePreconditions] = [
            .init(isViewVisible: true, state: .remoteDataFetched, isLastCellFullyVisible: true, hasLoadedAllNextMessages: true, markedAsUnread: false),
            .init(isViewVisible: true, state: .remoteDataFetched, isLastCellFullyVisible: true, hasLoadedAllNextMessages: true, markedAsUnread: true)
        ]

        options.forEach { option in
            let vc = ChatChannelVC()
            vc.mockIsViewVisible(true)
            vc.components = self.vc.components
            vc.components.isJumpToUnreadEnabled = false
            vc.channelController = self.vc.channelController

            let mockedListView = makeMockMessageListView(channelVC: vc)
            vc.mockIsViewVisible(option.isViewVisible)
            channelControllerMock.state_mock = option.state
            mockedListView.mockIsLastCellFullyVisible = option.isLastCellFullyVisible
            channelControllerMock.hasLoadedAllNextMessages_mock = option.hasLoadedAllNextMessages
            channelControllerMock.markedAsUnread_mock = option.markedAsUnread

            XCTAssertTrue(vc.shouldMarkChannelRead)
        }
    }

    func test_viewDidAppear_whenShouldMarkChannelRead_thenMarkRead() {
        let mockedListView = makeMockMessageListView()
        mockedListView.mockIsLastCellFullyVisible = true
        channelControllerMock.hasLoadedAllNextMessages_mock = true
        channelControllerMock.markedAsUnread_mock = false
        channelControllerMock.state_mock = .remoteDataFetched

        // Simulate display to update hasSeenLastMessage && hasSeenFirstUnreadMessage
        vc.chatMessageListVC(ChatMessageListVC_Mock(), willDisplayMessageAt: IndexPath(item: 0, section: 0))
        vc.chatMessageListVC(ChatMessageListVC_Mock(), scrollViewDidScroll: UIScrollView())
        channelControllerMock.markReadCallCount = 0

        vc.viewDidAppear(false)
        XCTAssertEqual(channelControllerMock.markReadCallCount, 1)
    }

    func test_viewDidAppear_whenShouldNotMarkChannelRead_thenDoesNotMarkRead() {
        let mockedListView = makeMockMessageListView()
        mockedListView.mockIsLastCellFullyVisible = false
        channelControllerMock.hasLoadedAllNextMessages_mock = false
        channelControllerMock.markedAsUnread_mock = true
        channelControllerMock.state_mock = .initialized

        // Simulate display to update hasSeenLastMessage
        vc.chatMessageListVC(ChatMessageListVC_Mock(), willDisplayMessageAt: IndexPath(item: 0, section: 0))

        vc.viewDidAppear(false)
        XCTAssertEqual(channelControllerMock.markReadCallCount, 0)
    }

    func test_scrollViewDidScroll_whenShouldMarkChannelRead_thenMarkRead() {
        let mockedListView = makeMockMessageListView()
        mockedListView.mockIsLastCellFullyVisible = true
        channelControllerMock.hasLoadedAllNextMessages_mock = true
        channelControllerMock.markedAsUnread_mock = false
        channelControllerMock.state_mock = .remoteDataFetched

        // Simulate display to update hasSeenLastMessage
        vc.chatMessageListVC(ChatMessageListVC_Mock(), willDisplayMessageAt: IndexPath(item: 0, section: 0))

        vc.chatMessageListVC(vc.messageListVC, scrollViewDidScroll: UIScrollView())
        XCTAssertEqual(channelControllerMock.markReadCallCount, 1)
    }

    func test_scrollViewDidScroll_whenShouldNotMarkChannelRead_thenDoesNotMarkRead() {
        let mockedListView = makeMockMessageListView()
        mockedListView.mockIsLastCellFullyVisible = false
        channelControllerMock.hasLoadedAllNextMessages_mock = false
        channelControllerMock.markedAsUnread_mock = true
        channelControllerMock.state_mock = .initialized

        // Simulate display to update hasSeenLastMessage
        vc.chatMessageListVC(ChatMessageListVC_Mock(), willDisplayMessageAt: IndexPath(item: 0, section: 0))

        vc.chatMessageListVC(vc.messageListVC, scrollViewDidScroll: UIScrollView())
        XCTAssertEqual(channelControllerMock.markReadCallCount, 0)
    }

    func test_didUpdateMessagesComplete_whenShouldMarkChannelRead_thenMarkRead() {
        let mockedListView = makeMockMessageListView()
        mockedListView.mockIsLastCellFullyVisible = true
        channelControllerMock.hasLoadedAllNextMessages_mock = true
        channelControllerMock.markedAsUnread_mock = false
        channelControllerMock.state_mock = .remoteDataFetched

        // Simulate display to update hasSeenLastMessage && hasSeenFirstUnreadMessage
        vc.chatMessageListVC(ChatMessageListVC_Mock(), willDisplayMessageAt: IndexPath(item: 0, section: 0))
        vc.chatMessageListVC(ChatMessageListVC_Mock(), scrollViewDidScroll: UIScrollView())
        channelControllerMock.markReadCallCount = 0

        vc.channelController(channelControllerMock, didUpdateMessages: [])
        mockedListView.updateMessagesCompletion?()
        XCTAssertEqual(channelControllerMock.markReadCallCount, 1)
    }

    func test_didUpdateMessagesComplete_whenShouldNotMarkChannelRead_thenDoesNotMarkRead() {
        let mockedListView = makeMockMessageListView()
        mockedListView.mockIsLastCellFullyVisible = false
        channelControllerMock.hasLoadedAllNextMessages_mock = false
        channelControllerMock.markedAsUnread_mock = true
        channelControllerMock.state_mock = .initialized

        // Simulate display to update hasSeenLastMessage
        vc.chatMessageListVC(ChatMessageListVC_Mock(), willDisplayMessageAt: IndexPath(item: 0, section: 0))

        vc.channelController(channelControllerMock, didUpdateMessages: [])
        mockedListView.updateMessagesCompletion?()
        XCTAssertEqual(channelControllerMock.markReadCallCount, 0)
    }

    func test_chatMessageListShouldShowJumpToUnread_whenShouldMarkChannelRead_returnsFalse() {
        let mockedListView = makeMockMessageListView()
        mockedListView.mockIsLastCellFullyVisible = true
        channelControllerMock.hasLoadedAllNextMessages_mock = true
        channelControllerMock.markedAsUnread_mock = false
        channelControllerMock.state_mock = .remoteDataFetched
        vc.components.isJumpToUnreadEnabled = false

        XCTAssertTrue(vc.shouldMarkChannelRead)
        XCTAssertFalse(vc.chatMessageListShouldShowJumpToUnread(vc.messageListVC))
    }

    func test_chatMessageListShouldShowJumpToUnread_whenShouldNotMarkChannelRead_returnsTrue() {
        let mockedListView = makeMockMessageListView()
        mockedListView.mockIsLastCellFullyVisible = false
        channelControllerMock.hasLoadedAllNextMessages_mock = false
        channelControllerMock.markedAsUnread_mock = true
        channelControllerMock.state_mock = .initialized

        XCTAssertFalse(vc.shouldMarkChannelRead)
        XCTAssertTrue(vc.chatMessageListShouldShowJumpToUnread(vc.messageListVC))
    }

    func test_viewWillDisappear_shouldCancelMarkReadThrottler() {
        let mock = ThrottlerMock()
        vc = ChatChannelVC()
        vc.markReadThrottler = mock

        vc.viewWillDisappear(false)

        XCTAssertEqual(mock.cancelCallCount, 1)
    }

    func test_viewWillDisappear_whenShouldMarkChannelRead_marksReadImmediately() throws {
        let mockedListView = makeMockMessageListView()
        let currentUserId = UserId.unique
        let lastMessage = ChatMessage.mock(id: .unique, text: "Latest", createdAt: Date(timeIntervalSince1970: 100))
        vc.components.isJumpToUnreadEnabled = true
        vc.mockIsViewVisible(true)
        vc.messages = [lastMessage]
        channelControllerMock.messages_mock = [lastMessage]
        channelControllerMock.mockFirstUnreadMessageId = nil
        mockedListView.mockIsLastCellFullyVisible = true
        channelControllerMock.hasLoadedAllNextMessages_mock = true
        channelControllerMock.markedAsUnread_mock = false
        channelControllerMock.state_mock = .remoteDataFetched
        try XCTUnwrap(channelControllerMock.client as? ChatClient_Mock).currentUserId_mock = currentUserId

        // Catch up so hasSeenFirstUnreadMessage is true (read channel, no first unread).
        channelControllerMock.channel_mock = .mock(
            cid: .unique,
            ownCapabilities: [.markRead],
            unreadCount: .noUnread,
            reads: [
                .mock(
                    lastReadAt: .distantFuture,
                    lastReadMessageId: lastMessage.id,
                    unreadMessagesCount: 0,
                    user: .mock(id: currentUserId)
                )
            ]
        )
        vc.channelController(channelControllerMock, didUpdateMessages: [])
        mockedListView.updateMessagesCompletion?()
        vc.chatMessageListVC(ChatMessageListVC_Mock(), scrollViewDidScroll: UIScrollView())

        // New unread arrives while still at the bottom.
        channelControllerMock.channel_mock = .mock(
            cid: .unique,
            ownCapabilities: [.markRead],
            unreadCount: ChannelUnreadCount(messages: 1, mentions: 0),
            reads: [
                .mock(
                    lastReadAt: Date(timeIntervalSince1970: 50),
                    lastReadMessageId: .unique,
                    unreadMessagesCount: 1,
                    user: .mock(id: currentUserId)
                )
            ]
        )
        channelControllerMock.markReadCallCount = 0

        XCTAssertTrue(vc.shouldMarkChannelRead)

        vc.viewWillDisappear(false)

        XCTAssertEqual(channelControllerMock.markReadCallCount, 1)
    }

    // MARK: - chatMessageListVC(_:headerViewForMessage:at)

    func test_headerViewForMessage_whenMessageShouldShowDateSeparator() throws {
        var components = Components.mock
        components.channelHeaderView = ChatChannelHeaderViewMock.self
        components.messageComposerVC = ComposerVC_Mock.self
        components.messageListDateSeparatorEnabled = true
        vc.components = components
        vc.messageListVC.components = components
        vc.messages = [
            .mock(createdAt: Date(timeIntervalSince1970: 0)),
            .mock(createdAt: Date(timeIntervalSince1970: 86401))
        ]
        channelControllerMock.simulateInitial(
            channel: .mock(cid: .unique, unreadCount: ChannelUnreadCount(messages: 1, mentions: 0)),
            messages: vc.messages,
            state: .remoteDataFetched
        )
        vc.didFinishSynchronizing(with: nil)
        vc.messageListVC.dataSource = vc
        let header = vc.chatMessageListVC(
            vc.messageListVC,
            headerViewForMessage: .mock(createdAt: Date(timeIntervalSince1970: 0)),
            at: .init(row: 0, section: 0)
        )
        let headerDecorationView = try XCTUnwrap(header as? ChatChannelMessageHeaderDecoratorView)

        // Based on our implementation, views are not fully set up until they have a superview. We are forcing it here.
        let view = UIView()
        view.addSubview(headerDecorationView)

        XCTAssertEqual(headerDecorationView.dateView.textLabel.text, "Jan 01")
        XCTAssertTrue(headerDecorationView.unreadCountView.isHidden)
    }

    func test_headerViewForMessage_whenPreviousMessageNil_whenNotLoadedAllPreviousMessages() throws {
        var components = Components.mock
        components.channelHeaderView = ChatChannelHeaderViewMock.self
        components.messageComposerVC = ComposerVC_Mock.self
        components.messageListDateSeparatorEnabled = true
        vc.components = components
        vc.messageListVC.components = components
        vc.messages = [
            .mock(createdAt: Date(timeIntervalSince1970: 86401))
        ]
        channelControllerMock.simulateInitial(
            channel: .mock(cid: .unique, unreadCount: ChannelUnreadCount(messages: 1, mentions: 0)),
            messages: vc.messages,
            state: .remoteDataFetched
        )
        vc.didFinishSynchronizing(with: nil)
        channelControllerMock.hasLoadedAllPreviousMessages_mock = false
        vc.messageListVC.dataSource = vc
        let header = vc.chatMessageListVC(
            vc.messageListVC,
            headerViewForMessage: .mock(createdAt: Date(timeIntervalSince1970: 0)),
            at: .init(row: 0, section: 0)
        )
        XCTAssertNil(header)
    }

    func test_headerViewForMessage_whenPreviousMessageNil_whenLoadedAllPreviousMessages() throws {
        var components = Components.mock
        components.channelHeaderView = ChatChannelHeaderViewMock.self
        components.messageComposerVC = ComposerVC_Mock.self
        components.messageListDateSeparatorEnabled = true
        vc.components = components
        vc.messageListVC.components = components
        vc.messages = [
            .mock(createdAt: Date(timeIntervalSince1970: 86401))
        ]
        channelControllerMock.simulateInitial(
            channel: .mock(cid: .unique, unreadCount: ChannelUnreadCount(messages: 1, mentions: 0)),
            messages: vc.messages,
            state: .remoteDataFetched
        )
        vc.didFinishSynchronizing(with: nil)
        channelControllerMock.hasLoadedAllPreviousMessages_mock = true
        vc.messageListVC.dataSource = vc
        let header = vc.chatMessageListVC(
            vc.messageListVC,
            headerViewForMessage: .mock(createdAt: Date(timeIntervalSince1970: 0)),
            at: .init(row: 0, section: 0)
        )
        let headerDecorationView = try XCTUnwrap(header as? ChatChannelMessageHeaderDecoratorView)
        let view = UIView()
        view.addSubview(headerDecorationView)
        XCTAssertEqual(headerDecorationView.dateView.textLabel.text, "Jan 01")
        XCTAssertTrue(headerDecorationView.unreadCountView.isHidden)
    }

    func test_headerViewForMessage_whenUnreadSeparatorIsEnabled_whenMessageShouldShowDateSeparator_AndIsMarkedAsUnread() throws {
        var components = Components.mock
        components.channelHeaderView = ChatChannelHeaderViewMock.self
        components.messageComposerVC = ComposerVC_Mock.self
        components.messageListDateSeparatorEnabled = true
        components.isUnreadMessagesSeparatorEnabled = true
        vc.components = components
        vc.messageListVC.components = components

        // Simulate marking a message as unread
        let firstMessageId = MessageId.unique
        channelControllerMock.mockFirstUnreadMessageId = firstMessageId
        vc.channelController(channelControllerMock, didUpdateMessages: [])
        vc.messages = [
            .mock(id: firstMessageId, text: "First message", createdAt: Date(timeIntervalSince1970: 0)),
            .mock(text: "Second message", createdAt: Date(timeIntervalSince1970: 86401))
        ]
        vc.didFinishSynchronizing(with: nil)
        vc.channelController.client.authenticationRepository.setMockToken()
        channelControllerMock.simulateInitial(
            channel: .mock(cid: .unique, ownCapabilities: [.sendMessage, .readEvents], unreadCount: ChannelUnreadCount(messages: 1, mentions: 0)),
            messages: vc.messages,
            state: .remoteDataFetched
        )
        let channel = try XCTUnwrap(vc.channelController.channel)
        vc.channelController.markUnread(from: firstMessageId)
        vc.channelController(vc.channelController, didUpdateChannel: EntityChange<ChatChannel>.update(channel))
        vc.messageListVC.dataSource = vc
        let header = vc.chatMessageListVC(
            vc.messageListVC,
            headerViewForMessage: .mock(id: firstMessageId, createdAt: Date(timeIntervalSince1970: 0)),
            at: .init(row: 0, section: 0)
        )
        let headerDecorationView = try XCTUnwrap(header as? ChatChannelMessageHeaderDecoratorView)
        let headerDecorationViewContent = try XCTUnwrap(headerDecorationView.content)
        XCTAssertTrue(headerDecorationViewContent.shouldShowDate)
        XCTAssertTrue(headerDecorationViewContent.shouldShowUnreadMessages)

        // Based on our implementation, views are not fully set up until they have a superview. We are forcing it here.
        let view = UIView()
        view.addSubview(headerDecorationView)

        XCTAssertEqual(
            headerDecorationView.dateView.textLabel.text,
            "Jan 01"
        )

        XCTAssertEqual(
            headerDecorationView.unreadCountView.messagesCountDecorationView.textLabel.text,
            "UNREAD MESSAGES"
        )
        AssertSnapshot(vc, variants: [.defaultLight])
    }

    func test_shouldMarkChannelRead_whenUnreadCountPositive_whileAtBottom_returnsTrue() throws {
        // Regression: when a new message arrives, `didUpdateChannel` can fire with unread > 0
        // before `self.messages` includes that message. Outstanding unreads while at the bottom
        // must still count as should-mark-read so the banner/pill are not anchored.
        let mockedListView = makeMockMessageListView()
        let currentUserId = UserId.unique
        let lastMessage = ChatMessage.mock(createdAt: Date(timeIntervalSince1970: 100))
        vc.mockIsViewVisible(true)
        vc.components.isJumpToUnreadEnabled = true
        vc.messages = [lastMessage]
        channelControllerMock.messages_mock = [lastMessage]
        channelControllerMock.state_mock = .remoteDataFetched
        channelControllerMock.channel_mock = .mock(
            cid: .unique,
            ownCapabilities: [.markRead],
            unreadCount: ChannelUnreadCount(messages: 1, mentions: 0),
            reads: [
                .mock(
                    lastReadAt: Date(timeIntervalSince1970: 200), // newer than stale last message
                    lastReadMessageId: lastMessage.id,
                    unreadMessagesCount: 1,
                    user: .mock(id: currentUserId)
                )
            ]
        )
        mockedListView.mockIsLastCellFullyVisible = true
        channelControllerMock.hasLoadedAllNextMessages_mock = true
        channelControllerMock.markedAsUnread_mock = false
        try XCTUnwrap(channelControllerMock.client as? ChatClient_Mock).currentUserId_mock = currentUserId

        // Establish hasSeenFirstUnreadMessage via a prior read state.
        channelControllerMock.channel_mock = .mock(
            cid: .unique,
            ownCapabilities: [.markRead],
            unreadCount: .noUnread,
            reads: [.mock(lastReadAt: .distantFuture, lastReadMessageId: lastMessage.id, unreadMessagesCount: 0, user: .mock(id: currentUserId))]
        )
        vc.channelController(channelControllerMock, didUpdateMessages: [])
        mockedListView.updateMessagesCompletion?()
        vc.chatMessageListVC(ChatMessageListVC_Mock(), scrollViewDidScroll: UIScrollView())

        // Restore the unread channel update that races ahead of the message list.
        channelControllerMock.channel_mock = .mock(
            cid: .unique,
            ownCapabilities: [.markRead],
            unreadCount: ChannelUnreadCount(messages: 1, mentions: 0),
            reads: [
                .mock(
                    lastReadAt: Date(timeIntervalSince1970: 200),
                    lastReadMessageId: lastMessage.id,
                    unreadMessagesCount: 1,
                    user: .mock(id: currentUserId)
                )
            ]
        )

        XCTAssertTrue(vc.shouldMarkChannelRead)
        XCTAssertFalse(vc.chatMessageListShouldShowJumpToUnread(vc.messageListVC))
    }

    func test_shouldMarkChannelRead_whenSoftUnread_returnsTrueEvenWhenLastReadAtIsAfterLastMessage() throws {
        let mockedListView = makeMockMessageListView()
        let currentUserId = UserId.unique
        let lastMessage = ChatMessage.mock(createdAt: Date(timeIntervalSince1970: 100))
        vc.mockIsViewVisible(true)
        vc.components.isJumpToUnreadEnabled = true
        vc.messages = [lastMessage]
        channelControllerMock.messages_mock = [lastMessage]
        channelControllerMock.state_mock = .remoteDataFetched
        channelControllerMock.channel_mock = .mock(
            cid: .unique,
            ownCapabilities: [.markRead],
            unreadCount: .noUnread,
            softUnread: true,
            reads: [
                .mock(
                    lastReadAt: Date(timeIntervalSince1970: 200),
                    lastReadMessageId: lastMessage.id,
                    unreadMessagesCount: 0,
                    softUnread: true,
                    user: .mock(id: currentUserId)
                )
            ]
        )
        mockedListView.mockIsLastCellFullyVisible = true
        channelControllerMock.hasLoadedAllNextMessages_mock = true
        channelControllerMock.markedAsUnread_mock = false
        try XCTUnwrap(channelControllerMock.client as? ChatClient_Mock).currentUserId_mock = currentUserId

        vc.channelController(channelControllerMock, didUpdateMessages: [])
        mockedListView.updateMessagesCompletion?()

        XCTAssertTrue(vc.shouldMarkChannelRead)
    }

    func test_didUpdateChannel_whenShouldMarkChannelRead_doesNotAnchorUnreadBanner() throws {
        let mockedListView = makeMockMessageListView()
        let currentUserId = UserId.unique
        let lastMessage = ChatMessage.mock(id: .unique, text: "Latest", createdAt: Date(timeIntervalSince1970: 100))
        vc.components.isJumpToUnreadEnabled = true
        vc.components.isUnreadMessagesSeparatorEnabled = true
        vc.mockIsViewVisible(true)
        vc.messages = [lastMessage]
        channelControllerMock.messages_mock = [lastMessage]
        channelControllerMock.mockFirstUnreadMessageId = nil
        mockedListView.mockIsLastCellFullyVisible = true
        channelControllerMock.hasLoadedAllNextMessages_mock = true
        channelControllerMock.markedAsUnread_mock = false
        channelControllerMock.state_mock = .remoteDataFetched
        try XCTUnwrap(channelControllerMock.client as? ChatClient_Mock).currentUserId_mock = currentUserId

        // Catch up so hasSeenFirstUnreadMessage is true (read channel, no first unread).
        channelControllerMock.channel_mock = .mock(
            cid: .unique,
            ownCapabilities: [.markRead],
            unreadCount: .noUnread,
            reads: [.mock(lastReadAt: .distantFuture, lastReadMessageId: lastMessage.id, unreadMessagesCount: 0, user: .mock(id: currentUserId))]
        )
        vc.channelController(channelControllerMock, didUpdateMessages: [])
        mockedListView.updateMessagesCompletion?()
        vc.chatMessageListVC(ChatMessageListVC_Mock(), scrollViewDidScroll: UIScrollView())
        channelControllerMock.markReadCallCount = 0

        // New unread arrives while still at the bottom.
        channelControllerMock.mockFirstUnreadMessageId = lastMessage.id
        let unreadChannel = ChatChannel.mock(
            cid: .unique,
            ownCapabilities: [.markRead],
            unreadCount: ChannelUnreadCount(messages: 1, mentions: 0),
            reads: [
                .mock(
                    lastReadAt: Date(timeIntervalSince1970: 50),
                    lastReadMessageId: .unique,
                    unreadMessagesCount: 1,
                    user: .mock(id: currentUserId)
                )
            ]
        )
        channelControllerMock.channel_mock = unreadChannel
        vc.channelController(vc.channelController, didUpdateChannel: .update(unreadChannel))

        XCTAssertEqual(channelControllerMock.markReadCallCount, 1)

        let header = vc.chatMessageListVC(
            vc.messageListVC,
            headerViewForMessage: lastMessage,
            at: IndexPath(item: 0, section: 0)
        ) as? ChatChannelMessageHeaderDecoratorView
        XCTAssertFalse(header?.content?.shouldShowUnreadMessages ?? false)
    }

    func test_didUpdateChannel_whenChannelBecomesReadInBackground_unreadMessagesBannerRemainsVisible() throws {
        // Regression test: the unread messages banner should keep showing for the session even if
        // `markRead()` is triggered automatically in the background and resets the channel's unread
        // count. It should only disappear the next time the channel is opened.
        var components = Components.mock
        components.channelHeaderView = ChatChannelHeaderViewMock.self
        components.messageComposerVC = ComposerVC_Mock.self
        components.isUnreadMessagesSeparatorEnabled = true
        vc.components = components
        vc.messageListVC.components = components
        vc.messageListVC.dataSource = vc

        let firstMessageId = MessageId.unique
        channelControllerMock.mockFirstUnreadMessageId = firstMessageId
        vc.messages = [
            .mock(id: firstMessageId, text: "First unread message", createdAt: Date(timeIntervalSince1970: 0)),
            .mock(text: "Newer message", createdAt: Date(timeIntervalSince1970: 1))
        ]

        // The channel opens with an unread message (e.g. it was previously marked as unread).
        let unreadChannel = ChatChannel.mock(cid: .unique, ownCapabilities: [.markRead], unreadCount: ChannelUnreadCount(messages: 1, mentions: 0))
        channelControllerMock.simulateInitial(channel: unreadChannel, messages: vc.messages, state: .remoteDataFetched)
        vc.channelController(vc.channelController, didUpdateChannel: .update(unreadChannel))

        func shouldShowUnreadMessages() throws -> Bool {
            let header = vc.chatMessageListVC(
                vc.messageListVC,
                headerViewForMessage: .mock(id: firstMessageId, createdAt: Date(timeIntervalSince1970: 0)),
                at: .init(row: 0, section: 0)
            )
            let headerDecorationView = try XCTUnwrap(header as? ChatChannelMessageHeaderDecoratorView)
            return try XCTUnwrap(headerDecorationView.content).shouldShowUnreadMessages
        }

        XCTAssertTrue(try shouldShowUnreadMessages())

        // Simulate the channel being auto-marked-as-read in the background (e.g. a `markRead()`
        // triggered by `viewDidAppear`/scrolling completing), which resets the unread count to 0
        // and triggers a new `didUpdateChannel` callback, just like it would right after opening.
        let readChannel = ChatChannel.mock(cid: unreadChannel.cid, unreadCount: .noUnread)
        channelControllerMock.channel_mock = readChannel
        vc.channelController(vc.channelController, didUpdateChannel: .update(readChannel))

        XCTAssertTrue(try shouldShowUnreadMessages())
    }

    func test_headerViewForMessage_whenUnreadSeparatorIsDisabled_whenMessageShouldShowDateSeparator_AndIsMarkedAsUnread() throws {
        var components = Components.mock
        components.channelHeaderView = ChatChannelHeaderViewMock.self
        components.messageComposerVC = ComposerVC_Mock.self
        components.messageListDateSeparatorEnabled = true
        components.isUnreadMessagesSeparatorEnabled = false
        vc.components = components
        vc.messageListVC.components = components

        // Simulate marking a message as unread
        let firstMessageId = MessageId.unique
        channelControllerMock.mockFirstUnreadMessageId = firstMessageId
        vc.channelController(channelControllerMock, didUpdateMessages: [])
        vc.messages = [
            .mock(id: firstMessageId, text: "First message", createdAt: Date(timeIntervalSince1970: 0)),
            .mock(text: "Second message", createdAt: Date(timeIntervalSince1970: 86401))
        ]
        vc.channelController.client.authenticationRepository.setMockToken()
        channelControllerMock.simulateInitial(
            channel: .mock(cid: .unique, ownCapabilities: [.sendMessage, .readEvents], unreadCount: ChannelUnreadCount(messages: 1, mentions: 0)),
            messages: vc.messages,
            state: .remoteDataFetched
        )
        let channel = try XCTUnwrap(vc.channelController.channel)
        vc.channelController.markUnread(from: firstMessageId)
        vc.channelController(vc.channelController, didUpdateChannel: EntityChange<ChatChannel>.update(channel))
        vc.messageListVC.dataSource = vc
        let header = vc.chatMessageListVC(
            vc.messageListVC,
            headerViewForMessage: .mock(id: firstMessageId, createdAt: Date(timeIntervalSince1970: 0)),
            at: .init(row: 0, section: 0)
        )
        let headerDecorationView = try XCTUnwrap(header as? ChatChannelMessageHeaderDecoratorView)
        let headerDecorationViewContent = try XCTUnwrap(headerDecorationView.content)
        XCTAssertTrue(headerDecorationViewContent.shouldShowDate)
        XCTAssertFalse(headerDecorationViewContent.shouldShowUnreadMessages)

        // Based on our implementation, views are not fully set up until they have a superview. We are forcing it here.
        let view = UIView()
        view.addSubview(headerDecorationView)

        XCTAssertEqual(
            headerDecorationView.dateView.textLabel.text,
            "Jan 01"
        )
        AssertSnapshot(vc, variants: [.defaultLight])
    }

    func test_didUpdateChannel_shouldUpdateChannelAvatarView() {
        vc.setUp()

        let previousChannel = ChatChannel.mockNonDMChannel(name: "Previous")
        vc.channelAvatarView.content = (previousChannel, .unique)

        let newChannel = ChatChannel.mockNonDMChannel(name: "New")
        channelControllerMock.channel_mock = newChannel
        vc.channelController(vc.channelController, didUpdateChannel: .update(newChannel))

        XCTAssertEqual(vc.channelAvatarView.content.channel?.name, "New")
    }

    func test_didUpdateChannel_whenHeaderViewHasEmptyController_shouldSetChannelController() {
        vc.setUp()

        vc.headerView.channelController = nil

        let newChannel = ChatChannel.mockNonDMChannel(name: "New")
        channelControllerMock.channel_mock = newChannel
        vc.channelController(vc.channelController, didUpdateChannel: .update(newChannel))

        XCTAssertNotNil(vc.headerView.channelController)
    }

    func test_didUpdateChannel_whenHeaderViewHasController_shouldNotSetNewController() {
        vc.setUp()

        vc.headerView.channelController = channelControllerMock

        let newChannel = ChatChannel.mockNonDMChannel(name: "New")
        channelControllerMock.channel_mock = newChannel
        vc.channelController(vc.channelController, didUpdateChannel: .update(newChannel))

        XCTAssertTrue(vc.headerView.channelController === channelControllerMock)
    }

    // MARK: - setUp

    func test_setUp_messagesListVCAndMessageComposerVCHaveTheExpectedAudioPlayerInstance() {
        vc.setUp()

        XCTAssertTrue(vc.messageListVC.audioPlayer === vc.audioPlayer)
        XCTAssertTrue(vc.messageComposerVC.audioPlayer === vc.audioPlayer)
    }

    func test_setUp_audioPlayerIsKindOfQueuePlayer_audioPlayerDatasourceWasSetCorrectly() {
        vc.setUp()

        XCTAssertTrue((vc.audioPlayer as? StreamAudioQueuePlayer)?.dataSource === vc)
    }

    func test_setUp_whenSwipeToReplyIsTriggered_thenComposerHasQuotingMessageState() {
        vc.setUp()

        let expectMessage = ChatMessage.unique
        vc.messageListVC.swipeToReplyGestureHandler.onReply?(expectMessage)

        XCTAssertEqual(vc.messageComposerVC.content.state, .quote)
        XCTAssertEqual(vc.messageComposerVC.content.quotingMessage?.id, expectMessage.id)
    }

    func test_setUp_whenGivenMessageAroundId_whenShouldAnimateJumpToMessageWhenOpeningChannelIsTrue_thenAnimate() {
        var components = Components.mock
        components.shouldAnimateJumpToMessageWhenOpeningChannel = true
        components.messageListVC = ChatMessageListVC_Mock.self
        vc.components = components
        let messageListVCMock = vc.messageListVC as? ChatMessageListVC_Mock

        channelControllerMock.channelQuery_mock = .init(
            cid: .unique,
            pageSize: 10,
            paginationParameter: .around(.newUniqueId)
        )

        vc.setUp()

        channelControllerMock.synchronize_completion?(nil)

        XCTAssertEqual(messageListVCMock?.jumpToMessageCallCount, 1)
        XCTAssertEqual(messageListVCMock?.jumpToMessageCalledWith?.animated, true)
    }

    func test_setUp_whenGivenMessageAroundId_whenShouldAnimateJumpToMessageWhenOpeningChannelIsFalse_thenDoNotAnimate() {
        var components = Components.mock
        components.shouldAnimateJumpToMessageWhenOpeningChannel = false
        components.messageListVC = ChatMessageListVC_Mock.self
        vc.components = components
        let messageListVCMock = vc.messageListVC as? ChatMessageListVC_Mock

        channelControllerMock.channelQuery_mock = .init(
            cid: .unique,
            pageSize: 10,
            paginationParameter: .around(.newUniqueId)
        )

        vc.setUp()

        channelControllerMock.synchronize_completion?(nil)

        XCTAssertEqual(messageListVCMock?.jumpToMessageCallCount, 1)
        XCTAssertEqual(messageListVCMock?.jumpToMessageCalledWith?.animated, false)
    }

    func test_jumpToMessage_whenShouldHighlight_highlightsTheMessageCell() {
        var components = Components.mock
        components.messageListVC = ChatMessageListVC_Mock.self
        vc.components = components
        let messageListVCMock = vc.messageListVC as? ChatMessageListVC_Mock

        vc.jumpToMessage(id: "message", shouldHighlight: true)
        messageListVCMock?.jumpToMessageCalledWith?.onHighlight?(IndexPath(item: 3, section: 0))

        XCTAssertEqual(messageListVCMock?.jumpToMessageCalledWith?.id, "message")
        XCTAssertEqual(messageListVCMock?.highlightCellCalledWith, IndexPath(item: 3, section: 0))
    }

    func test_jumpToMessage_whenShouldNotHighlight_doesNotPassHighlight() {
        var components = Components.mock
        components.messageListVC = ChatMessageListVC_Mock.self
        vc.components = components
        let messageListVCMock = vc.messageListVC as? ChatMessageListVC_Mock

        vc.jumpToMessage(id: "message", shouldHighlight: false)

        XCTAssertEqual(messageListVCMock?.jumpToMessageCallCount, 1)
        XCTAssertNil(messageListVCMock?.jumpToMessageCalledWith?.onHighlight)
    }

    // MARK: - didFinishSynchronizing()

    func test_didFinishSynchronizing_whenPaginationParameterIsAroundMessageId_shouldJumpToMessage() {
        var components = Components.mock
        components.messageListVC = ChatMessageListVC_Mock.self
        vc.components = components
        let messageListVCMock = vc.messageListVC as? ChatMessageListVC_Mock

        channelControllerMock.channelQuery_mock = .init(
            cid: .unique,
            paginationParameter: .around(.newUniqueId)
        )

        vc.didFinishSynchronizing(with: nil)
        
        XCTAssertEqual(messageListVCMock?.jumpToMessageCallCount, 1)
    }

    func test_didFinishSynchronizing_whenPaginationParameterIsAroundMessageId_whenInitialReplyId_shouldJumpToParentAndReply() {
        var components = Components.mock
        components.messageListVC = ChatMessageListVC_Mock.self
        vc.components = components
        let messageListVCMock = vc.messageListVC as? ChatMessageListVC_Mock

        channelControllerMock.channelQuery_mock = .init(
            cid: .unique,
            paginationParameter: .around(.newUniqueId)
        )

        vc.initialReplyId = .newUniqueId

        vc.didFinishSynchronizing(with: nil)

        AssertAsync.willBeEqual(messageListVCMock?.jumpToMessageCallCount, 2)
    }

    func test_didFinishSynchronizing_whenPaginationParameterNotAroundMessage_whenShouldJumpToUnreadWhenOpeningChannel_shouldJumpToUnreadMessage() {
        var components = Components.mock
        components.shouldJumpToUnreadWhenOpeningChannel = true
        components.messageListVC = ChatMessageListVC_Mock.self
        vc.components = components
        let messageListVCMock = vc.messageListVC as? ChatMessageListVC_Mock

        channelControllerMock.channelQuery_mock = .init(
            cid: .unique
        )

        vc.didFinishSynchronizing(with: nil)

        AssertAsync.willBeEqual(messageListVCMock?.jumpToMessageCallCount, 0)
        XCTAssertEqual(messageListVCMock?.jumpToUnreadMessageCallCount, 1)
    }

    func test_didFinishSynchronizing_whenPaginationParameterNotAroundMessage_whenNotJumpToUnreadWhenOpeningChannel_shouldNotJumpToUnreadMessage() {
        var components = Components.mock
        components.shouldJumpToUnreadWhenOpeningChannel = false
        components.messageListVC = ChatMessageListVC_Mock.self
        vc.components = components
        let messageListVCMock = vc.messageListVC as? ChatMessageListVC_Mock

        channelControllerMock.channelQuery_mock = .init(
            cid: .unique
        )

        vc.didFinishSynchronizing(with: nil)

        AssertAsync.willBeEqual(messageListVCMock?.jumpToMessageCallCount, 0)
        XCTAssertEqual(messageListVCMock?.jumpToUnreadMessageCallCount, 0)
    }

    func test_didFinishSynchronizing_whenPaginationParameterIsAroundMessage_whenShouldJumpToUnreadWhenOpeningChannel_shouldNotJumpToUnreadMessage() {
        var components = Components.mock
        components.shouldJumpToUnreadWhenOpeningChannel = false
        components.messageListVC = ChatMessageListVC_Mock.self
        vc.components = components
        let messageListVCMock = vc.messageListVC as? ChatMessageListVC_Mock

        channelControllerMock.channelQuery_mock = .init(
            cid: .unique,
            paginationParameter: .around(.unique)
        )

        vc.didFinishSynchronizing(with: nil)

        /// If there is a message id to jump, ignore the jump to unread messages.
        AssertAsync.willBeEqual(messageListVCMock?.jumpToMessageCallCount, 1)
        XCTAssertEqual(messageListVCMock?.jumpToUnreadMessageCallCount, 0)
    }

    // MARK: - audioQueuePlayerNextAssetURL

    func test_audioQueuePlayerNextAssetURL_callsNextAvailableVoiceRecordingProvideWithExpectedInputAndReturnsValue() throws {
        var components = Components.mock
        components.audioQueuePlayerNextItemProvider = MockAudioQueuePlayerNextItemProvider.self
        vc.components = components
        let currentAssetURL = URL.unique()
        let expected = URL.unique()
        let mockAudioQueuePlayerNextItemProvider = try XCTUnwrap(vc.audioQueuePlayerNextItemProvider as? MockAudioQueuePlayerNextItemProvider)
        mockAudioQueuePlayerNextItemProvider.findNextItemResult = expected

        let actual = vc.audioQueuePlayerNextAssetURL(vc.audioPlayer, currentAssetURL: currentAssetURL)

        XCTAssertEqual(mockAudioQueuePlayerNextItemProvider.findNextItemWasCalledWithCurrentVoiceRecordingURL, currentAssetURL)
        XCTAssertEqual(mockAudioQueuePlayerNextItemProvider.findNextItemWasCalledWithLookUpScope, .subsequentMessagesFromUser)
        XCTAssertEqual(actual, expected)
    }

    // MARK: - Draft Messages

    func test_channelWithDraftMessage_showsDraftInComposer() {
        let draftMessage = DraftMessage.mock(text: "Draft message text")
        
        channelControllerMock.channel_mock = .mock(
            cid: .unique,
            draftMessage: draftMessage
        )
        
        vc.view.layoutIfNeeded()
        
        AssertSnapshot(vc, variants: [.defaultLight])
    }

    func test_channelWithDraftMessage_withQuotedMessage_showsDraftInComposer() {
        let quotedMessage = ChatMessage.mock(
            id: .unique,
            cid: .unique,
            text: "Quoted message",
            author: .mock(id: .unique)
        )
        
        let draftMessage = DraftMessage.mock(
            text: "Draft with quote",
            quotedMessage: quotedMessage
        )
        
        channelControllerMock.channel_mock = .mock(
            cid: .unique,
            draftMessage: draftMessage
        )
        
        vc.view.layoutIfNeeded()
        
        AssertSnapshot(vc, variants: [.defaultLight])
    }

    func test_channelWithDraftMessage_withCommand_showsDraftInComposer() {
        let draftMessage = DraftMessage.mock(
            text: "Hey",
            command: "Giphy"
        )

        channelControllerMock.channel_mock = .mock(
            cid: .unique,
            draftMessage: draftMessage
        )

        vc.view.layoutIfNeeded()

        AssertSnapshot(vc, variants: [.defaultLight])
    }

    func test_channelWithDraftMessage_withUnknownCommand_showsDraftInComposer() {
        let draftMessage = DraftMessage.mock(
            text: "/test"
        )

        channelControllerMock.channel_mock = .mock(
            cid: .unique,
            draftMessage: draftMessage
        )

        vc.view.layoutIfNeeded()

        AssertSnapshot(vc, variants: [.defaultLight])
    }

    func test_channelWithDraftMessage_whenDraftIsUpdatedFromEvent_updatesDraftInComposer() {
        let draftMessage = DraftMessage.mock(text: "Draft Message")

        let channel = ChatChannel.mock(cid: .unique, draftMessage: draftMessage)
        channelControllerMock.channel_mock = channel

        vc.view.layoutIfNeeded()

        let updatedDraftMessage = DraftMessage.mock(text: "Updated draft")
        let updatedChannel = ChatChannel.mock(cid: .unique, draftMessage: updatedDraftMessage)
        channelControllerMock.channel_mock = updatedChannel
        channelControllerMock.mockCid = channel.cid
        let event = DraftUpdatedEvent(
            cid: channel.cid,
            channel: channel,
            draftMessage: updatedDraftMessage,
            createdAt: .unique
        )
        vc.eventsController(vc.eventsController, didReceiveEvent: event)

        AssertSnapshot(vc, variants: [.defaultLight])
    }

    func test_channelWithDraftMessage_whenDraftIsUpdatedFromEvent_whenThread_shouldNotUpdateChannelComposer() {
        let draftMessage = DraftMessage.mock(text: "Draft Message")

        let channel = ChatChannel.mock(cid: .unique, draftMessage: draftMessage)
        channelControllerMock.channel_mock = channel

        vc.view.layoutIfNeeded()

        let updatedDraftMessage = DraftMessage.mock(threadId: .unique, text: "Updated draft")
        channelControllerMock.mockCid = channel.cid
        let event = DraftUpdatedEvent(
            cid: channel.cid,
            channel: channel,
            draftMessage: updatedDraftMessage,
            createdAt: .unique
        )
        vc.eventsController(vc.eventsController, didReceiveEvent: event)

        AssertSnapshot(vc, variants: [.defaultLight])
    }
}

private extension ChatChannelVC_Tests {
    func makeMockMessageListView(channelVC: ChatChannelVC? = nil) -> ChatMessageListView_Mock {
        let vc = channelVC ?? self.vc!
        vc.messageListVC.components.messageListView = ChatMessageListView_Mock.self
        return vc.messageListVC.listView as! ChatMessageListView_Mock
    }
}

private class ChatChannelHeaderViewMock: ChatChannelHeaderView {
    override var currentUserId: UserId? {
        .unique
    }

    override func setUp() {
        super.setUp()

        let mockedChannelController = ChatChannelController_Mock.mock()
        mockedChannelController.channel_mock = .mock(cid: .unique)
        channelController = mockedChannelController
    }
}

class ComposerVC_Mock: ComposerVC {
    var mockChannelController: ChatChannelController_Mock?
    var callUpdateContent: Bool = true

    var updateContentCallCount = 0

    override var isCommandsEnabled: Bool {
        true
    }

    override var isAttachmentsEnabled: Bool {
        true
    }

    override var isSendMessageEnabled: Bool {
        true
    }

    override func updateContent() {
        if callUpdateContent {
            super.updateContent()
        }

        updateContentCallCount += 1
    }

    override func setUp() {
        super.setUp()

        super.channelController = mockChannelController
    }
}

class ThrottlerMock: Throttler {
    init() {
        super.init(interval: 0)
    }

    override func execute(_ action: @escaping () -> Void) {
        action()
    }

    var cancelCallCount = 0
    override func cancel() {
        super.cancel()
        cancelCallCount += 1
    }
}
