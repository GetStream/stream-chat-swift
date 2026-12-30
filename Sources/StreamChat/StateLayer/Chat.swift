//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Combine
import Foundation

/// An object which represents a `ChatChannel`.
public class Chat: @unchecked Sendable {
    private let channelUpdater: ChannelUpdater
    private let client: ChatClient
    private let databaseContainer: DatabaseContainer
    private let eventNotificationCenter: EventNotificationCenter
    private let eventSender: EventSender
    private let memberUpdater: ChannelMemberUpdater
    private let messageUpdater: MessageUpdater
    private let scheduledMessagesRepository: ScheduledMessagesRepository
    @MainActor private var stateBuilder: StateBuilder<ChatState>
    private let typingEventsSender: TypingEventsSender
    let watchState: ChannelWatchState
    
    init(
        channelQuery: ChannelQuery,
        messageOrdering: MessageOrdering = .topToBottom,
        memberSorting: [Sorting<ChannelMemberListSortingKey>],
        client: ChatClient,
        environment: Environment = .init()
    ) {
        self.client = client
        watchState = ChannelWatchState(isWatching: channelQuery.options.contains(.watch))
        eventNotificationCenter = client.eventNotificationCenter
        databaseContainer = client.databaseContainer
        channelUpdater = environment.channelUpdaterBuilder(
            client.channelRepository,
            client.messageRepository,
            client.makeMessagesPaginationStateHandler(),
            client.databaseContainer,
            client.apiClient
        )
        memberUpdater = environment.memberUpdaterBuilder(
            client.databaseContainer,
            client.apiClient
        )
        eventSender = environment.eventSenderBuilder(
            client.databaseContainer,
            client.apiClient
        )
        messageUpdater = environment.messageUpdaterBuilder(
            client.config.isLocalStorageEnabled,
            client.messageRepository,
            client.databaseContainer,
            client.apiClient
        )
        scheduledMessagesRepository = environment.scheduledMessagesRepositoryBuilder(
            client.databaseContainer,
            client.apiClient
        )
        typingEventsSender = environment.typingEventsSenderBuilder(
            client.databaseContainer,
            client.apiClient
        )
        stateBuilder = StateBuilder { [channelUpdater] in
            environment.chatStateBuilder(
                channelQuery,
                messageOrdering,
                memberSorting,
                channelUpdater,
                client,
                environment
            )
        }
    }
    
    // MARK: - Accessing the State
    
    /// An observable object representing the current state of the channel.
    @MainActor public var state: ChatState { stateBuilder.state }
    
    /// Fetches the most recent state from the server and updates the local store.
    ///
    /// - Important: Resets ``ChatState/messages``, ``ChatState/members``, and ``ChatState/watchers`` in ``ChatState``.
    ///
    /// - Note: When watching is enabled for the channel, then channel updates are delivered
    ///  through web-socket events and there is no need to call ``get(watch:)`` for fetching
    ///  the latest state multiple times during the app's lifetime.
    ///
    /// - Parameter watch: True, if server-side events should be enabled in addition
    /// to fetching state from the server. See ``watch()`` for more information
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func get(watch: Bool) async throws {
        let stopGeneration: UInt64? = watch ? watchState.beginWatching() : nil
        if let stopGeneration {
            await watchState.waitForInFlightStops()
            guard !watchState.wasSupersededByStop(stopGeneration: stopGeneration) else { return }
        }
        let query = await state.channelQuery.withOptions(forWatching: watch)
        let payload = try await channelUpdater.update(
            channelQuery: query,
            memberSorting: state.memberSorting
        )
        if let stopGeneration {
            let applied = await MainActor.run { () -> Bool in
                guard !watchState.wasSupersededByStop(stopGeneration: stopGeneration) else {
                    if query.cid != payload.channel.cid {
                        state.setChannelId(payload.channel.cid)
                    }
                    return false
                }
                state.setChannelQuery(query)
                client.syncRepository.startTrackingChat(self)
                if query.cid != payload.channel.cid {
                    state.setChannelId(payload.channel.cid)
                }
                return true
            }
            if !applied {
                if watchState.beginCompensatingStopIfNeeded(after: stopGeneration) {
                    defer { watchState.endStopping() }
                    try? await channelUpdater.stopWatching(cid: payload.channel.cid)
                }
            }
            return
        }
        // Store the watch state
        await state.setChannelQuery(query)

        client.syncRepository.startTrackingChat(self)
        // cid is retrieved from the server when we are creating new channels or there is no local state present
        guard query.cid != payload.channel.cid else { return }
        await state.setChannelId(payload.channel.cid)
    }
    
    /// Start watching the channel which enables server-side events.
    ///
    /// Watching queries the channel state and returns members, watchers and messages, and notifies the server to start sending events when anything in this channel changes.
    ///
    /// Please refer to [Watching a Channel](https://getstream.io/chat/docs/ios-swift/watch_channel/?language=swift) for additional information.
    ///
    /// - Note: Creating an instance of `Chat` starts watching the channel automatically.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func watch() async throws {
        let cid = try await self.cid
        let stopGeneration = watchState.beginWatching()
        await watchState.waitForInFlightStops()
        guard !watchState.wasSupersededByStop(stopGeneration: stopGeneration) else { return }
        let includeScheduledMessages = await state.channelQuery.includeScheduledMessages
        try await performWatch(
            cid: cid,
            includeScheduledMessages: includeScheduledMessages,
            stopGeneration: stopGeneration
        )
    }
    
    /// Stop watching the channel which disables server-side events.
    ///
    /// Please refer to [Watching a Channel](https://getstream.io/chat/docs/ios-swift/watch_channel/?language=swift) for additional information.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func stopWatching() async throws {
        let cid: ChannelId = try await MainActor.run {
            let cid = try self.cid
            watchState.beginStopping()
            state.setChannelQuery(state.channelQuery.withOptions(forWatching: false))
            client.syncRepository.stopTrackingChat(self)
            return cid
        }
        defer { watchState.endStopping() }
        try await channelUpdater.stopWatching(cid: cid)
    }

    func recoverWatch(in syncRepository: SyncRepository) async throws -> Bool {
        let context: (cid: ChannelId, stopGeneration: UInt64, includeScheduledMessages: Bool)? = await MainActor.run {
            guard syncRepository.activeChats.contains(self),
                  state.channelQuery.options.contains(.watch),
                  let stopGeneration = watchState.currentWatchStopGeneration(),
                  let cid = try? self.cid else {
                return nil
            }
            return (cid, stopGeneration, state.channelQuery.includeScheduledMessages)
        }
        guard let context else { return false }
        await watchState.waitForInFlightStops()
        guard !watchState.wasSupersededByStop(stopGeneration: context.stopGeneration) else { return false }
        return try await performWatch(
            cid: context.cid,
            includeScheduledMessages: context.includeScheduledMessages,
            stopGeneration: context.stopGeneration
        )
    }

    @discardableResult
    private func performWatch(
        cid: ChannelId,
        includeScheduledMessages: Bool,
        stopGeneration: UInt64
    ) async throws -> Bool {
        try await channelUpdater.startWatching(
            cid: cid,
            includeScheduledMessages: includeScheduledMessages,
            isInRecoveryMode: false
        )
        let applied = await MainActor.run { () -> Bool in
            guard !watchState.wasSupersededByStop(stopGeneration: stopGeneration) else {
                return false
            }
            state.setChannelQuery(state.channelQuery.withOptions(forWatching: true))
            client.syncRepository.startTrackingChat(self)
            return true
        }
        guard applied else {
            if watchState.beginCompensatingStopIfNeeded(after: stopGeneration) {
                defer { watchState.endStopping() }
                try? await channelUpdater.stopWatching(cid: cid)
            }
            return false
        }
        return true
    }
    
    // MARK: - Archiving the Channel
    
    /// Archives the channel with the specified scope.
    ///
    /// - Important: Only archiving the channel for me is supported.
    /// - SeeAlso: You can retrieve the list of archived channels with ``FilterKey/archived`` filter.
    ///
    /// - Parameter scope: The scope of the archiving action. The default scope is archived only for me.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func archive(scope: ChannelArchivingScope = .me) async throws {
        switch scope {
        case .me:
            guard let currentUserId = client.authenticationRepository.currentUserId else { throw ClientError.CurrentUserDoesNotExist() }
            try await memberUpdater.archiveMemberChannel(true, userId: currentUserId, cid: cid)
        }
    }
    
    /// Unarchives the channel with the specified scope.
    ///
    /// - Parameter scope: The scope of the unarchiving action. The default scope is unarchived only for me.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func unarchive(scope: ChannelArchivingScope = .me) async throws {
        switch scope {
        case .me:
            guard let currentUserId = client.authenticationRepository.currentUserId else { throw ClientError.CurrentUserDoesNotExist() }
            try await memberUpdater.archiveMemberChannel(false, userId: currentUserId, cid: cid)
        }
    }
    
    // MARK: - Deleting the Channel
    
    /// Deletes the channel.
    ///
    /// This marks the channel as deleted and hides all the messages.
    ///
    /// - Note: If you recreate this channel, it will show up empty. Recovering old messages is not supported.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func delete() async throws {
        try await channelUpdater.deleteChannel(cid: cid)
    }
    
    // MARK: - Disabling/Freezing the Channel
    
    /// Freezes the channel which disallows sending new messages and adding or deleting reactions.
    ///
    /// Sending a message to a frozen channel will result in a error. Sending and deleting
    /// reactions to frozen channels will result in a 403 (Not Allowed) error. User roles
    /// with the `UseFrozenChannel` permission are still able to use frozen channels as if they
    /// weren't frozen. By default no user role has the `UseFrozenChannel` permission.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func freeze() async throws {
        try await channelUpdater.freezeChannel(true, cid: cid)
    }
    
    /// Removes the frozen channel restriction and enables sending new messages and adding or deleting reactions.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func unfreeze() async throws {
        try await channelUpdater.freezeChannel(false, cid: cid)
    }
    
    // MARK: - Invites
    
    /// Accepts a pending invite and adds the current user as a member to the channel.
    ///
    /// - Note: Unread counts are not incremented for the channel for which the user is a member of but has a pending invite.
    /// - Note: Pending invites can be queried by setting the ``Filter`` to `.equal("invite", to: "pending")`.
    ///
    /// - Parameter systemMessage: A system message to be added after accepting the invite.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func acceptInvite(with systemMessage: String? = nil) async throws {
        try await channelUpdater.acceptInvite(cid: cid, message: systemMessage)
    }
    
    /// Invite users to the channel.
    ///
    /// Upon invitation, the invited user will receive a notification that they were invited to the this channel.
    ///
    /// - Parameter members: An array of user ids that will be invited to the channel.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func inviteMembers(_ members: [UserId]) async throws {
        try await channelUpdater.inviteMembers(cid: cid, userIds: Set(members))
    }
    
    /// Rejects a pending invite and does not add the current user as a member of the channel.
    ///
    /// - Note: Pending invites can be queried by setting the ``Filter`` to `.equal("invite", to: "pending")`.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func rejectInvite() async throws {
        try await channelUpdater.rejectInvite(cid: cid)
    }
    
    // MARK: - Members

    /// Adds given users as members.
    ///
    /// - Note: You can only add up to 100 members at once.
    ///
    /// - Parameters:
    ///   - members: An array of member data that will be added to the channel.
    ///   - systemMessage: A system message to be added after adding members.
    ///   - hideHistory: If true, the previous history is available for added members, otherwise they do not see the history. The default value is false.
    ///   - hideHistoryBefore: Hide the history of the channel before this date. If both `hideHistoryBefore` and `hideHistory` are set, `hideHistoryBefore` takes precedence.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func addMembers(
        _ members: [MemberInfo],
        systemMessage: String? = nil,
        hideHistory: Bool = false,
        hideHistoryBefore: Date? = nil
    ) async throws {
        try await addMembers(
            members,
            systemMessage: systemMessage.map { SystemMessage(text: $0) },
            hideHistory: hideHistory,
            hideHistoryBefore: hideHistoryBefore
        )
    }

    /// Adds given users as members.
    ///
    /// - Note: You can only add up to 100 members at once.
    ///
    /// - Parameters:
    ///   - members: An array of member data that will be added to the channel.
    ///   - systemMessage: A system message to be added after adding members, supporting extra data.
    ///   - hideHistory: If true, the previous history is available for added members, otherwise they do not see the history. The default value is false.
    ///   - hideHistoryBefore: Hide the history of the channel before this date. If both `hideHistoryBefore` and `hideHistory` are set, `hideHistoryBefore` takes precedence.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func addMembers(
        _ members: [MemberInfo],
        systemMessage: SystemMessage?,
        hideHistory: Bool = false,
        hideHistoryBefore: Date? = nil
    ) async throws {
        try await channelUpdater.addMembers(
            cid: cid,
            members: members,
            systemMessage: systemMessage,
            hideHistory: hideHistory,
            hideHistoryBefore: hideHistoryBefore
        )
    }

    /// Adds given users as members.
    ///
    /// - Note: You can only add up to 100 members at once.
    ///
    /// - Parameters:
    ///   - members: An array of user ids that will be added to the channel.
    ///   - systemMessage: A system message to be added after adding members.
    ///   - hideHistory: If true, the previous history is available for added members, otherwise they do not see the history. The default value is false.
    ///   - hideHistoryBefore: Hide the history of the channel before this date. If both `hideHistoryBefore` and `hideHistory` are set, `hideHistoryBefore` takes precedence.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func addMembers(
        _ members: [UserId],
        systemMessage: String? = nil,
        hideHistory: Bool = false,
        hideHistoryBefore: Date? = nil
    ) async throws {
        try await addMembers(
            members.map { .init(userId: $0, extraData: nil) },
            systemMessage: systemMessage.map { SystemMessage(text: $0) },
            hideHistory: hideHistory,
            hideHistoryBefore: hideHistoryBefore
        )
    }

    /// Adds given users as members.
    ///
    /// - Note: You can only add up to 100 members at once.
    ///
    /// - Parameters:
    ///   - members: An array of user ids that will be added to the channel.
    ///   - systemMessage: A system message to be added after adding members, supporting extra data.
    ///   - hideHistory: If true, the previous history is available for added members, otherwise they do not see the history. The default value is false.
    ///   - hideHistoryBefore: Hide the history of the channel before this date. If both `hideHistoryBefore` and `hideHistory` are set, `hideHistoryBefore` takes precedence.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func addMembers(
        _ members: [UserId],
        systemMessage: SystemMessage?,
        hideHistory: Bool = false,
        hideHistoryBefore: Date? = nil
    ) async throws {
        try await addMembers(
            members.map { .init(userId: $0, extraData: nil) },
            systemMessage: systemMessage,
            hideHistory: hideHistory,
            hideHistoryBefore: hideHistoryBefore
        )
    }
    
    /// Removes given users from the channel.
    ///
    /// - Parameters:
    ///   - members: An array of user ids that will be removed from the channel.
    ///   - systemMessage: A system message to be added after removing members.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func removeMembers(_ members: [UserId], systemMessage: String? = nil) async throws {
        try await removeMembers(members, systemMessage: systemMessage.map { SystemMessage(text: $0) })
    }

    /// Removes given users from the channel.
    ///
    /// - Parameters:
    ///   - members: An array of user ids that will be removed from the channel.
    ///   - systemMessage: A system message to be added after removing members, supporting extra data.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func removeMembers(_ members: [UserId], systemMessage: SystemMessage?) async throws {
        try await channelUpdater.removeMembers(
            cid: cid,
            userIds: Set(members),
            systemMessage: systemMessage
        )
    }
    
    /// Loads channel members and corresponding channel read information for the specified pagination parameters and updates ``ChatState/members``.
    ///
    /// - Note: Channel member sorting keys are set when creating the ``Chat`` instance.
    /// It is also possible to create separate ``MemberList`` objects if needed with different filtering options. See ``ChatClient/makeMemberList(with:)``.
    /// - Note: Paginating channel members using this function also paginates channel reads for these members. By default, 100 channel members and channel reads are loaded when channel is fetched.
    ///
    /// - Parameter pagination: The pagination configuration which includes a limit and an offset or a cursor.
    ///
    /// - Throws: An error while communicating with the Stream API.
    /// - Returns: An array of channel members for the pagination request.
    @discardableResult public func loadMembers(with pagination: Pagination) async throws -> [ChatChannelMember] {
        try await channelUpdater.loadMembersWithReads(in: cid, membersPagination: pagination, memberListSorting: state.memberSorting)
    }
    
    /// Loads more channel members and corresponding channel read information and updates ``ChatState/members``.
    ///
    /// - Parameter limit: The limit for the page size. The default limit is 30.
    ///
    /// - Throws: An error while communicating with the Stream API.
    /// - Returns: An array of channel members for the pagination request.
    @discardableResult public func loadMoreMembers(limit: Int? = nil) async throws -> [ChatChannelMember] {
        let pagination = await Pagination(pageSize: limit ?? .channelMembersPageSize, offset: state.members.count)
        return try await loadMembers(with: pagination)
    }
    
    // MARK: - Member Moderation
    
    /// Bans the specified member from the channel.
    ///
    /// When the channel member is banned, they will not be allowed to post messages until the ban is removed
    /// or expired.
    ///
    /// Learn more about [banning and moderation tools](https://getstream.io/chat/docs/ios-swift/moderation/?language=swift#ban).
    ///
    ///  - Note: Channel watchers cannot be banned.
    ///  - Note: In most cases, only admins or moderators are allowed to ban other users from the channel.
    ///
    /// - Parameters:
    ///   - userId: The user id of the channel member.
    ///   - reason: The reason that the ban was created.
    ///   - timeoutInMinutes: The number of minutes the user should be banned for. Nil means that the user is banned forever or until the user is unbanned explicitly.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func banMember(
        _ userId: UserId,
        reason: String? = nil,
        timeout timeoutInMinutes: Int? = nil
    ) async throws {
        try await memberUpdater.banMember(
            userId,
            in: cid,
            shadow: false,
            for: timeoutInMinutes,
            reason: reason
        )
    }
    
    /// Shadow bans the specified member from the channel.
    ///
    /// When the channel member is shadow banned, they will still be allowed to post messages, but any message
    /// sent during the ban will only be visible to the author of the message and invisible to other users of the app.
    ///
    /// Learn more about [shadow banning and moderation tools](https://getstream.io/chat/docs/ios-swift/moderation/?language=swift#shadow-ban).
    ///
    /// - Parameters:
    ///   - userId: The user id of the channel member.
    ///   - reason: The reason that the ban was created.
    ///   - timeoutInMinutes: The number of minutes the user should be banned for. Nil means that the user is banned forever or until the user is unbanned explicitly.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func shadowBanMember(
        _ userId: UserId,
        reason: String? = nil,
        timeout timeoutInMinutes: Int? = nil
    ) async throws {
        try await memberUpdater.banMember(
            userId,
            in: cid,
            shadow: true,
            for: timeoutInMinutes,
            reason: reason
        )
    }
    
    /// Removes the channel member from the ban list.
    ///
    /// - Parameter userId: The user id of the channel member.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func unbanMember(_ userId: UserId) async throws {
        try await memberUpdater.unbanMember(userId, in: cid)
    }

    /// Queries the bans of the channel.
    ///
    /// Both regular and shadow bans are returned, and expired bans are included unless
    /// ``BannedUserListQuery/excludeExpiredBans`` is set.
    ///
    /// - Parameter query: The query describing which of the channel's bans to return. The query is always
    /// scoped to the channel, therefore any filter it carries narrows down the channel's bans.
    ///
    /// - Throws: An error while communicating with the Stream API.
    /// - Returns: An array of the bans matching the query.
    public func queryBannedUsers(with query: BannedUserListQuery = .init()) async throws -> [BannedUser] {
        let cid = try await self.cid
        return try await memberUpdater.queryBannedUsers(query: query.scoped(toChannel: cid))
    }

    // MARK: - Messages
    
    /// Deletes the specified message.
    ///
    /// Messages can be soft deleted or hard deleted. Note that deleting a message doesn't delete its attachments.
    ///
    /// - Parameters:
    ///   - messageId: The id of the message to delete.
    ///   - hard: True, if the message should be permanently deleted. The default value is false. The recommend approach is to always do a soft delete (hard = false).
    ///   You can control the UI Visibility of the deleted message in the client side.
    ///
    /// - Warning: If you hard delete the message, the message will be permanently lost since it will be erased from the backend's database.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func deleteMessage(_ messageId: MessageId, hard: Bool = false) async throws {
        try await messageUpdater.deleteMessage(messageId: messageId, hard: hard)
    }
    
    /// Resends a failed message.
    ///
    /// The ``sendMessage(with:attachments:replyTo:mentions:pinning:extraData:silent:skipPushNotification:skipEnrichURL:messageId:)`` method can fail but the message is not discarded. Failed messages are kept locally and can be retried.
    ///
    /// - Parameter messageId: The id of the message to resend.
    ///
    /// - Throws: An error while sending a message to the Stream API.
    /// - Returns: An instance of `ChatMessage` which was resent.
    @discardableResult public func resendMessage(_ messageId: MessageId) async throws -> ChatMessage {
        let messageSender = try client.backgroundWorker(of: MessageSender.self)
        async let resentMessage = try await messageSender.waitForAPIRequest(messageId: messageId)
        try await messageUpdater.resendMessage(with: messageId)
        return try await resentMessage
    }
    
    /// Downloads the specified attachment and stores it locally on the device.
    ///
    /// The URL is automatically resolved through ``ChatClientConfig/cdnRequester``
    /// for signing, authentication headers, or host rewriting before downloading.
    ///
    /// The local URL of the downloaded file:
    /// ```swift
    /// let downloadedAttachment = try await chat.downloadAttachment(attachment)
    /// let localURL = downloadedAttachment.downloadingState?.localFileURL
    /// ```
    ///
    /// - Parameters:
    ///   - attachment: The attachment to download.
    ///   - request: An optional pre-resolved `URLRequest` (e.g. from ``MediaLoader/loadFileRequest(for:options:completion:)``).
    ///     If `nil`, a default request using the attachment's `remoteURL` is used.
    ///
    /// - Note: The local storage URL can change between app launches.
    ///
    /// - Throws: An error while downloading the attachment.
    /// - Returns: An instance of the downloaded attachment which includes the local URL.
    @discardableResult public func downloadAttachment<Payload>(
        _ attachment: ChatMessageAttachment<Payload>,
        request: URLRequest? = nil
    ) async throws -> ChatMessageAttachment<Payload> where Payload: DownloadableAttachmentPayload {
        try await messageUpdater.downloadAttachment(attachment, request: request)
    }
    
    /// Deletes the locally downloaded file.
    ///
    /// - Parameter attachmentId: The id of the attachment.
    ///
    /// - SeeAlso: Deleting all the local downloads: ``ConnectedUser/deleteAllLocalAttachmentDownloads()``
    ///
    /// - Throws: An error while deleting a downloaded file.
    public func deleteLocalAttachmentDownload(for attachmentId: AttachmentId) async throws {
        try await messageUpdater.deleteLocalAttachmentDownload(for: attachmentId)
    }
    
    /// Resends a failed attachment.
    ///
    /// - Parameter attachmentId: The id of the attachment.
    ///
    /// - Throws: An error while sending a message to the Stream API.
    /// - Returns: The uploaded attachment with additional information like remote and thumbnail URLs.
    @discardableResult public func resendAttachment(_ attachmentId: AttachmentId) async throws -> UploadedAttachment {
        let attachmentQueueUploader = try client.backgroundWorker(of: AttachmentQueueUploader.self)
        try await messageUpdater.resendAttachment(with: attachmentId)
        return try await attachmentQueueUploader.waitForAPIRequest(attachmentId: attachmentId)
    }
    
    /// Invokes the ephemeral action specified by the attachment.
    ///
    /// - Parameters:
    ///   - messageId: The id of the message with the action.
    ///   - action: The ephemeral action to be invoked.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func sendMessageAction(in messageId: MessageId, action: AttachmentAction) async throws {
        try await messageUpdater.dispatchEphemeralMessageAction(
            messageId: messageId,
            action: action
        )
    }
    
    /// Sends a message to channel.
    ///
    /// The send message method waits until the network request has finished to Stream API.
    ///
    /// - Note: If sending a message fails, the message is not discarded. Failed messages are kept locally and can be retried.
    /// - SeeAlso: Replying to an existing message: ``reply(to:text:showReplyInChannel:attachments:quote:mentions:pinning:extraData:silent:skipPushNotification:skipEnrichURL:messageId:)``.
    /// - SeeAlso: Editing an existing message: ``updateMessage(_:with:attachments:extraData:skipEnrichURL:)``.
    ///
    /// - Parameters:
    ///   - text: Text of the message.
    ///   - attachments: An array of the attachments for the message.
    ///     `Note`: can be built-in types, custom attachment types conforming to `AttachmentEnvelope` protocol
    ///     and `ChatMessageAttachmentSeed`s.
    ///   - quotedMessageId: An id of the quoted message.
    ///   - mentions: An array of mentioned user ids.
    ///   - pinning: If pinning configuration is set, the message is pinned to the channel.
    ///   - extraData: Additional extra data of the message object.
    ///   - silent: If true, the message doesn't increase the unread messages count and mark a channel as unread.
    ///   - skipPushNotification: If true, skips sending push notification to channel members.
    ///   - skipEnrichURL: If true, the url preview won't be attached to the message.
    ///   - messageId: A custom id for the sent message. By default, it is automatically generated by Stream.
    ///   - restrictedVisibility: The list of user ids that should be able to see the message.
    ///
    /// - Throws: An error while sending a message to the Stream API.
    /// - Returns: An instance of `ChatMessage` which was delivered to the channel.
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
        extraData: [String: RawJSON] = [:],
        silent: Bool = false,
        skipPushNotification: Bool = false,
        skipEnrichURL: Bool = false,
        messageId: MessageId? = nil,
        restrictedVisibility: [UserId] = []
    ) async throws -> ChatMessage {
        typingEventsSender.stopTypingIfNeeded()
        let cid = try await self.cid
        let newMessageId = messageId ?? .newUniqueId
        async let sentMessage = waitForMessageSender(messageId: newMessageId)
        let localMessage = try await channelUpdater.createNewMessage(
            in: cid,
            messageId: newMessageId,
            text: text,
            pinning: pinning,
            isSilent: silent,
            isSystem: false,
            command: nil,
            arguments: nil,
            attachments: attachments,
            mentionedUserIds: mentions,
            mentionedHere: mentionedHere,
            mentionedChannel: mentionedChannel,
            mentionedGroupIds: mentionedGroupIds,
            mentionedRoles: mentionedRoles,
            quotedMessageId: quotedMessageId,
            skipPush: skipPushNotification,
            skipEnrichUrl: skipEnrichURL,
            restrictedVisibility: restrictedVisibility,
            extraData: extraData
        )
        eventNotificationCenter.process(NewMessagePendingEvent(message: localMessage, cid: cid))
        return try await sentMessage
    }

    /// Sends a system message to the channel.
    ///
    /// - Parameters:
    ///  - text: Text of the message.
    ///  - messageId: A custom id for the sent message. By default, it is automatically generated by Stream.
    ///  - restrictedVisibility: The list of user ids that should be able to see the message.
    ///  - extraData: Additional extra data of the message object.
    @discardableResult
    public func sendSystemMessage(
        with text: String,
        messageId: MessageId? = nil,
        restrictedVisibility: [UserId] = [],
        extraData: [String: RawJSON] = [:]
    ) async throws -> ChatMessage {
        let cid = try await self.cid
        let newMessageId = messageId ?? .newUniqueId
        async let sentMessage = waitForMessageSender(messageId: newMessageId)
        let localMessage = try await channelUpdater.createNewMessage(
            in: cid,
            messageId: newMessageId,
            text: text,
            pinning: nil,
            isSilent: false,
            isSystem: true,
            command: nil,
            arguments: nil,
            attachments: [],
            mentionedUserIds: [],
            quotedMessageId: nil,
            skipPush: false,
            skipEnrichUrl: false,
            restrictedVisibility: restrictedVisibility,
            extraData: extraData
        )
        eventNotificationCenter.process(NewMessagePendingEvent(message: localMessage, cid: cid))
        return try await sentMessage
    }

    /// Edits the specified message in the channel.
    ///
    /// - Parameters:
    ///   - messageId: The id of the message to edit.
    ///   - text: Text of the message.
    ///   - attachments: An array of the attachments for the message.
    ///   - mentionedUserIds: The list of user ids mentioned in the message. When `nil`, existing mentions are preserved.
    ///   - mentionedHere: If true, the message mentions users currently online in the channel. When `nil`, the existing value is preserved.
    ///   - mentionedChannel: If true, the message mentions all users in the channel. When `nil`, the existing value is preserved.
    ///   - mentionedGroupIds: The list of user group ids mentioned in the message. When `nil`, existing group mentions are preserved.
    ///   - mentionedRoles: The list of roles mentioned in the message. When `nil`, existing role mentions are preserved.
    ///   - extraData: Additional extra data of the message object.
    ///   - restrictedVisibility: The list of user ids that can see the message.
    ///   - skipEnrichURL: If true, the url preview won't be attached to the message.
    ///   - skipPush: If set to `true`, skips sending push notification when updating the message.
    ///
    /// - Throws: An error while communicating with the Stream API.
    /// - Returns: An instance of `ChatMessage` which was updated.
    @discardableResult public func updateMessage(
        _ messageId: MessageId,
        text: String,
        attachments: [AnyAttachmentPayload] = [],
        mentionedUserIds: [UserId]? = nil,
        mentionedHere: Bool? = nil,
        mentionedChannel: Bool? = nil,
        mentionedGroupIds: [String]? = nil,
        mentionedRoles: [String]? = nil,
        extraData: [String: RawJSON]? = nil,
        restrictedVisibility: [UserId] = [],
        skipEnrichURL: Bool = false,
        skipPush: Bool = false
    ) async throws -> ChatMessage {
        typingEventsSender.stopTypingIfNeeded()
        async let updatedMessage = waitForMessageEditor(messageId: messageId)
        _ = try await messageUpdater.editMessage(
            messageId: messageId,
            text: text,
            skipEnrichUrl: skipEnrichURL,
            skipPush: skipPush,
            attachments: attachments,
            mentionedUserIds: mentionedUserIds,
            mentionedHere: mentionedHere,
            mentionedChannel: mentionedChannel,
            mentionedGroupIds: mentionedGroupIds,
            mentionedRoles: mentionedRoles,
            restrictedVisibility: restrictedVisibility,
            extraData: extraData
        )
        return try await updatedMessage
    }
    
    // MARK: - Message Pagination
    
    /// Loads messages for the specified pagination parameters and updates ``ChatState/messages``.
    ///
    /// - Important: If `pagination.parameter` is nil, then loaded messages are reset.
    /// - Important: Calling ``get(watch:)`` resets ``ChatState/messages``.
    ///
    /// - Parameters:
    ///   - message: The parent message id which has replies.
    ///   - pagination: The pagination configuration which includes a limit and a cursor.
    ///
    /// - Throws: An error while communicating with the Stream API.
    /// - Returns: An array of messages for the pagination.
    @discardableResult public func loadMessages(with pagination: MessagesPagination) async throws -> [ChatMessage] {
        try await channelUpdater.loadMessages(with: state.channelQuery, pagination: pagination)
    }
    
    // MARK: -
    
    /// Loads older messages before the specified message to ``ChatState/messages``.
    ///
    /// - Parameters:
    ///   - messageId: The message id of the message from which older messages are loaded. If nil, the id of the oldest loaded message in ``ChatState/messages`` is used.
    ///   - limit: The limit for the page size. The default limit is 25.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func loadMessages(before messageId: MessageId?, limit: Int? = nil) async throws {
        try await channelUpdater.loadMessages(
            before: messageId,
            limit: limit,
            channelQuery: state.channelQuery,
            loaded: state.messages
        )
    }
    
    /// Loads newer messages after the specified message to ``ChatState/messages``.
    ///
    /// - Parameters:
    ///   - messageId: The message id of the message from which newer messages are loaded.  If nil, the id of the newest loaded message in ``ChatState/messages`` is used.
    ///   - limit: The limit for the page size. The default limit is 25.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func loadMessages(after messageId: MessageId?, limit: Int? = nil) async throws {
        try await channelUpdater.loadMessages(
            after: messageId,
            limit: limit,
            channelQuery: state.channelQuery,
            loaded: state.messages
        )
    }
    
    /// Loads messages around the given message id to ``ChatState/messages``.
    ///
    /// Useful for jumping to a message which hasn't been loaded yet.
    ///
    /// - Important: Jumping to a message resets the ``ChatState/messages``.
    ///
    /// - Parameters:
    ///   - messageId: The message id of the middle message in the loaded list of messages.
    ///   - limit: The limit for the page size. The default limit is 25.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func loadMessages(around messageId: MessageId, limit: Int? = nil) async throws {
        try await channelUpdater.loadMessages(
            around: messageId,
            limit: limit,
            channelQuery: state.channelQuery,
            loaded: state.messages
        )
    }
    
    /// Loads more older messages and updates ``ChatState/messages``.
    ///
    /// - Parameter limit: The limit for the page size. The default limit is 25.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func loadOlderMessages(limit: Int? = nil) async throws {
        try await loadMessages(before: nil, limit: limit)
    }
    
    /// Loads more newer messages and updates ``ChatState/messages``.
    ///
    /// - Parameter limit: The limit for the page size. The default limit is 25.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func loadNewerMessages(limit: Int? = nil) async throws {
        try await loadMessages(after: nil, limit: limit)
    }
    
    // MARK: - Message Local State
    
    /// Access a message which is available locally by its id.
    ///
    /// - Note: This method does a local lookup of the message and returns a message present in ``ChatState/messages``.
    ///
    /// - Parameter messageId: The id of the message which is available locally.
    ///
    /// - Returns: An instance of the locally available chat message
    @MainActor public func localMessage(for messageId: MessageId) -> ChatMessage? {
        let dataStore = DataStore(client: client)
        let message = dataStore.message(id: messageId)
        return message?.cid == state.cid ? message : nil
    }
    
    /// Returns an observable message state for the specified message.
    ///
    /// If the message is not available locally then a request is made for retrieving the message. Otherwise it returns the message state for the local message state.
    ///
    /// - Note: Chat keeps a weak reference to the returned object. Calling the function multiple times
    /// with the same messageId might return the same instance of the ``MessageState``.
    ///
    /// - Parameter messageId: The message id for observing the state.
    ///
    /// - Returns: An instance of `MessageState` which conforms to the `ObservableObject`.
    public func messageState(for messageId: MessageId) async throws -> MessageState {
        try await state.messageState(
            for: messageId,
            provider: { messageId in
                if let localMessage = await localMessage(for: messageId) {
                    return localMessage
                } else {
                    return try await messageUpdater.getMessage(cid: cid, messageId: messageId)
                }
            }
        )
    }
    
    // MARK: - Message Flagging
    
    /// Flags the specified message and forwards it for moderation.
    ///
    /// - Note: Any user is allowed to flag a message.
    ///
    /// - Parameters:
    /// - messageId: The id of the message to be flagged.
    /// - reason: A reason why the user was flagged.
    /// - extraData: Additional data associated with the flag request.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func flagMessage(
        _ messageId: MessageId,
        reason: String? = nil,
        extraData: [String: RawJSON]? = nil
    ) async throws {
        try await messageUpdater.flagMessage(
            true,
            with: messageId,
            in: cid,
            reason: reason,
            extraData: extraData
        )
    }
    
    /// Removes the flag from the specified message.
    ///
    /// - Parameter messageId: The id of the message to be unflagged.
    ///
    /// - Throws: An error while communicating with the Stream API.
    @available(*, deprecated, message: "Unflagging a message is not supported")
    public func unflagMessage(_ messageId: MessageId) async throws {
        try await messageUpdater.flagMessage(false, with: messageId, in: cid, reason: nil, extraData: nil)
    }
    
    // MARK: - Message Rich Content
    
    /// Retrieve the link attachment preview for the specified URL.
    ///
    /// - Returns: The data present in the [Open Graph metadata](https://ogp.me).
    /// - Throws: An error while communicating with the Stream API.
    public func enrichURL(_ url: URL) async throws -> LinkAttachmentPayload {
        try await channelUpdater.enrichUrl(url)
    }
    
    // MARK: - Message Pinning
    
    /// Pins the message to the channel until the specified date.
    ///
    /// - Note: To pin the message user has to have `PinMessage` permission.
    ///
    /// - Parameters:
    ///   - messageId: The id of the message to be pinned.
    ///   - pinning: The pinning expiration information. Supports an infinite expiration, setting a date, or the amount of time a message is pinned.
    ///
    /// - Throws: An error while communicating with the Stream API.
    /// - Returns: An instance of `ChatMessage` which was pinned.
    @discardableResult public func pinMessage(
        _ messageId: MessageId,
        pinning: MessagePinning
    ) async throws -> ChatMessage {
        try await messageUpdater.pinMessage(messageId: messageId, pinning: pinning)
    }
    
    /// Removes the message from the channel's pinned messages.
    ///
    /// - Note: To unpin the message user has to have `PinMessage` permission.
    ///
    /// - Parameter messageId: The id of the message to unpin.
    ///
    /// - Throws: An error while communicating with the Stream API.
    /// - Returns: An instance of `ChatMessage` which was unpinned.
    @discardableResult public func unpinMessage(_ messageId: MessageId) async throws -> ChatMessage {
        try await messageUpdater.unpinMessage(messageId: messageId)
    }
    
    /// Loads pinned messages for the specified pagination options, sorting order, and limit.
    ///
    /// - Parameters:
    ///   - pagination: The pagination option used for retrieving pinned messages. If nil, most recently pinned messages are returned.
    ///   - sort: The sorting order for pinned messages. The default value is descending by `pinned_at` field.
    ///   - limit: The limit for the page size. The default limit is 25.
    ///
    /// - Throws: An error while communicating with the Stream API.
    /// - Returns: An array of pinned messages for the specified pagination.
    public func loadPinnedMessages(
        with pagination: PinnedMessagesPagination? = nil,
        sort: [Sorting<PinnedMessagesSortingKey>] = [],
        limit: Int = .messagesPageSize
    ) async throws -> [ChatMessage] {
        let query = PinnedMessagesQuery(
            pageSize: limit,
            sorting: sort,
            pagination: pagination
        )
        return try await channelUpdater.loadPinnedMessages(in: cid, query: query)
    }
    
    // MARK: - Message Reactions and Pagination
    
    /// Removes a reaction with a specified type from a message.
    /// - Parameters:
    ///   - messageId: The id of the message to remove the reaction from.
    ///   - type: The type that describes a message reaction. Common examples are: “like”, “love”, “smile”, etc. An user can have only 1 reaction of each type per message.
    public func deleteReaction(
        from messageId: MessageId,
        with type: MessageReactionType
    ) async throws {
        try await messageUpdater.deleteReaction(type, messageId: messageId)
    }
    
    /// Adds a reaction to the specified message.
    ///
    /// - Note: Custom data for reactions is limited to 1 KB.
    ///
    /// - Parameters:
    ///   - messageId: The id of the message to send the reaction.
    ///   - type: The type that describes a message reaction. Common examples are: “like”, “love”, “smile”, etc. An user can have only 1 reaction of each type per message.
    ///   - score: The score of the reaction for cumulative reactions (example: n number of claps).
    ///   - enforceUnique: If `true`, the added reaction will replace all reactions the user has (if any) on this message.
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
        try await messageUpdater.addReaction(
            type,
            score: score,
            enforceUnique: enforceUnique,
            skipPush: skipPush,
            pushEmojiCode: pushEmojiCode,
            extraData: extraData,
            messageId: messageId
        )
    }
    
    /// Loads reactions for the specified message and pagination parameters.
    ///
    /// All the currently loaded reactions can be accessed through ``MessageState/reactions``.
    ///
    /// - Parameters:
    ///   - messageId: The id of the message to load reactions.
    ///   - pagination: The pagination configuration which includes a limit and an offset or a cursor.
    ///
    /// - Throws: An error while communicating with the Stream API.
    /// - Returns: An array of reactions for given limit and offset.
    @discardableResult public func loadReactions(
        for messageId: MessageId,
        pagination: Pagination
    ) async throws -> [ChatMessageReaction] {
        try await messageUpdater.loadReactions(
            cid: cid,
            messageId: messageId,
            pagination: pagination
        )
    }
    
    /// Loads more reactions and updates ``MessageState/reactions``.
    ///
    /// - Parameters:
    ///   - messageId: The id of the message to load reactions.
    ///   - limit: The limit for the page size. The default limit is 25.
    ///
    /// - Throws: An error while communicating with the Stream API.
    /// - Returns: An array of reactions for the next page.
    @discardableResult public func loadMoreReactions(
        for messageId: MessageId,
        limit: Int? = nil
    ) async throws -> [ChatMessageReaction] {
        let offset = try await messageState(for: messageId).reactions.count
        let pagination = Pagination(pageSize: limit ?? 25, offset: offset)
        return try await messageUpdater.loadReactions(
            cid: cid,
            messageId: messageId,
            pagination: pagination
        )
    }
    
    // MARK: - Message Reading
    
    /// Marks all the unread messages in the channel as read.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func markRead() async throws {
        guard let channel = await state.channel else { throw ClientError.ChannelNotCreatedYet() }
        let localReadEnabled = client.config.isLocalUnreadCountEnabled && !channel.config.readEventsEnabled
        guard channel.canMarkRead || localReadEnabled else { return }
        try await readStateHandler.markRead(channel)
    }
    
    /// Marks the channel as unread without targeting a specific message (soft unread).
    ///
    /// The channel's `unreadCount` stays at `0` and its `isSoftUnread` flag becomes `true`.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func markUnread() async throws {
        guard let channel = await state.channel else { throw ClientError.ChannelNotCreatedYet() }
        guard channel.canMarkRead else { return }
        try await readStateHandler.markUnread(from: .init(), in: channel)
    }

    /// Marks all the messages after and including the specified message as unread.
    ///
    /// - Parameter messageId: The id of the first message that will be marked as unread.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func markUnread(from messageId: MessageId) async throws {
        guard let channel = await state.channel else { throw ClientError.ChannelNotCreatedYet() }
        guard channel.canMarkRead else { return }
        try await readStateHandler.markUnread(from: .init(messageId: messageId), in: channel)
    }
    
    /// Marks all the messages after the specified timestamp as unread.
    ///
    /// - Parameter timestamp: The timestamp used to find the first message to mark as unread. All messages created after this timestamp will be marked as unread.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func markUnread(from timestamp: Date) async throws {
        guard let channel = await state.channel else { throw ClientError.ChannelNotCreatedYet() }
        guard channel.canMarkRead else { return }
        try await readStateHandler.markUnread(from: .init(messageTimestamp: timestamp), in: channel)
    }
    
    // MARK: - Message Replies and Pagination
    
    /// Sends a message as reply to an existing message.
    ///
    /// Replied messages show up as separate threads.
    ///
    /// - Note: If sending a message fails, the message is not discarded. Failed messages are kept locally and can be retried.
    ///
    /// - Parameters:
    ///   - parentMessageId: The id of the message to send a reply to.
    ///   - text: Text of the message.
    ///   - showReplyInChannel: If `true`, the message is also visible in the channel, not only
    ///   in the response thread.
    ///   - attachments: An array of the attachments for the message.
    ///     `Note`: can be built-in types, custom attachment types conforming to `AttachmentEnvelope` protocol
    ///     and `ChatMessageAttachmentSeed`s.
    ///   - quotedMessageId: The id of the quoted message.
    ///   - mentions: An array of mentioned user ids
    ///   - pinning: If pinning configuration is set, the message is pinned to the channel.
    ///   - extraData: Additional extra data of the message object.
    ///   - silent: If true, the message doesn't increase the unread messages count and mark a channel as unread.
    ///   - skipPushNotification: If true, skips sending push notification to channel members.
    ///   - skipEnrichURL: If true, the url preview won't be attached to the message.
    ///   - messageId: A custom id for the sent message. By default, it is automatically generated by Stream.
    ///
    /// - Throws: An error while sending a message to the Stream API.
    /// - Returns: An instance of `ChatMessage` which was delivered to the reply thread.
    @discardableResult public func reply(
        to parentMessageId: MessageId,
        text: String,
        showReplyInChannel: Bool = false,
        attachments: [AnyAttachmentPayload] = [],
        quote quotedMessageId: MessageId? = nil,
        mentions: [UserId] = [],
        mentionedHere: Bool = false,
        mentionedChannel: Bool = false,
        mentionedGroupIds: [String] = [],
        mentionedRoles: [String] = [],
        pinning: MessagePinning? = nil,
        extraData: [String: RawJSON] = [:],
        silent: Bool = false,
        skipPushNotification: Bool = false,
        skipEnrichURL: Bool = false,
        messageId: MessageId? = nil
    ) async throws -> ChatMessage {
        typingEventsSender.stopTypingIfNeeded()
        let cid = try await self.cid
        let newMessageId = messageId ?? .newUniqueId
        async let sentMessage = waitForMessageSender(messageId: newMessageId)
        let localMessage = try await messageUpdater.createNewReply(
            in: cid,
            messageId: newMessageId,
            text: text,
            pinning: pinning,
            command: nil,
            arguments: nil,
            parentMessageId: parentMessageId,
            attachments: attachments,
            mentionedUserIds: mentions,
            mentionedHere: mentionedHere,
            mentionedChannel: mentionedChannel,
            mentionedGroupIds: mentionedGroupIds,
            mentionedRoles: mentionedRoles,
            showReplyInChannel: showReplyInChannel,
            isSilent: silent,
            quotedMessageId: quotedMessageId,
            skipPush: skipPushNotification,
            skipEnrichUrl: skipEnrichURL,
            extraData: extraData
        )
        eventNotificationCenter.process(NewMessagePendingEvent(message: localMessage, cid: cid))
        return try await sentMessage
    }
    
    /// Loads replies of the specified message and pagination parameters and updates ``MessageState/replies``.
    ///
    /// - Parameters:
    ///   - messageId: The parent message id which has replies.
    ///   - pagination: The pagination configuration which includes a limit and a cursor.
    ///
    /// - Throws: An error while communicating with the Stream API.
    /// - Returns: An array of messages for the pagination.
    @discardableResult public func loadReplies(
        for messageId: MessageId,
        pagination: MessagesPagination
    ) async throws -> [ChatMessage] {
        let messageState = try await messageState(for: messageId)
        return try await messageUpdater.loadReplies(
            for: messageId,
            pagination: pagination,
            cid: cid,
            paginationStateHandler: messageState.replyPaginationHandler
        )
    }

    // MARK: -
    
    /// Loads more replies before the specified reply id and updates ``MessageState/replies``.
    ///
    /// - Parameters:
    ///   - replyId: The message id of the reply from which older messages are loaded. If nil, the oldest currently loaded message id in ``MessageState/replies`` is used.
    ///   - parentMessageId: The parent message id which has replies.
    ///   - limit: The limit for the page size. The default limit is 25.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func loadReplies(
        before replyId: MessageId?,
        for parentMessageId: MessageId,
        limit: Int? = nil
    ) async throws {
        let messageState = try await messageState(for: parentMessageId)
        return try await messageUpdater.loadReplies(
            for: parentMessageId,
            before: replyId,
            limit: limit,
            cid: cid,
            paginationStateHandler: messageState.replyPaginationHandler
        )
    }
    
    /// Loads more replies after the specified reply id and updates ``MessageState/replies``.
    ///
    /// - Parameters:
    ///   - replyId: The message id of the reply from which newer messages are loaded. If nil, the newest currently loaded message id in ``MessageState/replies`` is used.
    ///   - parentMessageId: The parent message id which has replies.
    ///   - limit: The limit for the page size. The default limit is 25.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func loadReplies(
        after replyId: MessageId?,
        for parentMessageId: MessageId,
        limit: Int? = nil
    ) async throws {
        let messageState = try await messageState(for: parentMessageId)
        return try await messageUpdater.loadReplies(
            for: parentMessageId,
            after: replyId,
            limit: limit,
            cid: cid,
            paginationStateHandler: messageState.replyPaginationHandler
        )
    }
    
    /// Loads replies around the specified reply id to ``MessageState/replies``.
    ///
    /// - Note: Passing in the parent message id as replyId loads oldest replies.
    ///
    /// - Parameters:
    ///   - replyId: The message id of the reply around which older and newer messages are loaded.
    ///   - parentMessageId: The parent message id which has replies.
    ///   - limit: The limit for the page size. The default limit is 25.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func loadReplies(
        around replyId: MessageId,
        for parentMessageId: MessageId,
        limit: Int? = nil
    ) async throws {
        let messageState = try await messageState(for: parentMessageId)
        return try await messageUpdater.loadReplies(
            for: parentMessageId,
            around: replyId,
            limit: limit,
            cid: cid,
            paginationStateHandler: messageState.replyPaginationHandler
        )
    }
    
    /// Loads more older replies and updates ``MessageState/replies``.
    ///
    /// - Parameters:
    ///   - parentMessageId: The parent message id which has replies.
    ///   - limit: The limit for the page size. The default limit is 25.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func loadOlderReplies(for parentMessageId: MessageId, limit: Int? = nil) async throws {
        try await loadReplies(before: nil, for: parentMessageId, limit: limit)
    }
    
    /// Loads more newer replies and updates ``MessageState/replies``.
    ///
    /// - Parameters:
    ///   - parentMessageId: The parent message id which has replies.
    ///   - limit: The limit for the page size. The default limit is 25.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func loadNewerReplies(for parentMessageId: MessageId, limit: Int? = nil) async throws {
        try await loadReplies(after: nil, for: parentMessageId, limit: limit)
    }
    
    // MARK: - Message Translations
    
    /// Translates the message to the given language.
    ///
    /// The translated text can be retrieved with `message.translations[language]`.
    ///
    /// - Note: The translated message is automatically inserted into ``ChatState/messages``.
    ///
    /// - Parameters:
    ///   - messageId: The id of the message to be translated.
    ///   - language: The language message text should be translated to.
    ///
    /// - Throws: An error while communicating with the Stream API
    @discardableResult public func translateMessage(
        _ messageId: MessageId,
        to language: TranslationLanguage
    ) async throws -> ChatMessage {
        try await messageUpdater.translate(messageId: messageId, to: language)
    }

    /// Marks a message for the current user, such as ``MessageMarkType/played`` after they play its audio,
    /// voice recording or video attachment.
    ///
    /// The author of the message sees who marked it in ``ChatMessage/markGroups``. A mark is written once, and
    /// the author's own mark is ignored. The channel type must list the mark type in ``ChannelConfig/markTypes``,
    /// and the user needs the ``ChannelCapability/sendMessageMark`` capability.
    ///
    /// Sends nothing when the stored channel doesn't allow the mark, or when the stored message is the current
    /// user's own or already has the current user's mark of this type.
    ///
    /// - Parameters:
    ///   - messageId: The id of the message to mark.
    ///   - type: The type of the mark.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func sendMark(to messageId: MessageId, with type: MessageMarkType) async throws {
        let cid = try await self.cid
        try await messageUpdater.addMark(type, cid: cid, messageId: messageId)
    }

    /// Loads the marks other users put on a message, newest first, with the users who made them.
    ///
    /// Only the author of the message can load its marks. ``ChatMessage/markGroups`` holds the count and the
    /// latest marks of each type, while this loads all of them, a page at a time.
    ///
    /// - Parameters:
    ///   - messageId: The id of the message.
    ///   - type: The type of the marks to load, or `nil` for every type the channel type lists.
    ///   - limit: The page size, from 1 to 100. The server loads 25 when `nil`.
    ///   - next: The ``MessageMarkPage/next`` cursor of the previous page, or `nil` for the first page.
    ///
    /// - Throws: An error while communicating with the Stream API.
    /// - Returns: The page of marks.
    public func loadMarks(
        for messageId: MessageId,
        type: MessageMarkType? = nil,
        limit: Int? = nil,
        next: String? = nil
    ) async throws -> MessageMarkPage {
        try await messageUpdater.loadMarks(messageId: messageId, type: type, limit: limit, next: next)
    }
    
    // MARK: - Voice Transcription

    /// Requests a transcript of the voice recordings of the message.
    ///
    /// Transcription runs in the background. Until it finishes, the voice recordings without a transcript have
    /// a `.pending` ``VoiceTranscript``, and the transcript is delivered with the message update.
    /// Recordings that already have a transcript are not transcribed again. When every voice recording of the
    /// message already has one, no request is sent and it fails with ``ClientError/MessageAlreadyTranscribed``.
    ///
    /// The current user needs the ``ChannelCapability/transcribeVoiceMessage`` capability.
    ///
    /// - Parameter messageId: The id of the message with voice recordings to transcribe.
    ///
    /// - Throws: ``ClientError/MessageAlreadyTranscribed`` when every voice recording already has a transcript,
    ///   or an error while communicating with the Stream API.
    public func transcribeMessage(_ messageId: MessageId) async throws {
        try await messageUpdater.transcribe(messageId: messageId)
    }

    // MARK: - Muting or Hiding the Channel
    
    /// Mutes the channel which disables push notifications and unread count for new messages.
    ///
    /// By default, mutes stay in place indefinitely until the user removes it.
    ///
    /// - Note: The list of muted channels and their expiration time is returned when the user connects.
    ///
    /// - Parameter expiration: The duration of mute in milliseconds.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func mute(expiration: Int? = nil) async throws {
        try await channelUpdater.muteChannel(cid: cid, expiration: expiration)
    }
    
    /// Unmutes the channel which enables push notifications and unread count changes for new messages.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func unmute() async throws {
        try await channelUpdater.unmuteChannel(cid: cid)
    }
    
    /// Hide the channel which removes if from the query channel requests for that user until a new message is added.
    ///
    /// Hiding a channel is only available to members of that channel. Hidden channels may still have unread messages
    /// and you may wish to mark the channel as read prior to hiding it.
    ///
    /// Optionally you can also clear the entire message history of that channel for the user. This way,
    /// when a new message is received, it will be the only one present in the channel.
    ///
    /// - Note: You can retrieve the list of hidden channels using the `hidden` query parameter (``FilterKey/hidden``).
    ///
    /// - Parameter clearHistory: If true, the whole channel history is deleted. The default value is false.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func hide(clearHistory: Bool = false) async throws {
        try await channelUpdater.hideChannel(cid: cid, clearHistory: clearHistory)
    }
    
    /// Shows a previously hidden channel.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func show() async throws {
        try await channelUpdater.showChannel(cid: cid)
    }
    
    // MARK: - Pinning and Unpinning
    
    /// Pins the channel with the specified scope.
    ///
    /// - Important: Only pinning the channel for me is supported.
    /// - SeeAlso: You can retrieve the list of pinned channels with ``FilterKey/pinned`` filter and sort by ``ChannelListSortingKey/pinnedAt`` key.
    ///
    /// - Parameter scope: The scope of the pinning action. The default scope is pinned only for me.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func pin(scope: ChannelPinningScope = .me) async throws {
        switch scope {
        case .me:
            guard let currentUserId = client.authenticationRepository.currentUserId else { throw ClientError.CurrentUserDoesNotExist() }
            try await memberUpdater.pinMemberChannel(true, userId: currentUserId, cid: cid)
        }
    }
    
    /// Unpins the channel with the specified scope.
    ///
    /// - Parameter scope: The scope of the unpinning action. The default scope is unpinned only for me.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func unpin(scope: ChannelPinningScope = .me) async throws {
        switch scope {
        case .me:
            guard let currentUserId = client.authenticationRepository.currentUserId else { throw ClientError.CurrentUserDoesNotExist() }
            try await memberUpdater.pinMemberChannel(false, userId: currentUserId, cid: cid)
        }
    }

    // MARK: - Scheduling Messages

    /// Loads how many scheduled messages the current user has in the channel and in all channels, next to the limits of the app.
    ///
    /// Use it to tell whether a limit is reached before scheduling a message, for example to disable scheduling in the UI.
    /// The counts come from the local database. The server can still reject a scheduled message later.
    ///
    /// - Throws: `ClientError.ChannelNotCreatedYet` when the channel is not created yet, or an error reading the local database.
    /// - Returns: The usage of the current user.
    public func scheduledMessagesUsage() async throws -> ScheduledMessagesUsage {
        try await scheduledMessagesRepository.usage(cid: cid)
    }

    /// Schedules a new message to be sent to the channel at a later date.
    ///
    /// The message is not added to the channel until it is sent. It is saved locally first and sent to the server
    /// once its attachments are uploaded, see `ScheduledMessage.status`.
    ///
    /// - SeeAlso: Listing scheduled messages: ``ChatClient/makeScheduledMessageList(with:)``.
    ///
    /// - Parameters:
    ///   - text: Text of the message.
    ///   - attachments: An array of the attachments for the message.
    ///   - quotedMessageId: An id of the quoted message.
    ///   - mentions: An array of mentioned user ids.
    ///   - mentionedHere: If true, the message mentions users currently online in the channel.
    ///   - mentionedChannel: If true, the message mentions all members of the channel.
    ///   - mentionedGroupIds: The list of user group ids mentioned in the message.
    ///   - mentionedRoles: The list of roles mentioned in the message.
    ///   - messageId: A custom id for the scheduled message. Scheduling twice with the same id returns the existing scheduled message.
    ///   - scheduledAt: When to send the message, at most 120 days from now. The server rounds it up to the next whole minute,
    ///   at least 1 minute from now. A date in the past sends the message right away.
    ///   - extraData: Additional extra data of the message object.
    ///   - silent: If true, the message doesn't increase the unread messages count and mark a channel as unread.
    ///   - skipPushNotification: If true, skips sending push notification to channel members.
    ///
    /// - Throws: An error while saving the scheduled message locally, not an error of the server. Unlike `sendMessage`, it
    /// does not wait for the server: the server answers later, on the scheduled message, and a rejection sets
    /// `ScheduledMessage.status` to `.failed`, with the reason in `ScheduledMessage.failure`.
    /// - Returns: The scheduled message.
    @discardableResult
    public func scheduleMessage(
        with text: String,
        attachments: [AnyAttachmentPayload] = [],
        quote quotedMessageId: MessageId? = nil,
        mentions: [UserId] = [],
        mentionedHere: Bool = false,
        mentionedChannel: Bool = false,
        mentionedGroupIds: [String] = [],
        mentionedRoles: [String] = [],
        messageId: MessageId? = nil,
        scheduledAt: Date,
        extraData: [String: RawJSON] = [:],
        silent: Bool = false,
        skipPushNotification: Bool = false
    ) async throws -> ScheduledMessage {
        let cid = try await self.cid
        let content = ScheduledMessageContent(
            text: text,
            attachments: attachments,
            mentionedUserIds: mentions,
            mentionedHere: mentionedHere,
            mentionedChannel: mentionedChannel,
            mentionedGroupIds: mentionedGroupIds,
            mentionedRoles: mentionedRoles,
            quotedMessageId: quotedMessageId,
            parentId: nil,
            showReplyInChannel: false,
            isSilent: silent,
            skipPush: skipPushNotification,
            extraData: extraData
        )
        return try await scheduledMessagesRepository.schedule(
            id: messageId ?? .newUniqueId,
            cid: cid,
            content: content,
            scheduledAt: scheduledAt
        )
    }

    /// Schedules a new reply to the specified message, to be sent at a later date.
    ///
    /// The reply is not added to the thread until it is sent. It is saved locally first and sent to the server
    /// once its attachments are uploaded, see `ScheduledMessage.status`.
    ///
    /// - Parameters:
    ///   - parentMessageId: The id of the message to reply to.
    ///   - text: Text of the reply.
    ///   - showReplyInChannel: If `true`, the reply is also visible in the channel, not only in the thread.
    ///   - attachments: An array of the attachments for the reply.
    ///   - quotedMessageId: An id of the quoted message.
    ///   - mentions: An array of mentioned user ids.
    ///   - mentionedHere: If true, the reply mentions users currently online in the channel.
    ///   - mentionedChannel: If true, the reply mentions all members of the channel.
    ///   - mentionedGroupIds: The list of user group ids mentioned in the reply.
    ///   - mentionedRoles: The list of roles mentioned in the reply.
    ///   - messageId: A custom id for the scheduled message. Scheduling twice with the same id returns the existing scheduled message.
    ///   - scheduledAt: When to send the reply, at most 120 days from now. The server rounds it up to the next whole minute,
    ///   at least 1 minute from now. A date in the past sends the reply right away.
    ///   - extraData: Additional extra data of the reply.
    ///   - silent: If true, the message doesn't increase the unread messages count and mark a channel as unread.
    ///   - skipPushNotification: If true, skips sending push notification to channel members.
    ///
    /// - Throws: An error while saving the scheduled reply locally, not an error of the server. Unlike `sendMessage`, it
    /// does not wait for the server: the server answers later, on the scheduled message, and a rejection sets
    /// `ScheduledMessage.status` to `.failed`, with the reason in `ScheduledMessage.failure`.
    /// - Returns: The scheduled reply.
    @discardableResult
    public func scheduleReply(
        to parentMessageId: MessageId,
        text: String,
        showReplyInChannel: Bool = false,
        attachments: [AnyAttachmentPayload] = [],
        quote quotedMessageId: MessageId? = nil,
        mentions: [UserId] = [],
        mentionedHere: Bool = false,
        mentionedChannel: Bool = false,
        mentionedGroupIds: [String] = [],
        mentionedRoles: [String] = [],
        messageId: MessageId? = nil,
        scheduledAt: Date,
        extraData: [String: RawJSON] = [:],
        silent: Bool = false,
        skipPushNotification: Bool = false
    ) async throws -> ScheduledMessage {
        let cid = try await self.cid
        let content = ScheduledMessageContent(
            text: text,
            attachments: attachments,
            mentionedUserIds: mentions,
            mentionedHere: mentionedHere,
            mentionedChannel: mentionedChannel,
            mentionedGroupIds: mentionedGroupIds,
            mentionedRoles: mentionedRoles,
            quotedMessageId: quotedMessageId,
            parentId: parentMessageId,
            showReplyInChannel: showReplyInChannel,
            isSilent: silent,
            skipPush: skipPushNotification,
            extraData: extraData
        )
        return try await scheduledMessagesRepository.schedule(
            id: messageId ?? .newUniqueId,
            cid: cid,
            content: content,
            scheduledAt: scheduledAt
        )
    }

    /// Updates the content of a scheduled message, and optionally when it is sent.
    ///
    /// A scheduled reply stays in its thread. A failed scheduled message can not be changed: delete it and schedule a new one.
    /// The changes are sent to the server once its attachments are uploaded, see `ScheduledMessage.status`.
    ///
    /// - Important: The update replaces the content of the message, so content that is left out is cleared. The message
    /// keeps its `skipPush`.
    ///
    /// - Parameters:
    ///   - id: The id of the scheduled message.
    ///   - text: The new text of the message.
    ///   - attachments: The new attachments of the message.
    ///   - quotedMessageId: The new quoted message of the message.
    ///   - mentions: The new mentioned user ids of the message.
    ///   - mentionedHere: If true, the message mentions users currently online in the channel.
    ///   - mentionedChannel: If true, the message mentions all members of the channel.
    ///   - mentionedGroupIds: The list of user group ids mentioned in the message.
    ///   - mentionedRoles: The list of roles mentioned in the message.
    ///   - scheduledAt: When to send the message, not in the past. The server rounds it up to the next whole minute.
    ///   `nil` keeps the current date.
    ///   - extraData: The new extra data of the message.
    ///   - silent: If true, the message doesn't increase the unread messages count and mark a channel as unread.
    ///
    /// - Throws: An error while updating the scheduled message locally, not an error of the server. Unlike `sendMessage`, it
    /// does not wait for the server: the server answers later, on the scheduled message, and a rejection sets
    /// `ScheduledMessage.status` to `.failed`, with the reason in `ScheduledMessage.failure`.
    /// - Returns: The updated scheduled message.
    @discardableResult
    public func updateScheduledMessage(
        id: String,
        text: String,
        attachments: [AnyAttachmentPayload] = [],
        quote quotedMessageId: MessageId? = nil,
        mentions: [UserId] = [],
        mentionedHere: Bool = false,
        mentionedChannel: Bool = false,
        mentionedGroupIds: [String] = [],
        mentionedRoles: [String] = [],
        scheduledAt: Date? = nil,
        extraData: [String: RawJSON] = [:],
        silent: Bool = false
    ) async throws -> ScheduledMessage {
        let content = ScheduledMessageContent(
            text: text,
            attachments: attachments,
            mentionedUserIds: mentions,
            mentionedHere: mentionedHere,
            mentionedChannel: mentionedChannel,
            mentionedGroupIds: mentionedGroupIds,
            mentionedRoles: mentionedRoles,
            quotedMessageId: quotedMessageId,
            parentId: nil,
            showReplyInChannel: false,
            isSilent: silent,
            extraData: extraData
        )
        return try await scheduledMessagesRepository.update(id: id, content: content, scheduledAt: scheduledAt)
    }

    /// Changes when a scheduled message is sent. A failed scheduled message can not be changed: delete it and schedule a new one.
    ///
    /// The new date is sent to the server right after it is saved locally, see `ScheduledMessage.status`.
    ///
    /// - Parameters:
    ///   - id: The id of the scheduled message.
    ///   - scheduledAt: When to send the message, at most 120 days from now and not in the past. The server rounds it up to the
    ///   next whole minute, at least 1 minute from now.
    ///
    /// - Throws: An error while rescheduling the message locally, not an error of the server. Unlike `sendMessage`, it does
    /// not wait for the server: the server answers later, on the scheduled message, and a rejection sets
    /// `ScheduledMessage.status` to `.failed`, with the reason in `ScheduledMessage.failure`.
    /// - Returns: The rescheduled message.
    @discardableResult
    public func rescheduleMessage(id: String, scheduledAt: Date) async throws -> ScheduledMessage {
        try await scheduledMessagesRepository.reschedule(id: id, scheduledAt: scheduledAt)
    }

    /// Deletes a scheduled message, so it is never sent.
    ///
    /// The message is removed locally right away, also without a connection, and deleted on the server once connected.
    /// A message the server is already sending can still be sent.
    ///
    /// - Parameter id: The id of the scheduled message.
    ///
    /// - Throws: An error when the message could not be removed locally.
    public func deleteScheduledMessage(id: String) async throws {
        try await scheduledMessagesRepository.delete(id: id)
    }

    /// Sends a scheduled message right away.
    ///
    /// It is marked locally and sent once its local changes and attachments are on the server, so it is never sent
    /// with older content. The message is added to the channel when it is sent, which is reported by the
    /// `ScheduledMessageSentEvent`.
    ///
    /// - Parameter id: The id of the scheduled message.
    ///
    /// - Throws: An error when the message can't be sent, for example when its quoted message was deleted. It does not
    /// wait for the server: a rejection sets `ScheduledMessage.status` to `.failed`, with the reason in
    /// `ScheduledMessage.failure`.
    public func sendScheduledMessageNow(id: String) async throws {
        try await scheduledMessagesRepository.sendNow(id: id)
    }

    // MARK: - Sending and Listening to Events
    
    /// Subscribes to web-socket events of a single type which is a channel specific event in this channel.
    ///
    /// - Note: The handler is always called on the main thread.
    /// - Important: Subscribing to events not related to this channel, like ``ConnectionStatusUpdated``, does not trigger the handler.
    /// - SeeAlso: ``ChatClient.subscribe(toEvent:handler:)`` for subscribing to client events.
    ///
    /// - Parameters:
    ///   - event: The event type to subscribe to (e.g. ``MessageNewEvent``).
    ///   - handler: The handler closure which is called when the event happens.
    ///
    /// - Returns: A cancellable instance, which you use when you end the subscription. Deallocation of the result will tear down the subscription stream.
    public func subscribe<E>(
        toEvent event: E.Type,
        handler: @escaping @Sendable (E) -> Void
    ) -> AnyCancellable where E: Event {
        eventNotificationCenter.subscribe(
            to: event,
            handler: { [weak self] event in
                self?.dispatchSubscribeHandler(event, callback: handler)
            }
        )
    }
    
    /// Subscribes to all the web-socket events of this channel.
    ///
    /// - SeeAlso: ``ChatClient.subscribe(handler:)`` for subscribing to client events.
    ///
    /// - Parameter handler: The handler closure which is called when the event happens.
    ///
    /// - Returns: A cancellable instance, which you use when you end the subscription. Deallocation of the result will tear down the subscription stream.
    public func subscribe(_ handler: @escaping @Sendable (Event) -> Void) -> AnyCancellable {
        eventNotificationCenter.subscribe(
            handler: { [weak self] event in
                self?.dispatchSubscribeHandler(event, callback: handler)
            }
        )
    }
    
    /// Sends a custom event to the channel.
    ///
    /// Please refer to [Custom Events](https://getstream.io/chat/docs/ios-swift/custom_events/?language=swift) for additional details.
    ///
    /// - Parameter payload: The custom event payload to be sent.
    public func sendEvent<EventPayload>(_ payload: EventPayload) async throws where EventPayload: CustomEventPayload {
        try await eventSender.sendEvent(payload, to: cid)
    }
    
    // MARK: - Throttling and Slow Mode
    
    /// Enables slow mode which limits how often members can post new messages to the channel.
    ///
    /// Slow mode helps reduce noise on a channel by limiting users to a maximum of 1 message per cooldown interval.
    /// The cooldown interval is configurable and can be anything between 1 and 120 seconds. If you enable slow mode
    /// and set the cooldown interval to 30 seconds a user will be able to post at most 1 message every 30 seconds.
    ///
    /// - Note: Moderators and admins are not restricted by the cooldown period and can post messages as usual.
    /// - Note: When a user posts a message during the cooldown period, the API returns an error message. You can
    /// avoid hitting the APIs and instead show such limitation on the send message UI directly. When slow mode is
    /// enabled, channels include a `cooldown` field containing the current cooldown period in seconds.
    ///
    /// - Parameter cooldownDuration: The time interval in seconds in which a user will be able to post at most 1 message.
    ///
    /// - Throws: An error while communicating with the Stream API or when setting an invalid duration.
    public func enableSlowMode(cooldownDuration: Int) async throws {
        try await channelUpdater.enableSlowMode(cid: cid, cooldownDuration: cooldownDuration)
    }
    
    /// Disables slow mode which removes the limits of how often members can post new messages to the channel.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func disableSlowMode() async throws {
        try await channelUpdater.enableSlowMode(cid: cid, cooldownDuration: 0)
    }
    
    // MARK: - Truncating the Channel
    
    /// Truncates messages from the channel.
    ///
    /// Truncating the channel removes all of the messages but does not affect the channel data or channel members.
    ///
    /// - SeeAlso: If you want to delete both channel and message data then use the ``delete()`` method instead.
    ///
    /// - Parameters:
    ///   - systemMessage: A system message to be added after truncating the channel.
    ///   - hardDelete: If true, messages are deleted, otherwise messages are hidden. The default value is set to true.
    ///   - skipPush: If true, push notification is not sent to channel members, otherwise push notification is sent. The default value is set to false.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func truncate(
        systemMessage: String? = nil,
        hardDelete: Bool = true,
        skipPush: Bool = false
    ) async throws {
        try await truncate(
            systemMessage: systemMessage.map { SystemMessage(text: $0) },
            hardDelete: hardDelete,
            skipPush: skipPush
        )
    }

    /// Truncates messages from the channel.
    ///
    /// Truncating the channel removes all of the messages but does not affect the channel data or channel members.
    ///
    /// - SeeAlso: If you want to delete both channel and message data then use the ``delete()`` method instead.
    ///
    /// - Parameters:
    ///   - systemMessage: A system message to be added after truncating the channel, supporting extra data.
    ///   - hardDelete: If true, messages are deleted, otherwise messages are hidden. The default value is set to true.
    ///   - skipPush: If true, push notification is not sent to channel members, otherwise push notification is sent. The default value is set to false.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func truncate(
        systemMessage: SystemMessage?,
        hardDelete: Bool = true,
        skipPush: Bool = false
    ) async throws {
        try await channelUpdater.truncateChannel(
            cid: cid,
            skipPush: skipPush,
            hardDelete: hardDelete,
            systemMessage: systemMessage
        )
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
        guard await state.channel?.canSendTypingEvents ?? false else { return }
        try await typingEventsSender.keystroke(in: cid, parentMessageId: parentMessageId)
    }
    
    /// Sends a `typing.stop` event in this channel to the server.
    ///
    /// - Note: The stop typing event is automatically sent after a few seconds since the last keystroke. Use this method only when it is required to send the event at a different time.
    ///
    /// - Parameter parentMessageId: A message id of the message in a thread the user is replying to.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func stopTyping(parentMessageId: MessageId? = nil) async throws {
        guard await state.channel?.canSendTypingEvents ?? false else { return }
        try await typingEventsSender.stopTyping(in: cid, parentMessageId: parentMessageId)
    }
    
    // MARK: - Updating the Channel
    
    /// Updates the channel with a full update, which replaces the channel data.
    ///
    /// - Warning: The name, image and extra data are replaced with the passed values, and values that are not passed are **removed**.
    /// To change only specific fields and keep the rest, use ``updatePartial(name:imageURL:team:members:invites:filterTags:extraData:unsetProperties:)``.
    ///
    /// - Parameters:
    ///   - name: The name of the channel. Passing `nil` removes the current name.
    ///   - imageURL: The channel avatar URL. Passing `nil` removes the current image.
    ///   - team: Changing the team is not supported client-side and fails with an API error. Defaults to `nil`, which keeps the current team.
    ///   - members: A list of members for the channel.
    ///   - invites: A list of users who will get invites.
    ///   - filterTags: A list of tags to add to the channel.
    ///   - autoTranslationLanguages: The languages for automatically translating new messages. An empty set removes them.
    ///     Takes effect when automatic translation is enabled. Defaults to `nil`, which keeps the current languages.
    ///   - extraData: The extra data of the channel. Keys that are not passed are removed.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func update(
        name: String?,
        imageURL: URL?,
        team: String? = nil,
        members: Set<UserId> = [],
        invites: Set<UserId> = [],
        filterTags: Set<String> = [],
        autoTranslationLanguages: Set<TranslationLanguage>? = nil,
        extraData: [String: RawJSON] = [:]
    ) async throws {
        try await channelUpdater.update(
            cid: cid,
            name: name,
            imageURL: imageURL,
            team: team,
            members: members,
            invites: invites,
            filterTags: filterTags,
            autoTranslationLanguages: autoTranslationLanguages,
            extraData: extraData
        )
    }
    
    /// Updates only the passed channel fields and keeps the rest of the channel data.
    ///
    /// A partial update can be used to set and unset specific fields when it is necessary to retain additional
    /// custom data fields on the object (a patch style update). To replace all of the channel data instead,
    /// use ``update(name:imageURL:team:members:invites:filterTags:autoTranslationLanguages:extraData:)``.
    ///
    /// - Parameters:
    ///   - name: The name of the channel. Passing `nil` keeps the current name.
    ///   - imageURL: The channel avatar URL. Passing `nil` keeps the current image.
    ///   - team: Setting the team is not supported client-side and fails with an API error.
    ///   - members: A list of members for the channel.
    ///   - invites: A list of users who will get invites.
    ///   - filterTags: Replaces the channel's filter tags when not empty.
    ///   - extraData: Extra data keys to set. Other extra data keys are kept.
    ///   - unsetProperties: Custom fields to remove from the channel, such as extra data keys, `name` or `image`.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func updatePartial(
        name: String? = nil,
        imageURL: URL? = nil,
        team: String? = nil,
        members: [UserId] = [],
        invites: [UserId] = [],
        filterTags: Set<String> = [],
        extraData: [String: RawJSON] = [:],
        unsetProperties: [String] = []
    ) async throws {
        try await channelUpdater.updatePartial(
            cid: cid,
            name: name,
            imageURL: imageURL,
            team: team,
            members: Set(members),
            invites: Set(invites),
            filterTags: filterTags,
            extraData: extraData,
            unsetProperties: unsetProperties
        )
    }
    
    // MARK: - Uploading and Deleting Files
    
    /// Deletes the file associated with the given URL in the channel.
    ///
    /// - Parameter url: The URL of the file to be deleted.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func deleteFile(at url: URL) async throws {
        try await channelUpdater.deleteFile(in: cid, url: url.absoluteString)
    }
    
    /// Deletes the image associated with the given URL in the channel.
    ///
    /// - Parameter url: The URL of the image to be deleted.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func deleteImage(at url: URL) async throws {
        try await channelUpdater.deleteImage(in: cid, url: url.absoluteString)
    }
    
    /// Uploads the given file to CDN and returns an attachment containing the remote URL.
    ///
    /// - Note: The maximum file size is 100 MB.
    /// - Note: This functionality defaults to using the Stream CDN. The used CDN can be configured.
    ///
    /// - Parameters:
    ///   - localFileURL: The URL to a local file.
    ///   - type: The attachment type.
    ///   - progress: The uploading progress handler.
    ///
    /// - Throws: An error while communicating with the Stream API.
    /// - Returns: Returns an uploaded attachment containing the remote url and the attachment metadata.
    public func uploadAttachment(
        with localFileURL: URL,
        type: AttachmentType,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> UploadedAttachment {
        try await channelUpdater.uploadFile(
            type: type,
            localFileURL: localFileURL,
            cid: cid,
            progress: progress
        )
    }
    
    // MARK: - Watcher Pagination
    
    /// Loads watchers for the specified pagination parameters and updates ``ChatState/watchers``.
    ///
    /// - Parameter pagination: The pagination configuration which includes a limit and a cursor or an offset.
    ///
    /// - Throws: An error while communicating with the Stream API.
    /// - Returns: An array of watchers for the pagination.
    @discardableResult public func loadWatchers(with pagination: Pagination) async throws -> [ChatUser] {
        try await channelUpdater.channelWatchers(for: .init(cid: cid, pagination: pagination))
    }

    /// Loads more watchers and updates ``ChatState/watchers``.
    ///
    /// - Parameter limit: The limit for the page size. The default limit is 30.
    ///
    /// - Throws: An error while communicating with the Stream API.
    /// - Returns: An array of loaded watchers.
    @discardableResult public func loadMoreWatchers(limit: Int? = nil) async throws -> [ChatUser] {
        let count = await state.watchers.count
        let pagination = Pagination(pageSize: limit ?? .channelWatchersPageSize, offset: count)
        return try await loadWatchers(with: pagination)
    }
}

// MARK: - Internal

extension Chat {
    @MainActor var cid: ChannelId {
        get throws {
            guard let cid = state.cid else { throw ClientError.ChannelNotCreatedYet() }
            return cid
        }
    }
    
    func dispatchSubscribeHandler<E>(_ event: E, callback: @escaping @Sendable (E) -> Void) where E: Event {
        Task.mainActor {
            guard let cid = try? self.cid else { return }
            guard PersistentEventNotificationCenter.channelFilter(cid: cid, event: event) else { return }
            callback(event)
        }
    }
    
    var memberList: MemberList {
        get async throws {
            guard let memberList = await state.memberList else { throw ClientError.ChannelNotCreatedYet() }
            return memberList
        }
    }
    
    var readStateHandler: ReadStateHandler {
        get async throws {
            guard let handler = await state.readStateHandler else { throw ClientError.ChannelNotCreatedYet() }
            return handler
        }
    }
    
    func waitForMessageEditor(messageId: MessageId) async throws -> ChatMessage {
        let messageEditor = try client.backgroundWorker(of: MessageEditor.self)
        return try await messageEditor.waitForAPIRequest(messageId: messageId)
    }
    
    func waitForMessageSender(messageId: MessageId) async throws -> ChatMessage {
        let messageSender = try client.backgroundWorker(of: MessageSender.self)
        return try await messageSender.waitForAPIRequest(messageId: messageId)
    }
}

// MARK: - Environment

extension Chat {
    struct Environment: Sendable {
        var chatStateBuilder: @Sendable @MainActor (
            _ channelQuery: ChannelQuery,
            _ messageOrder: MessageOrdering,
            _ memberSorting: [Sorting<ChannelMemberListSortingKey>],
            _ channelUpdater: ChannelUpdater,
            _ client: ChatClient,
            _ environment: Chat.Environment
        ) -> ChatState = { @MainActor in
            ChatState(
                channelQuery: $0,
                messageOrder: $1,
                memberSorting: $2,
                channelUpdater: $3,
                client: $4,
                environment: $5
            )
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

        var eventSenderBuilder: @Sendable (
            _ database: DatabaseContainer,
            _ apiClient: APIClient
        ) -> EventSender = { EventSender(database: $0, apiClient: $1) }
        
        var memberUpdaterBuilder: @Sendable (
            _ database: DatabaseContainer,
            _ apiClient: APIClient
        ) -> ChannelMemberUpdater = { ChannelMemberUpdater(database: $0, apiClient: $1) }

        var messageUpdaterBuilder: @Sendable (
            _ isLocalStorageEnabled: Bool,
            _ messageRepository: MessageRepository,
            _ database: DatabaseContainer,
            _ apiClient: APIClient
        ) -> MessageUpdater = {
            MessageUpdater(
                isLocalStorageEnabled: $0,
                messageRepository: $1,
                database: $2,
                apiClient: $3
            )
        }
        
        var readStateHandlerBuilder: @Sendable (
            _ authenticationRepository: AuthenticationRepository,
            _ channelUpdater: ChannelUpdater,
            _ messageRepository: MessageRepository,
            _ config: ChatClientConfig
        ) -> ReadStateHandler = {
            ReadStateHandler(
                authenticationRepository: $0,
                channelUpdater: $1,
                messageRepository: $2,
                config: $3
            )
        }
        
        var scheduledMessagesRepositoryBuilder: @Sendable (
            _ database: DatabaseContainer,
            _ apiClient: APIClient
        ) -> ScheduledMessagesRepository = { ScheduledMessagesRepository(database: $0, apiClient: $1) }

        var typingEventsSenderBuilder: @Sendable (
            _ database: DatabaseContainer,
            _ apiClient: APIClient
        ) -> TypingEventsSender = { TypingEventsSender(database: $0, apiClient: $1) }
    }
}
