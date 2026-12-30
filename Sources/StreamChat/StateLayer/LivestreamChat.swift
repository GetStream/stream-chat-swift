//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Combine
import Foundation

/// An object which represents a livestream ``ChatChannel`` and its state.
///
/// Unlike ``Chat``, ``LivestreamChat`` operates without local database persistence.
/// It manages channel state in memory and communicates directly with the API. It
/// is more performant for high-throughput livestream channels but has fewer
/// features than ``Chat``, like for example:
/// - Read updates are not tracked.
/// - Replies / threads are not exposed.
public class LivestreamChat: AppStateObserverDelegate, @unchecked Sendable {
    private let client: ChatClient
    private let channelUpdater: ChannelUpdater
    private let apiClient: APIClient
    private let typingEventsSender: TypingEventsSender
    private let appStateObserver: AppStateObserving
    private let handler: LivestreamChatHandling
    private var eventObserver: AnyCancellable?
    @MainActor private var stateBuilder: StateBuilder<LivestreamChatState>
    let watchState: ChannelWatchState

    init(
        channelQuery: ChannelQuery,
        client: ChatClient,
        environment: Environment = .init()
    ) {
        self.client = client
        watchState = ChannelWatchState(isWatching: channelQuery.options.contains(.watch))
        apiClient = client.apiClient
        appStateObserver = environment.appStateObserverBuilder()
        channelUpdater = environment.channelUpdaterBuilder(
            client.channelRepository,
            client.messageRepository,
            client.makeMessagesPaginationStateHandler(),
            client.databaseContainer,
            client.apiClient
        )
        typingEventsSender = environment.typingEventsSenderBuilder(
            client.databaseContainer,
            client.apiClient
        )
        handler = environment.handlerBuilder(
            channelQuery,
            client,
            client.makeMessagesPaginationStateHandler()
        )

        let handler = handler
        stateBuilder = StateBuilder { @MainActor in
            environment.livestreamChatStateBuilder(handler, client)
        }

        eventObserver = client.subscribe { [weak self] event in
            self?.didReceiveEvent(event)
        }
        appStateObserver.subscribe(self)

        if let cid = channelQuery.cid {
            client.eventNotificationCenter.registerManualEventHandling(for: cid)
        }
    }

    deinit {
        if let cid = handler.cid {
            client.eventNotificationCenter.unregisterManualEventHandling(for: cid)
        }
        appStateObserver.unsubscribe(self)
    }

    func didReceiveEvent(_ event: Event) {
        let shouldWatch = accessHandler { handler -> Bool in
            handler.didReceiveEvent(event)
            guard let added = event as? NotificationAddedToChannelEvent else { return false }
            return added.cid == handler.cid
        }
        if shouldWatch {
            Task { try? await self.watch() }
        }
    }

    // MARK: - Accessing the State

    /// An observable object representing the current state of the livestream channel.
    @MainActor public var state: LivestreamChatState { stateBuilder.state }

    // MARK: - Configuration

    /// A Boolean value that indicates whether to load initial messages from the cache.
    ///
    /// Only the initial page will be loaded from cache, to avoid an initial blank screen.
    public var loadInitialMessagesFromCache: Bool {
        get { accessHandler { $0.loadInitialMessagesFromCache } }
        set { accessHandler { $0.loadInitialMessagesFromCache = newValue } }
    }

    /// A boolean value indicating if the controller should count the number of skipped messages when in pause state.
    public var countSkippedMessagesWhenPaused: Bool {
        get { accessHandler { $0.countSkippedMessagesWhenPaused } }
        set { accessHandler { $0.countSkippedMessagesWhenPaused = newValue } }
    }

    /// Configuration for message limiting behaviour.
    ///
    /// Disabled by default. If enabled, older messages will be automatically
    /// discarded once the limit is reached. The
    /// ``MaxMessageLimitOptions/recommended`` configuration is a sensible starting
    /// point with 200 max messages and a 50 messages discard amount.
    ///
    /// - Note: When using this option together with ``loadOlderMessages(before:limit:)``,
    /// call ``pause()`` before loading older messages so the pagination is not capped.
    /// Call ``resume()`` afterwards to start collecting new messages again. Sending a
    /// new message resumes automatically.
    public var maxMessageLimitOptions: MaxMessageLimitOptions? {
        get { accessHandler { $0.maxMessageLimitOptions } }
        set { accessHandler { $0.maxMessageLimitOptions = newValue } }
    }

    // MARK: - Watching the Channel

    /// Fetches the most recent state from the server and updates the in-memory state.
    ///
    /// - Important: Resets ``LivestreamChatState/messages`` and ``LivestreamChatState/channel``.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func get() async throws {
        let channelQuery = accessHandler { handler -> ChannelQuery in
            handler.populateFromCacheIfEnabled()
            return handler.channelQuery
        }
        let stopGeneration = channelQuery.options.contains(.watch) ? watchState.beginWatching() : nil
        if let stopGeneration {
            await watchState.waitForInFlightStops()
            guard !watchState.wasSupersededByStop(stopGeneration: stopGeneration) else { return }
        }
        client.syncRepository.startTrackingLivestreamChat(self)
        try await updateChannelData(channelQuery: channelQuery)
        if let stopGeneration, watchState.wasSupersededByStop(stopGeneration: stopGeneration) {
            client.syncRepository.stopTrackingLivestreamChat(self)
            if watchState.beginCompensatingStopIfNeeded(after: stopGeneration), let cid = try? self.cid {
                defer { watchState.endStopping() }
                try? await channelUpdater.stopWatching(cid: cid)
            }
        }
    }

    /// Start watching the channel which enables server-side events.
    ///
    /// Watching queries the channel state and notifies the server to start sending events when anything in this channel changes.
    ///
    /// Please refer to [Watching a Channel](https://getstream.io/chat/docs/ios-swift/watch_channel/?language=swift) for additional information.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func watch() async throws {
        let cid = try self.cid
        let stopGeneration = watchState.beginWatching()
        await watchState.waitForInFlightStops()
        guard !watchState.wasSupersededByStop(stopGeneration: stopGeneration) else { return }
        client.syncRepository.startTrackingLivestreamChat(self)
        try await performWatch(cid: cid, stopGeneration: stopGeneration)
    }

    /// Stop watching the channel which disables server-side events.
    ///
    /// Please refer to [Watching a Channel](https://getstream.io/chat/docs/ios-swift/watch_channel/?language=swift) for additional information.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func stopWatching() async throws {
        let cid = try self.cid
        watchState.beginStopping()
        client.syncRepository.stopTrackingLivestreamChat(self)
        defer { watchState.endStopping() }
        try await channelUpdater.stopWatching(cid: cid)
    }

    func recoverWatch(in syncRepository: SyncRepository) async throws -> Bool {
        guard syncRepository.activeLivestreamChats.contains(self),
              let stopGeneration = watchState.currentWatchStopGeneration() else {
            return false
        }
        let cid = try self.cid
        await watchState.waitForInFlightStops()
        guard !watchState.wasSupersededByStop(stopGeneration: stopGeneration) else { return false }
        return try await performWatch(cid: cid, stopGeneration: stopGeneration)
    }

    @discardableResult
    private func performWatch(cid: ChannelId, stopGeneration: UInt64) async throws -> Bool {
        try await channelUpdater.startWatching(cid: cid, isInRecoveryMode: false)
        guard !watchState.wasSupersededByStop(stopGeneration: stopGeneration) else {
            client.syncRepository.stopTrackingLivestreamChat(self)
            if watchState.beginCompensatingStopIfNeeded(after: stopGeneration) {
                defer { watchState.endStopping() }
                try? await channelUpdater.stopWatching(cid: cid)
            }
            return false
        }
        return true
    }

    // MARK: - Message Pagination

    /// Loads older messages before the specified message into ``LivestreamChatState/messages``.
    ///
    /// - Parameters:
    ///   - messageId: The message id of the message from which older messages are loaded. If nil, the id of the oldest loaded message is used.
    ///   - limit: The limit for the page size. The default limit is 25.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func loadOlderMessages(before messageId: MessageId? = nil, limit: Int? = nil) async throws {
        let query = try accessHandler { handler -> ChannelQuery? in
            guard !handler.hasLoadedAllPreviousMessages, !handler.isLoadingPreviousMessages else { return nil }

            let resolvedMessageId = messageId
                ?? handler.oldestFetchedMessageId
                ?? handler.messages.last?.id

            guard let resolvedMessageId else { throw ClientError.ChannelEmptyMessages() }

            let pageSize = limit ?? handler.channelQuery.pagination?.pageSize ?? .messagesPageSize
            var query = handler.channelQuery
            query.pagination = MessagesPagination(pageSize: pageSize, parameter: .lessThan(resolvedMessageId))
            return query
        }
        guard let query else { return }
        try await updateChannelData(channelQuery: query)
    }

    /// Loads newer messages after the specified message into ``LivestreamChatState/messages``.
    ///
    /// - Parameters:
    ///   - messageId: The message id of the message from which newer messages are loaded. If nil, the id of the newest loaded message is used.
    ///   - limit: The limit for the page size. The default limit is 25.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func loadNewerMessages(after messageId: MessageId? = nil, limit: Int? = nil) async throws {
        let query = try accessHandler { handler -> ChannelQuery? in
            guard !handler.hasLoadedAllNextMessages, !handler.isLoadingNextMessages else { return nil }

            let resolvedMessageId = messageId
                ?? handler.newestFetchedMessageId
                ?? handler.messages.first?.id

            guard let resolvedMessageId else { throw ClientError.ChannelEmptyMessages() }

            let pageSize = limit ?? handler.channelQuery.pagination?.pageSize ?? .messagesPageSize
            var query = handler.channelQuery
            query.pagination = MessagesPagination(pageSize: pageSize, parameter: .greaterThan(resolvedMessageId))
            return query
        }
        guard let query else { return }
        try await updateChannelData(channelQuery: query)
    }

    /// Loads messages around the given message id into ``LivestreamChatState/messages``.
    ///
    /// Useful for jumping to a message which hasn't been loaded yet.
    ///
    /// - Important: Jumping to a message resets ``LivestreamChatState/messages``.
    ///
    /// - Parameters:
    ///   - messageId: The message id of the middle message in the loaded list of messages.
    ///   - limit: The number of messages to load in total, including the message to jump to. The default limit is 25.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func loadMessages(around messageId: MessageId, limit: Int? = nil) async throws {
        let query = accessHandler { handler -> ChannelQuery? in
            guard !handler.isLoadingMiddleMessages else { return nil }
            let pageSize = limit ?? handler.channelQuery.pagination?.pageSize ?? .messagesPageSize
            var query = handler.channelQuery
            query.pagination = MessagesPagination(pageSize: pageSize, parameter: .around(messageId))
            return query
        }
        guard let query else { return }
        try await updateChannelData(channelQuery: query)
    }

    /// Cleans the current state and loads the first page again.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func loadFirstPage() async throws {
        let query = accessHandler { handler -> ChannelQuery in
            var query = handler.channelQuery
            query.pagination = MessagesPagination(
                pageSize: handler.channelQuery.pagination?.pageSize ?? .messagesPageSize,
                parameter: nil
            )
            return query
        }
        try await updateChannelData(channelQuery: query)
    }

    // MARK: - Pause / Resume

    /// Pauses the collecting of new messages.
    ///
    /// When paused, new messages from other users will not be added to ``LivestreamChatState/messages``.
    public func pause() {
        accessHandler { $0.pause() }
    }

    /// Resumes the collecting of new messages.
    ///
    /// This will load the first page, resetting ``LivestreamChatState/messages`` to the
    /// latest messages. After resuming, new messages will be added to
    /// ``LivestreamChatState/messages`` again.
    ///
    /// - Throws: An error while communicating with the Stream API.
    @MainActor public func resume() async throws {
        let shouldResume = accessHandler { handler -> Bool in
            guard handler.isPaused else { return false }
            handler.resetSkippedMessagesCountIfNeeded()
            return true
        }
        guard shouldResume, !state.isResuming else { return }

        state.isResuming = true
        defer { state.isResuming = false }
        defer { accessHandler { $0.resume() } }
        try await loadFirstPage()
    }

    // MARK: - Sending Messages

    /// Sends a message to the channel.
    ///
    /// The send message method returns once the network request has been
    /// scheduled. The local message is added to ``LivestreamChatState/messages``
    /// optimistically while the request is in flight.
    ///
    /// - Parameters:
    ///   - text: Text of the message.
    ///   - attachments: An array of the attachments for the message.
    ///   - quotedMessageId: The id of the quoted message.
    ///   - mentions: An array of mentioned user ids.
    ///   - pinning: If pinning configuration is set, the message is pinned to the channel.
    ///   - silent: If true, the message doesn't increase the unread messages count and mark a channel as unread.
    ///   - skipPushNotification: If true, skips sending push notification to channel members.
    ///   - skipEnrichURL: If true, the url preview won't be attached to the message.
    ///   - restrictedVisibility: The list of user ids that should be able to see the message.
    ///   - extraData: Additional extra data of the message object.
    ///   - messageId: A custom id for the sent message. By default, it is automatically generated by Stream.
    ///
    /// - Throws: An error while sending a message to the Stream API.
    /// - Returns: The id of the message that was sent.
    @discardableResult
    public func sendMessage(
        with text: String,
        attachments: [AnyAttachmentPayload] = [],
        quote quotedMessageId: MessageId? = nil,
        mentions: [UserId] = [],
        mentionedHere: Bool = false,
        mentionedChannel: Bool = false,
        mentionedGroupIds: [String] = [],
        mentionedRoles: [String] = [],
        pinning: MessagePinning? = nil,
        silent: Bool = false,
        skipPushNotification: Bool = false,
        skipEnrichURL: Bool = false,
        restrictedVisibility: [UserId] = [],
        extraData: [String: RawJSON] = [:],
        messageId: MessageId? = nil
    ) async throws -> MessageId {
        let cid = try self.cid

        var transformableInfo = NewMessageTransformableInfo(
            text: text,
            attachments: attachments,
            extraData: extraData
        )
        if let transformer = client.config.modelsTransformer {
            transformableInfo = transformer.transform(newMessageInfo: transformableInfo)
        }

        let localMessage = try await channelUpdater.createNewMessage(
            in: cid,
            messageId: messageId,
            text: transformableInfo.text,
            pinning: pinning,
            isSilent: silent,
            isSystem: false,
            command: nil,
            arguments: nil,
            attachments: transformableInfo.attachments,
            mentionedUserIds: mentions,
            mentionedHere: mentionedHere,
            mentionedChannel: mentionedChannel,
            mentionedGroupIds: mentionedGroupIds,
            mentionedRoles: mentionedRoles,
            quotedMessageId: quotedMessageId,
            skipPush: skipPushNotification,
            skipEnrichUrl: skipEnrichURL,
            restrictedVisibility: restrictedVisibility,
            extraData: transformableInfo.extraData
        )
        client.eventNotificationCenter.process(
            NewMessagePendingEvent(message: localMessage, cid: cid)
        )
        return localMessage.id
    }

    // MARK: - Message Actions

    /// Deletes the specified message.
    ///
    /// - Parameters:
    ///   - messageId: The id of the message to delete.
    ///   - hard: True, if the message should be permanently deleted. The default value is false.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func deleteMessage(_ messageId: MessageId, hard: Bool = false) async throws {
        try await apiClient.request(endpoint: .deleteMessage(id: messageId, hard: hard, deleteForMe: nil))
    }

    /// Flags the specified message and forwards it for moderation.
    ///
    /// - Parameters:
    ///   - messageId: The id of the message to flag.
    ///   - reason: A reason why the message was flagged.
    ///   - extraData: Additional data associated with the flag request.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func flagMessage(
        _ messageId: MessageId,
        reason: String? = nil,
        extraData: [String: RawJSON]? = nil
    ) async throws {
        try await apiClient.request(
            endpoint: .flag(flagRequest: .init(messageId: messageId, reason: reason, custom: extraData))
        )
    }

    /// Removes the flag from the specified message.
    ///
    /// - Parameter messageId: The id of the message to be unflagged.
    @available(*, deprecated, message: "Unflagging a message is not supported")
    public func unflagMessage(_ messageId: MessageId) async throws {}

    // MARK: - Message Reactions

    /// Adds a reaction to the specified message.
    ///
    /// - Parameters:
    ///   - messageId: The id of the message to send the reaction.
    ///   - type: The type that describes a message reaction.
    ///   - score: The score of the reaction for cumulative reactions.
    ///   - enforceUnique: If `true`, the added reaction will replace all reactions the user has on this message.
    ///   - skipPush: If set to `true`, skips sending push notification when reacting a message.
    ///   - pushEmojiCode: The emoji code for the reaction when a push notification is received.
    ///   - extraData: The reaction's extra data.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func sendReaction(
        to messageId: MessageId,
        with type: MessageReactionType,
        score: Int = 1,
        enforceUnique: Bool = false,
        skipPush: Bool = false,
        pushEmojiCode: String? = nil,
        extraData: [String: RawJSON] = [:]
    ) async throws {
        try await apiClient.request(
            endpoint: .sendReaction(
                id: messageId,
                sendReactionRequest: SendReactionRequest(
                    enforceUnique: enforceUnique,
                    extraData: extraData,
                    pushEmojiCode: pushEmojiCode,
                    score: score,
                    skipPush: skipPush,
                    type: type
                )
            )
        )
    }

    /// Removes a reaction with a specified type from a message.
    ///
    /// - Parameters:
    ///   - messageId: The id of the message to remove the reaction from.
    ///   - type: The reaction type to remove.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func deleteReaction(from messageId: MessageId, with type: MessageReactionType) async throws {
        try await apiClient.request(endpoint: .deleteReaction(id: messageId, type: type.rawValue))
    }

    /// Loads reactions for the specified message.
    ///
    /// - Parameters:
    ///   - messageId: The id of the message to load reactions for.
    ///   - limit: The number of reactions to load. Default is 25.
    ///   - offset: The starting position of the desired range to be fetched. Default is 0.
    ///
    /// - Throws: An error while communicating with the Stream API.
    /// - Returns: An array of reactions for the specified message.
    public func loadReactions(
        for messageId: MessageId,
        limit: Int = 25,
        offset: Int = 0
    ) async throws -> [ChatMessageReaction] {
        let payload: MessageReactionsPayload = try await apiClient.request(
            endpoint: .getReactions(id: messageId, limit: limit, offset: offset)
        )
        return payload.reactions.compactMap { $0.asModel(messageId: messageId) }
    }

    // MARK: - Message Pinning

    /// Pins the message to the channel.
    ///
    /// - Parameter messageId: The id of the message to be pinned.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func pinMessage(_ messageId: MessageId) async throws {
        try await apiClient.request(
            endpoint: .updateMessagePartial(
                id: messageId,
                updateMessagePartialRequest: UpdateMessagePartialRequest(set: ["pinned": .bool(true)])
            )
        )
    }

    /// Removes the message from the channel's pinned messages.
    ///
    /// - Parameter messageId: The id of the message to be unpinned.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func unpinMessage(_ messageId: MessageId) async throws {
        try await apiClient.request(
            endpoint: .updateMessagePartial(
                id: messageId,
                updateMessagePartialRequest: UpdateMessagePartialRequest(set: ["pinned": .bool(false)])
            )
        )
    }

    /// Loads the pinned messages of the current channel.
    ///
    /// - Parameters:
    ///   - pageSize: The number of pinned messages to load. Default is 25.
    ///   - sorting: The sorting options. By default, results are sorted descending by `pinned_at` field.
    ///   - pagination: The pagination parameter. If `nil`, the most recently pinned messages are fetched.
    ///
    /// - Throws: An error while communicating with the Stream API.
    /// - Returns: The list of pinned messages.
    public func loadPinnedMessages(
        pageSize: Int = .messagesPageSize,
        sorting: [Sorting<PinnedMessagesSortingKey>] = [],
        pagination: PinnedMessagesPagination? = nil
    ) async throws -> [ChatMessage] {
        let cid = try self.cid
        let query = PinnedMessagesQuery(
            pageSize: pageSize,
            sorting: sorting,
            pagination: pagination
        )
        return try await channelUpdater.loadPinnedMessages(in: cid, query: query)
    }

    // MARK: - Slow Mode

    /// Enables slow mode which limits how often members can post new messages to the channel.
    ///
    /// - Parameter cooldownDuration: The time interval in seconds.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func enableSlowMode(cooldownDuration: Int) async throws {
        let cid = try self.cid
        try await channelUpdater.enableSlowMode(cid: cid, cooldownDuration: cooldownDuration)
    }

    /// Disables slow mode for the channel.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func disableSlowMode() async throws {
        let cid = try self.cid
        try await channelUpdater.enableSlowMode(cid: cid, cooldownDuration: 0)
    }

    // MARK: - Freezing the Channel

    /// Freezes the channel.
    ///
    /// Freezing a channel will disallow sending new messages and sending / deleting reactions.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func freeze() async throws {
        let cid = try self.cid
        try await channelUpdater.freezeChannel(true, cid: cid)
    }

    /// Removes the frozen channel restriction.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func unfreeze() async throws {
        let cid = try self.cid
        try await channelUpdater.freezeChannel(false, cid: cid)
    }

    // MARK: - Typing Indicator

    /// Sends a `typing.start` event in this channel to the server.
    ///
    /// Keystroke events are throttled and `stopTyping(parentMessageId:)` is automatically called after a couple of seconds from the last keystroke event.
    ///
    /// - Parameter parentMessageId: A message id of the message in a thread the user is replying to.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func keystroke(parentMessageId: MessageId? = nil) async throws {
        let cid = try self.cid
        guard accessHandler({ $0.channel?.canSendTypingEvents ?? false }) else { return }
        try await typingEventsSender.keystroke(in: cid, parentMessageId: parentMessageId)
    }

    /// Sends a `typing.stop` event in this channel to the server.
    ///
    /// - Parameter parentMessageId: A message id of the message in a thread the user is replying to.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func stopTyping(parentMessageId: MessageId? = nil) async throws {
        let cid = try self.cid
        guard accessHandler({ $0.channel?.canSendTypingEvents ?? false }) else { return }
        try await typingEventsSender.stopTyping(in: cid, parentMessageId: parentMessageId)
    }

    // MARK: - AppStateObserverDelegate

    public func applicationDidReceiveMemoryWarning() {
        Task { try? await loadFirstPage() }
    }

    public func applicationDidMoveToForeground() {
        if client.connectionStatus != .connected {
            Task { try? await loadFirstPage() }
        }
    }

    // MARK: - Private

    private func updateChannelData(channelQuery: ChannelQuery) async throws {
        accessHandler { $0.beginPagination(for: channelQuery) }
        do {
            let payload = try await channelUpdater.update(channelQuery: channelQuery)
            accessHandler { $0.handleChannelPayload(payload, channelQuery: channelQuery) }
        } catch {
            accessHandler { $0.handlePaginationFailure(channelQuery: channelQuery, error: error) }
            throw error
        }
    }

    /// Synchronously runs ``action`` on the main thread with the underlying
    /// ``LivestreamChatHandling`` instance.
    ///
    /// This is the only entry point through which ``LivestreamChat`` touches
    /// the handler. By funnelling all reads, writes and event dispatch
    /// through the main thread, the handler's mutable state never has to
    /// contend with concurrent access from background callers of the async
    /// API.
    @discardableResult
    private func accessHandler<T: Sendable>(
        _ action: @MainActor @Sendable (LivestreamChatHandling) throws -> T
    ) rethrows -> T {
        try StreamConcurrency.onMain {
            try action(self.handler)
        }
    }
}

// MARK: - Internal

extension LivestreamChat {
    var cid: ChannelId {
        get throws {
            guard let cid = accessHandler({ $0.cid }) else { throw ClientError.ChannelNotCreatedYet() }
            return cid
        }
    }
}

// MARK: - Environment

extension LivestreamChat {
    struct Environment: Sendable {
        var livestreamChatStateBuilder: @Sendable @MainActor (
            _ handler: LivestreamChatHandling,
            _ client: ChatClient
        ) -> LivestreamChatState = { @MainActor in
            LivestreamChatState(handler: $0, client: $1)
        }

        var channelUpdaterBuilder: @Sendable (
            _ channelRepository: ChannelRepository,
            _ messageRepository: MessageRepository,
            _ paginationStateHandler: MessagesPaginationStateHandling,
            _ database: DatabaseContainer,
            _ apiClient: APIClient
        ) -> ChannelUpdater = {
            ChannelUpdater(
                channelRepository: $0,
                messageRepository: $1,
                paginationStateHandler: $2,
                database: $3,
                apiClient: $4
            )
        }

        var typingEventsSenderBuilder: @Sendable (
            _ database: DatabaseContainer,
            _ apiClient: APIClient
        ) -> TypingEventsSender = { TypingEventsSender(database: $0, apiClient: $1) }

        var handlerBuilder: @Sendable (
            _ channelQuery: ChannelQuery,
            _ client: ChatClient,
            _ paginationStateHandler: MessagesPaginationStateHandling
        ) -> LivestreamChatHandling = {
            LivestreamChatHandler(
                channelQuery: $0,
                client: $1,
                paginationStateHandler: $2
            )
        }

        var appStateObserverBuilder: @Sendable () -> AppStateObserving = {
            StreamAppStateObserver()
        }
    }
}
