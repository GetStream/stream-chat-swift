//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import StreamChat
import UIKit

/// Controller responsible for displaying the channel messages.
@available(iOSApplicationExtension, unavailable)
open class ChatChannelVC: _ViewController,
    ThemeProvider,
    ChatMessageListVCDataSource,
    ChatMessageListVCDelegate,
    ChatChannelControllerDelegate,
    EventsControllerDelegate,
    AudioQueuePlayerDatasource {
    /// Controller for observing data changes within the channel.
    open var channelController: ChatChannelController!

    /// User search controller for suggestion users when typing in the composer.
    open lazy var userSuggestionSearchController: ChatUserSearchController =
        channelController.client.userSearchController()

    /// A controller for observing web socket events.
    public lazy var eventsController: EventsController = client.eventsController()

    /// The size of the channel avatar.
    open var channelAvatarSize: CGSize {
        CGSize(width: 32, height: 32)
    }

    public var client: ChatClient {
        channelController.client
    }

    /// Component responsible for setting the correct offset when keyboard frame is changed.
    open lazy var keyboardHandler: KeyboardHandler = ComposerKeyboardHandler(
        composerParentVC: self,
        composerBottomConstraint: messageComposerBottomConstraint,
        messageListVC: messageListVC
    )

    /// The message list component responsible to render the messages.
    open lazy var messageListVC: ChatMessageListVC = components
        .messageListVC
        .init()

    /// Controller that handles the composer view
    open private(set) lazy var messageComposerVC = components
        .messageComposerVC
        .init()

    /// The audioPlayer  that will be used for the playback of VoiceRecordings
    open private(set) lazy var audioPlayer: AudioPlaying = components
        .audioPlayer
        .init()

    /// The provider that will be asked to provide the next VoiceRecording to play automatically once the
    /// currently playing one, finishes.
    open private(set) lazy var audioQueuePlayerNextItemProvider: AudioQueuePlayerNextItemProvider = components
        .audioQueuePlayerNextItemProvider
        .init()

    /// The navigation header view.
    open private(set) lazy var headerView: ChatChannelHeaderView = components
        .channelHeaderView.init()
        .withoutAutoresizingMaskConstraints

    /// View for displaying the channel image in the navigation bar.
    open private(set) lazy var channelAvatarView = components
        .channelAvatarView.init()
        .withoutAutoresizingMaskConstraints

    /// The message composer bottom constraint used for keyboard animation handling.
    public var messageComposerBottomConstraint: NSLayoutConstraint?

    /// A boolean value indicating whether the last message is fully visible or not.
    open var isLastMessageFullyVisible: Bool {
        messageListVC.listView.isLastCellFullyVisible
    }
    
    /// A boolean value indicating whether it should mark the channel read.
    open var shouldMarkChannelRead: Bool {
        guard isViewVisible, case .remoteDataFetched = channelController.state else {
            return false
        }

        guard let channel = channelController.channel else { return false }
        let isLocalReadEnabled = client.config.isLocalUnreadCountEnabled && !channel.config.readEventsEnabled
        guard channel.canMarkRead || isLocalReadEnabled else { return false }

        guard components.isJumpToUnreadEnabled else {
            return isLastMessageFullyVisible && isFirstPageLoaded
        }
        guard isLastMessageVisibleOrSeen else { return false }
        guard isFirstPageLoaded else { return false }
        guard !hasMarkedMessageAsUnread else { return false }
        guard hasSeenFirstUnreadMessage || isLocalReadEnabled else { return false }

        guard let currentUserId = client.currentUserId else { return false }
        // Prefer the controller's latest messages — `self.messages` can still be stale when
        // `didUpdateChannel` fires for a newly incremented unread count before `didUpdateMessages`.
        // In that race, treating outstanding unreads as "should mark read" prevents the unread
        // banner/pill from being anchored for messages the user is already looking at.
        if channel.unreadCount.messages > 0 {
            return true
        }
        guard let read = channel.read(for: currentUserId),
              let lastMessage = channelController.messages.first ?? messages.first else {
            return true // no read state, always mark as read
        }
        return read.lastReadAt < lastMessage.createdAt
    }

    private var isLastMessageVisibleOrSeen: Bool {
        hasSeenLastMessage || isLastMessageFullyVisible
    }

    /// A component responsible to handle when to load new or old messages.
    private lazy var viewPaginationHandler: StatefulViewPaginationHandling = {
        InvertedScrollViewPaginationHandler.make(scrollView: messageListVC.listView)
    }()

    /// The throttler to make sure that the marking read is not spammed.
    var markReadThrottler: Throttler = Throttler(interval: 3, queue: .main)

    /// Determines if a messaged had been marked as unread in the current session
    private var hasMarkedMessageAsUnread: Bool {
        channelController.isMarkedAsUnread
    }

    /// Determines whether first unread message has been seen
    private var hasSeenFirstUnreadMessage: Bool = false

    /// Determines whether last cell has been seen since the last time it was marked as read
    private var hasSeenLastMessage: Bool = false

    /// The id of the first unread message
    private var firstUnreadMessageId: MessageId?

    private var scrollsToBottomAfterLoadingFirstPage = false

    /// In case the given around message id is from a thread, we need to jump to the parent message and then the reply.
    internal var initialReplyId: MessageId?

    override open func setUp() {
        super.setUp()

        eventsController.delegate = self

        messageListVC.delegate = self
        messageListVC.dataSource = self
        messageListVC.client = client

        messageComposerVC.userSearchController = userSuggestionSearchController

        setChannelControllerToComposerIfNeeded(cid: channelController.cid)

        // If the given message id is a reply that is inside a thread, we need
        // to fetch the parent message, jump to the parent message and then open
        // the thread so that we can jump to the thread reply.
        // For this, we need to manipulate the original channel controller to contain
        // the parent message id instead of the reply id.
        if let initialMessageId = channelController.channelQuery.pagination?.parameter?.aroundMessageId,
           let message = channelController.dataStore.message(id: initialMessageId),
           let parentMessageId = getParentMessageId(forMessageInsideThread: message) {
            initialReplyId = initialMessageId
            channelController = makeChannelController(forParentMessageId: parentMessageId)
        }

        channelController.delegate = self
        channelController.synchronize { [weak self] error in
            self?.didFinishSynchronizing(with: error)
        }

        if channelController.channelQuery.pagination?.parameter == nil {
            // Load initial messages from cache if loading the first page
            messages = Array(channelController.messages)
        }

        // Handle pagination
        viewPaginationHandler.onNewTopPage = { [weak self] notifyElementsCount, completion in
            notifyElementsCount(self?.channelController.messages.count ?? 0)
            self?.loadPreviousMessages(completion: completion)
        }
        viewPaginationHandler.onNewBottomPage = { [weak self] notifyElementsCount, completion in
            notifyElementsCount(self?.channelController.messages.count ?? 0)
            self?.loadNextMessages(completion: completion)
        }

        messageListVC.audioPlayer = audioPlayer
        messageComposerVC.audioPlayer = audioPlayer

        if let queueAudioPlayer = audioPlayer as? StreamAudioQueuePlayer {
            queueAudioPlayer.dataSource = self
        }

        messageListVC.swipeToReplyGestureHandler.onReply = { [weak self] message in
            self?.messageComposerVC.content.quoteMessage(message)
        }

        updateScrollToBottomButtonCount()
    }

    private func setChannelControllerToComposerIfNeeded(cid: ChannelId?) {
        guard messageComposerVC.channelController == nil else { return }
        if channelController.createsChannelOnFirstMessage && !channelController.isChannelCreated {
            messageComposerVC.channelController = channelController
            return
        }
        guard let cid = cid else { return }
        messageComposerVC.channelController = client.channelController(for: cid)
    }

    override open func setUpLayout() {
        super.setUpLayout()

        view.backgroundColor = appearance.colorPalette.backgroundCoreApp

        addChildViewController(messageListVC, targetView: view)
        messageListVC.view.pin(anchors: [.top, .leading, .trailing], to: view.safeAreaLayoutGuide)

        addChildViewController(messageComposerVC, targetView: view)
        messageComposerVC.view.pin(anchors: [.leading, .trailing], to: view)
        messageComposerVC.view.topAnchor.pin(equalTo: messageListVC.view.bottomAnchor).isActive = true
        messageComposerBottomConstraint = messageComposerVC.view.bottomAnchor.pin(equalTo: view.bottomAnchor)
        messageComposerBottomConstraint?.isActive = true

        NSLayoutConstraint.activate([
            channelAvatarView.widthAnchor.pin(equalToConstant: channelAvatarSize.width),
            channelAvatarView.heightAnchor.pin(equalToConstant: channelAvatarSize.height)
        ])

        navigationItem.rightBarButtonItem = UIBarButtonItem(customView: channelAvatarView)
        channelAvatarView.content = (channelController.channel, client.currentUserId)

        if channelController.isChannelCreated, let cid = channelController.cid {
            headerView.channelController = client.channelController(for: cid)
        } else if channelController.createsChannelOnFirstMessage {
            headerView.channelController = channelController
            headerView.updateContent()
        }

        navigationItem.titleView = headerView
        navigationItem.largeTitleDisplayMode = .never
    }

    override open func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        keyboardHandler.start()

        if shouldMarkChannelRead {
            markRead()
        }
    }

    override open func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        if let draftMessage = channelController.channel?.draftMessage {
            messageComposerVC.content.draftMessage(draftMessage)
        }
    }

    override open func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)

        markReadThrottler.cancel()
        if shouldMarkChannelRead {
            markRead()
        }

        keyboardHandler.stop()

        resignFirstResponder()
    }

    /// Called when the syncing of the `channelController` is finished.
    /// - Parameter error: An `error` if the syncing failed; `nil` if it was successful.
    open func didFinishSynchronizing(with error: Error?) {
        if let error = error {
            log.error("Error when synchronizing ChannelController: \(error)")
        }
        setChannelControllerToComposerIfNeeded(cid: channelController.cid)
        messageComposerVC.updateContent()

        updateAllUnreadMessagesRelatedComponents()

        if let messageId = channelController.channelQuery.pagination?.parameter?.aroundMessageId {
            // Jump to a message when opening the channel.
            jumpToMessage(id: messageId, animated: components.shouldAnimateJumpToMessageWhenOpeningChannel)

            if let replyId = initialReplyId {
                // Jump to a parent message when opening the channel, and then to the reply.
                // The delay is necessary so that the animation does not happen to quickly.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    self.jumpToMessage(
                        id: replyId,
                        animated: self.components.shouldAnimateJumpToMessageWhenOpeningChannel
                    )
                }
            }
        } else if components.shouldJumpToUnreadWhenOpeningChannel {
            // Jump to the unread message.
            messageListVC.jumpToUnreadMessage(animated: components.shouldAnimateJumpToMessageWhenOpeningChannel)
        }
    }

    // MARK: - Actions

    /// Marks the channel read and updates the UI optimistically.
    public func markRead() {
        channelController.markRead()
        hasSeenLastMessage = false
        updateJumpToUnreadRelatedComponents()
        updateScrollToBottomButtonCount()
    }

    /// Jump to a given message.
    /// In case the message is already loaded, it directly goes to it.
    /// If not, it will load the messages around it and go to that page.
    ///
    /// This function is an high-level abstraction of `messageListVC.jumpToMessage(id:onHighlight:)`.
    ///
    /// - Parameters:
    ///   - id: The id of message which the message list should go to.
    ///   - animated: `true` if you want to animate the change in position; `false` if it should be immediate.
    ///   - shouldHighlight: Whether the message should be highlighted when jumping to it. By default it is highlighted.
    public func jumpToMessage(id: MessageId, animated: Bool = true, shouldHighlight: Bool = true) {
        if shouldHighlight {
            messageListVC.jumpToMessage(id: id, animated: animated) { [weak self] indexPath in
                self?.messageListVC.highlightCell(at: indexPath)
            }
            return
        }

        messageListVC.jumpToMessage(id: id, animated: animated)
    }

    // MARK: - Loading previous and next messages state handling.

    /// Called when the channel will load previous (older) messages.
    open func loadPreviousMessages(completion: @escaping @MainActor (Error?) -> Void) {
        channelController.loadPreviousMessages { [weak self] error in
            completion(error)
            self?.didFinishLoadingPreviousMessages(with: error)
        }
    }

    /// Called when the channel finished requesting previous (older) messages.
    /// Can be used to handle state changes or UI updates.
    open func didFinishLoadingPreviousMessages(with error: Error?) {
        // no-op, override to handle the completion of loading previous messages.
    }

    /// Called when the channel will load next (newer) messages.
    open func loadNextMessages(completion: @escaping @MainActor (Error?) -> Void) {
        channelController.loadNextMessages { [weak self] error in
            completion(error)
            self?.didFinishLoadingNextMessages(with: error)
        }
    }

    /// Called when the channel finished requesting next (newer) messages.
    open func didFinishLoadingNextMessages(with error: Error?) {
        // no-op, override to handle the completion of loading next messages.
    }

    // MARK: - ChatMessageListVCDataSource

    public var messages: [ChatMessage] = []

    public var isFirstPageLoaded: Bool {
        channelController.hasLoadedAllNextMessages
    }

    public var isLastPageLoaded: Bool {
        channelController.hasLoadedAllPreviousMessages
    }

    open func channel(for vc: ChatMessageListVC) -> ChatChannel? {
        channelController.channel
    }

    open func numberOfMessages(in vc: ChatMessageListVC) -> Int {
        messages.count
    }

    open func chatMessageListVC(_ vc: ChatMessageListVC, messageAt indexPath: IndexPath) -> ChatMessage? {
        messages[safe: indexPath.item]
    }

    open func chatMessageListVC(
        _ vc: ChatMessageListVC,
        messageLayoutOptionsAt indexPath: IndexPath
    ) -> ChatMessageLayoutOptions {
        guard let channel = channelController.channel else { return [] }

        return components.messageLayoutOptionsResolver.optionsForMessage(
            at: indexPath,
            in: channel,
            with: AnyRandomAccessCollection(messages),
            appearance: appearance
        )
    }

    public func chatMessageListVC(
        _ vc: ChatMessageListVC,
        shouldLoadPageAroundMessageId messageId: MessageId,
        _ completion: @escaping @MainActor (Error?) -> Void
    ) {
        if let message = channelController.dataStore.message(id: messageId),
           let parentMessageId = getParentMessageId(forMessageInsideThread: message) {
            let replyId = message.id
            messageListVC.showThread(messageId: parentMessageId, at: replyId)
            return
        }

        channelController.loadPageAroundMessageId(messageId) { [weak self] error in
            self?.updateJumpToUnreadRelatedComponents()
            completion(error)
        }
    }

    open func chatMessageListVCShouldLoadFirstPage(
        _ vc: ChatMessageListVC
    ) {
        scrollsToBottomAfterLoadingFirstPage = true
        channelController.loadFirstPage()
    }

    // MARK: - ChatMessageListVCDelegate

    open func chatMessageListVC(
        _ vc: ChatMessageListVC,
        willDisplayMessageAt indexPath: IndexPath
    ) {
        guard !hasSeenFirstUnreadMessage else { return }

        let message = chatMessageListVC(vc, messageAt: indexPath)
        if message?.id == firstUnreadMessageId {
            hasSeenFirstUnreadMessage = true
        }
    }

    open func chatMessageListVC(
        _ vc: ChatMessageListVC,
        didTapOnAction actionItem: ChatMessageActionItem,
        for message: ChatMessage
    ) {
        switch actionItem {
        case is EditActionItem:
            dismiss(animated: true) { [weak self] in
                self?.messageComposerVC.content.editMessage(message)
                self?.messageComposerVC.composerView.inputMessageView.textView.becomeFirstResponder()
            }
        case is InlineReplyActionItem:
            dismiss(animated: true) { [weak self] in
                self?.messageComposerVC.content.quoteMessage(message)
            }
        case is ThreadReplyActionItem:
            dismiss(animated: true) { [weak self] in
                self?.messageListVC.showThread(messageId: message.id)
            }
        case is MarkUnreadActionItem:
            dismiss(animated: true) { [weak self] in
                self?.channelController.markUnread(from: message.id) { result in
                    if case let .success(channel) = result {
                        self?.updateAllUnreadMessagesRelatedComponents(channel: channel, forceUpdateBanner: true)
                    }
                }
            }
        default:
            return
        }
    }

    public func chatMessageListShouldShowJumpToUnread(_ vc: ChatMessageListVC) -> Bool {
        // Hide while the user is at the bottom and we're about to mark the channel read,
        // so newly arrived messages don't flash the jump-to-unread button.
        !shouldMarkChannelRead
    }

    public func chatMessageListDidDiscardUnreadMessages(_ vc: ChatMessageListVC) {
        markRead()
    }

    open func chatMessageListVC(
        _ vc: ChatMessageListVC,
        scrollViewDidScroll scrollView: UIScrollView
    ) {
        if !hasSeenLastMessage && isLastMessageFullyVisible {
            hasSeenLastMessage = true
        }
        if shouldMarkChannelRead {
            markReadThrottler.execute { [weak self] in
                self?.markRead()
            }
        }
    }

    open func chatMessageListVC(
        _ vc: ChatMessageListVC,
        didTapOnMessageListView messageListView: ChatMessageListView,
        with gestureRecognizer: UITapGestureRecognizer
    ) {
        messageComposerVC.dismissSuggestions()
    }

    open func chatMessageListVC(
        _ vc: ChatMessageListVC,
        headerViewForMessage message: ChatMessage,
        at indexPath: IndexPath
    ) -> ChatMessageDecorationView? {
        let shouldShowDate = vc.shouldShowDateSeparator(forMessage: message, at: indexPath)
        let shouldShowUnreadMessages = components.isUnreadMessagesSeparatorEnabled && message.id == firstUnreadMessageId

        guard shouldShowDate || shouldShowUnreadMessages, let channel = channelController.channel else {
            return nil
        }

        let header = components.messageHeaderDecorationView.init()
        header.content = ChatChannelMessageHeaderDecoratorViewContent(
            message: message,
            channel: channel,
            dateFormatter: vc.dateSeparatorFormatter,
            shouldShowDate: shouldShowDate,
            shouldShowUnreadMessages: shouldShowUnreadMessages
        )
        return header
    }

    open func chatMessageListVC(
        _ vc: ChatMessageListVC,
        footerViewForMessage message: ChatMessage,
        at indexPath: IndexPath
    ) -> ChatMessageDecorationView? {
        nil
    }

    // MARK: - ChatChannelControllerDelegate

    open func channelController(
        _ channelController: ChatChannelController,
        didUpdateMessages changes: [ListChange<ChatMessage>]
    ) {
        messageListVC.setPreviousMessagesSnapshot(messages)
        messageListVC.setNewMessagesSnapshot(channelController.messages)
        messageListVC.updateMessages(with: changes) { [weak self] in
            guard let self = self else { return }

            if let unreadCount = channelController.channel?.unreadCount.messages, channelController.firstUnreadMessageId == nil && unreadCount == 0 {
                self.hasSeenFirstUnreadMessage = true
            }

            if self.shouldMarkChannelRead {
                // First request runs immediately via Throttler; later calls within
                // the interval are coalesced. Skip anchoring unread UI for messages
                // the user is already seeing at the bottom.
                self.markReadThrottler.execute { [weak self] in
                    self?.markRead()
                }
            } else {
                self.updateJumpToUnreadRelatedComponents()
                if !self.hasSeenFirstUnreadMessage {
                    self.updateUnreadMessagesBannerRelatedComponents()
                }
            }

            self.scrollToBottomAfterLoadingFirstPageIfNeeded()
        }
        viewPaginationHandler.updateElementsCount(with: channelController.messages.count)
    }

    open func channelController(
        _ channelController: ChatChannelController,
        didUpdateChannel channel: EntityChange<ChatChannel>
    ) {
        updateScrollToBottomButtonCount()

        if shouldMarkChannelRead {
            // Channel unread can update before the message list snapshot. Mark read
            // via the throttler (first request still runs immediately) and skip
            // anchoring the unread banner for in-view messages.
            markReadThrottler.execute { [weak self] in
                self?.markRead()
            }
        } else {
            updateJumpToUnreadRelatedComponents()
            updateUnreadMessagesBannerRelatedComponents()
        }

        if channelController.isChannelCreated, let cid = channelController.cid {
            if headerView.channelController == nil || headerView.channelController === channelController {
                headerView.channelController = client.channelController(for: cid)
                headerView.updateContent()
            }
            if messageComposerVC.channelController == nil || messageComposerVC.channelController === channelController {
                let composerController = client.channelController(for: cid)
                composerController.delegate = messageComposerVC
                messageComposerVC.channelController = composerController
                messageComposerVC.updateContent()
            }
        }

        channelAvatarView.content = (channelController.channel, client.currentUserId)
    }

    open func channelController(
        _ channelController: ChatChannelController,
        didChangeTypingUsers typingUsers: Set<TypingUser>
    ) {
        guard channelController.channel?.canSendTypingEvents == true else { return }

        let typingUsersWithoutCurrentUser = typingUsers
            .sorted { $0.user.id < $1.user.id }
            .filter { $0.user.id != self.client.currentUserId }

        if typingUsersWithoutCurrentUser.isEmpty {
            messageListVC.hideTypingIndicator()
        } else {
            messageListVC.showTypingIndicator(typingUsers: typingUsersWithoutCurrentUser)
        }
    }

    @available(*, deprecated, message: "Use `channelController(_:didChangeTypingUsers:)` with `Set<TypingUser>` instead.")
    open func channelController(
        _ channelController: ChatChannelController,
        didChangeTypingUsers typingUsers: Set<ChatUser>
    ) {}

    // MARK: - EventsControllerDelegate

    open func eventsController(_ controller: EventsController, didReceiveEvent event: Event) {
        if let newMessagePendingEvent = event as? NewMessagePendingEvent {
            let newMessage = newMessagePendingEvent.message
            if !isFirstPageLoaded && newMessage.isSentByCurrentUser && !newMessage.isPartOfThread {
                chatMessageListVCShouldLoadFirstPage(messageListVC)
            }
        }

        if let newMessageErrorEvent = event as? NewMessageErrorEvent {
            let messageId = newMessageErrorEvent.messageId
            let error = newMessageErrorEvent.error
            guard let message = channelController.dataStore.message(id: messageId) else {
                debugPrint("New Message Error: \(error) MessageId: \(messageId)")
                return
            }
            debugPrint("New Message Error: \(error) Message: \(message)")
        }

        if let draftUpdatedEvent = event as? DraftUpdatedEvent,
           let draft = channelController.channel?.draftMessage,
           draftUpdatedEvent.cid == channelController.cid, draftUpdatedEvent.draftMessage.threadId == nil {
            messageComposerVC.content.draftMessage(draft)
        }

        // The `ChatMessage` object has no data related to delivery info.
        // So the diffing won't notify of UI changes, so we need to manually refresh
        // the latest cell to update the double gray checkmark.
        if let event = event as? MessageDeliveredEvent, event.cid == channelController.cid, !messages.isEmpty {
            messageListVC.listView.reloadRows(at: [.init(item: 0, section: 0)], with: .none)
        }
        
        if let event = event as? NotificationMarkUnreadEvent, let channel = channelController.channel, event.cid == channelController.cid, !messages.isEmpty {
            updateAllUnreadMessagesRelatedComponents(channel: channel, forceUpdateBanner: true)
        }
    }

    // MARK: - AudioQueuePlayerDatasource

    open func audioQueuePlayerNextAssetURL(
        _ audioPlayer: AudioPlaying,
        currentAssetURL: URL?
    ) -> URL? {
        audioQueuePlayerNextItemProvider.findNextItem(
            in: messages,
            currentVoiceRecordingURL: currentAssetURL,
            lookUpScope: .subsequentMessagesFromUser
        )
    }
}

// MARK: - Helpers

private extension ChatChannelVC {
    /// Returns a parent message id if the given message is a reply inside a thread only.
    func getParentMessageId(forMessageInsideThread message: ChatMessage) -> MessageId? {
        guard message.isPartOfThread && !message.showReplyInChannel else {
            return nil
        }

        return message.parentMessageId
    }

    func scrollToBottomAfterLoadingFirstPageIfNeeded() {
        guard scrollsToBottomAfterLoadingFirstPage, isFirstPageLoaded else { return }
        scrollsToBottomAfterLoadingFirstPage = false
        messageListVC.scrollToBottom(animated: false)
        messageListVC.updateScrollToBottomButtonVisibility(animated: false)
    }

    func makeChannelController(forParentMessageId parentMessageId: MessageId) -> ChatChannelController {
        var newQuery = channelController.channelQuery
        let pageSize = newQuery.pagination?.pageSize ?? .messagesPageSize
        newQuery.pagination = MessagesPagination(pageSize: pageSize, parameter: .around(parentMessageId))
        return client.channelController(
            for: newQuery,
            channelListQuery: channelController.channelListQuery,
            messageOrdering: channelController.messageOrdering
        )
    }

    func updateAllUnreadMessagesRelatedComponents(channel: ChatChannel? = nil, forceUpdateBanner: Bool = false) {
        updateScrollToBottomButtonCount(channel: channel)
        updateJumpToUnreadRelatedComponents(channel: channel)
        updateUnreadMessagesBannerRelatedComponents(channel: channel, forceUpdate: forceUpdateBanner)
    }

    func updateScrollToBottomButtonCount(channel: ChatChannel? = nil) {
        let channelUnreadCount = (channel ?? channelController.channel)?.unreadCount ?? .noUnread
        messageListVC.scrollToBottomButton.content = channelUnreadCount
    }

    func updateJumpToUnreadRelatedComponents(channel: ChatChannel? = nil) {
        let firstUnreadMessageId = channel.flatMap { channelController.getFirstUnreadMessageId(for: $0) } ?? channelController.firstUnreadMessageId
        let lastReadMessageId = client.currentUserId.flatMap { channel?.lastReadMessageId(userId: $0) } ?? channelController.lastReadMessageId

        messageListVC.updateJumpToUnreadMessageId(
            firstUnreadMessageId,
            lastReadMessageId: lastReadMessageId
        )
        messageListVC.updateJumpToUnreadButtonVisibility()
    }

    /// Updates the anchor message id used to render the unread messages banner.
    ///
    /// Once anchored for the current channel screen session, the banner stays in place even if a
    /// subsequent `markRead()` call resets the channel's unread count in the background. It's only
    /// recalculated on the next channel open, or when `forceUpdate` is passed because the unread
    /// boundary genuinely moved (e.g. a new mark-as-unread action).
    func updateUnreadMessagesBannerRelatedComponents(channel: ChatChannel? = nil, forceUpdate: Bool = false) {
        guard forceUpdate || firstUnreadMessageId == nil else { return }
        if forceUpdate {
            hasSeenFirstUnreadMessage = false
        }
        let resolvedChannel = channel ?? channelController.channel
        let hasUnreadMessages = (resolvedChannel?.unreadCount.messages ?? 0) > 0
        let firstUnreadMessageId = hasUnreadMessages
            ? (channel.flatMap { channelController.getFirstUnreadMessageId(for: $0) } ?? channelController.firstUnreadMessageId)
            : nil
        self.firstUnreadMessageId = firstUnreadMessageId
        messageListVC.updateUnreadMessagesSeparator(at: firstUnreadMessageId)
    }
}
