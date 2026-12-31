//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import CoreData

extension NSManagedObjectContext: DatabaseSession {
    private static let chatClientConfigKey = "io.getStream.StreamChat.config.key"

    var chatClientConfig: ChatClientConfig? {
        nonisolated(unsafe) var config: ChatClientConfig?
        performAndWait {
            config = userInfo[Self.chatClientConfigKey] as? ChatClientConfig
        }
        return config
    }

    func setChatClientConfig(_ config: ChatClientConfig) {
        performAndWait {
            userInfo[Self.chatClientConfigKey] = config
        }
    }
}

protocol UserDatabaseSession {
    /// Saves the provided payload to the DB. Return's the matching `UserDTO` if the save was successful. Throws an error
    /// if the save fails.
    @discardableResult
    func saveUser(payload: UserPayload, query: UserListQuery?, cache: PreWarmedCache?) throws -> UserDTO

    /// Saves the provided response to the DB. Return's the matching `UserDTO` if the save was successful. Throws an error
    /// if the save fails.
    @discardableResult
    func saveUser(fullResponse: FullUserResponse, query: UserListQuery?, cache: PreWarmedCache?) throws -> UserDTO

    /// Saves the provided response to the DB. Return's the matching `UserDTO` if the save was successful. Throws an error
    /// if the save fails.
    @discardableResult
    func saveUser(ownResponse: OwnUserResponse) throws -> UserDTO

    /// Saves the provided payload to the DB. Return's the matching `UserDTO`s  if the save was successful. Ignores unsaved elements.
    @discardableResult
    func saveUsers(payload: QueryUsersResponse, query: UserListQuery?) -> [UserDTO]

    /// Saves the provided query to the DB. Return's the matching `UserListQueryDTO` if the save was successful. Throws an error
    /// if the save fails.
    @discardableResult
    func saveQuery(query: UserListQuery) throws -> UserListQueryDTO?

    /// Load user list query with the given hash.
    /// - Returns: The query hash.
    func userListQuery(filterHash: String) -> UserListQueryDTO?

    /// Fetches `UserDTO` with the given `id` from the DB. Returns `nil` if no `UserDTO` matching the `id` exists.
    func user(id: UserId) -> UserDTO?

    /// Removes the specified query from DB.
    func deleteQuery(_ query: UserListQuery)
}

protocol CurrentUserDatabaseSession {
    /// Saves the provided payload to the DB. Return's a `CurrentUserDTO` if the save was successful. Throws an error
    /// if the save fails.
    @discardableResult
    func saveCurrentUser(payload: OwnUserResponse) throws -> CurrentUserDTO

    /// Saves the provided response to the DB. Return's a `CurrentUserDTO` if the save was successful. Throws an error
    /// if the save fails.
    @discardableResult
    func saveCurrentUser(fullResponse: FullUserResponse) throws -> CurrentUserDTO

    /// Updates the `CurrentUserDTO` with the provided unread.
    /// If there is no current user, the error will be thrown.
    func saveCurrentUserUnreadCount(count: UnreadCountPayload) throws

    /// Merges per-group unread channel counts into `CurrentUserDTO.unreadChannelCountsByGroup`.
    /// Keys present in the input replace existing values; keys absent are left untouched.
    func mergeCurrentUserUnreadChannelCountsByGroup(_ unreadChannelCountsByGroup: [String: Int]) throws

    /// Adjusts `CurrentUserDTO.unreadChannelCountsByGroup[groupKey]` by `delta`, flooring at 0.
    func adjustUnreadChannelCount(forGroup groupKey: String, by delta: Int)

    func updateFilteredGroupUnreadChannelCounts(for queries: [ChannelListQueryDTO])

    /// Adds the provided muted users to `CurrentUserDTO.mutedUsers`.
    /// If there's no current user set, an error will be thrown.
    @discardableResult
    func saveCurrentUserMutedUsers(_ mutedUsers: [MutedUserPayload]) throws -> [UserDTO]

    /// Updates the `CurrentUserDTO.devices` with the provided devices.
    /// If there's no current user set, an error will be thrown.
    @discardableResult
    func saveCurrentUserDevices(_ devices: [Device], clearExisting: Bool) throws -> [DeviceDTO]

    /// Saves the `currentDevice` for current user.
    func saveCurrentDevice(_ deviceId: String) throws

    /// Saves the push preference for the given id.
    /// - Parameters:
    ///   - id: The channel ID or the currentUser ID.
    ///   - payload: The push preference.
    @discardableResult
    func savePushPreference(id: String, payload: PushPreference) throws -> PushPreferenceDTO

    /// Removes the device with the given id from DB.
    func deleteDevice(id: DeviceId)

    /// Returns `CurrentUserDTO` from the DB. Returns `nil` if no `CurrentUserDTO` exists.
    var currentUser: CurrentUserDTO? { get }
    
    /// Removes the current user from DB.
    func deleteCurrentUser()
}

extension CurrentUserDatabaseSession {
    @discardableResult
    func saveCurrentUserDevices(_ devices: [Device]) throws -> [DeviceDTO] {
        try saveCurrentUserDevices(devices, clearExisting: false)
    }
}

protocol MessageDatabaseSession {
    /// Creates a new `MessageDTO` object in the database. Throws an error if the message fails to be created.
    @discardableResult
    func createNewMessage(
        in cid: ChannelId,
        messageId: MessageId?,
        text: String,
        pinning: MessagePinning?,
        command: String?,
        arguments: String?,
        parentMessageId: MessageId?,
        attachments: [AnyAttachmentPayload],
        mentionedUserIds: [UserId],
        showReplyInChannel: Bool,
        isSilent: Bool,
        isSystem: Bool,
        quotedMessageId: MessageId?,
        createdAt: Date?,
        skipPush: Bool,
        skipEnrichUrl: Bool,
        poll: PollPayload?,
        location: NewLocationInfo?,
        restrictedVisibility: [UserId],
        extraData: [String: RawJSON]
    ) throws -> MessageDTO

    /// Creates a draft message in the database.
    func createNewDraftMessage(
        in cid: ChannelId,
        text: String,
        command: String?,
        arguments: String?,
        parentMessageId: MessageId?,
        attachments: [AnyAttachmentPayload],
        mentionedUserIds: [UserId],
        showReplyInChannel: Bool,
        isSilent: Bool,
        quotedMessageId: MessageId?,
        extraData: [String: RawJSON]
    ) throws -> MessageDTO

    /// Saves the provided messages list payload to the DB. Return's the matching `MessageDTO`s if the save was successful.
    /// Ignores messages that failed to be saved
    ///
    /// The `syncOwnReactions` should be set to `true` when the payload comes from an API response and `false` when the payload
    /// is received via WS events. For performance reasons the API does not populate the `message.own_reactions` when sending events
    @discardableResult
    func saveMessages(_ messages: [MessageResponse], syncOwnReactions: Bool) -> [MessageDTO]

    /// Saves a message into the local DB.
    /// - Parameters:
    ///   - payload: The message payload
    ///   - syncOwnReactions: Whether to sync own reactions. It should be set to `true` when the payload comes from an API response and `false` when the payload is received via WS events. For performance reasons the API
    ///   does not populate the `message.own_reactions` when sending events
    ///   - skipDraftUpdate: Whether to skip draft update. This is used when saving quoted and parent messages from
    ///   saveDraftMessage function to avoid an infinite loop since saving the draft would be called again.
    ///   - cache: The pre-warmed cache.
    @discardableResult
    func saveMessage(
        payload: MessageResponse,
        syncOwnReactions: Bool,
        skipDraftUpdate: Bool,
        cache: PreWarmedCache?
    ) throws -> MessageDTO

    /// Saves the provided draft message payload to the DB. Return's the matching `MessageDTO` if the save was successful.
    /// Throws an error if the save fails.
    @discardableResult
    func saveDraftMessage(
        payload: DraftPayload,
        for cid: ChannelId,
        cache: PreWarmedCache?
    ) throws -> MessageDTO

    /// Saves a message into the local DB.
    /// - Parameters:
    ///   - payload: The message payload
    ///   - channelDTO: The channel dto.
    ///   - syncOwnReactions: Whether to sync own reactions. It should be set to `true` when the payload comes from an API response and `false` when the payload is received via WS events. For performance reasons the API
    ///   does not populate the `message.own_reactions` when sending events
    ///   - skipDraftUpdate: Whether to skip draft update. This is used when saving quoted and parent messages from
    ///   saveDraftMessage function to avoid an infinite loop since saving the draft would be called again.
    ///   - cache: The pre-warmed cache.
    @discardableResult
    func saveMessage(
        payload: MessageResponse,
        channelDTO: ChannelDTO,
        syncOwnReactions: Bool,
        skipDraftUpdate: Bool,
        cache: PreWarmedCache?
    ) throws -> MessageDTO

    @discardableResult
    func saveMessage(payload: SearchResultMessage, for query: MessageSearchQuery, cache: PreWarmedCache?) throws -> MessageDTO

    func addReaction(
        to messageId: MessageId,
        type: MessageReactionType,
        score: Int,
        enforceUnique: Bool,
        extraData: [String: RawJSON],
        localState: LocalReactionState?
    ) throws -> MessageReactionDTO

    func removeReaction(from messageId: MessageId, type: MessageReactionType, on version: String?) throws -> MessageReactionDTO?

    /// Pins the provided message
    /// - Parameters:
    ///   - message: The DTO to be pinned
    ///   - pinning: The pinning information, including the expiration.
    func pin(message: MessageDTO, pinning: MessagePinning) throws

    /// Unpins the provided message
    /// - Parameter message: The DTO to be unpinned
    func unpin(message: MessageDTO)

    /// Fetches `MessageDTO` with the given `id` from the DB. Returns `nil` if no `MessageDTO` matching the `id` exists.
    func message(id: MessageId) -> MessageDTO?

    /// Checks if a message exists without fetching the object
    func messageExists(id: MessageId) -> Bool

    /// Deletes the provided dto from a database
    /// - Parameter message: The DTO to be deleted
    func delete(message: MessageDTO)

    /// Deletes a mute.
    func delete(mute: ChannelMuteDTO)

    /// Fetches `MessageReactionDTO` for the given `messageId`, `userId`, and `type` from the DB.
    /// Returns `nil` if there is no matching `MessageReactionDTO`.
    func reaction(messageId: MessageId, userId: UserId, type: MessageReactionType) -> MessageReactionDTO?

    /// Saves the provided reactions payload to the DB. Ignores reactions that cannot be saved
    /// returns saved `MessageReactionDTO` entities.
    @discardableResult
    func saveReactions(payload: MessageReactionsPayload, query: ReactionListQuery?) -> [MessageReactionDTO]

    /// Saves the provided reaction payload to the DB. Throws an error if the save fails
    /// else returns saved `MessageReactionDTO` entity.
    @discardableResult
    func saveReaction(
        payload: MessageReactionPayload,
        query: ReactionListQuery?,
        cache: PreWarmedCache?
    ) throws -> MessageReactionDTO

    @discardableResult
    func saveQuery(query: ReactionListQuery) throws -> ReactionListQueryDTO?

    /// Deletes the provided dto from a database
    /// - Parameter reaction: The DTO to be deleted
    func delete(reaction: MessageReactionDTO)

    /// Saves the message results from the search payload to the DB. Return's the `MessageDTO`s if the save was successful.
    /// Ignores messages that could not be saved
    @discardableResult
    func saveMessageSearch(payload: SearchResponse, for query: MessageSearchQuery) -> [MessageDTO]

    /// Changes the state to `.pendingSend` for all messages in `.sending` state. This method is expected to be used at the beginning of the session
    /// to avoid those from being stuck there in limbo.
    /// Messages can get stuck in `.sending` state if the network request to send them takes to much, and the app is backgrounded or killed.
    func rescueMessagesStuckInSending()
    
    func loadMessages(
        from fromIncludingDate: Date,
        to toIncludingDate: Date,
        in cid: ChannelId,
        sortAscending: Bool
    ) throws -> [MessageDTO]
    
    func loadReplies(
        from fromIncludingDate: Date,
        to toIncludingDate: Date,
        in messageId: MessageId,
        sortAscending: Bool
    ) throws -> [MessageDTO]
}

extension MessageDatabaseSession {
    /// Creates a new `MessageDTO` object in the database. Throws an error if the message fails to be created.
    @discardableResult
    func createNewMessage(
        in cid: ChannelId,
        messageId: MessageId?,
        text: String,
        pinning: MessagePinning?,
        quotedMessageId: MessageId?,
        isSilent: Bool = false,
        isSystem: Bool,
        skipPush: Bool,
        skipEnrichUrl: Bool,
        attachments: [AnyAttachmentPayload] = [],
        mentionedUserIds: [UserId] = [],
        pollPayload: PollPayload? = nil,
        restrictedVisibility: [UserId] = [],
        extraData: [String: RawJSON] = [:]
    ) throws -> MessageDTO {
        try createNewMessage(
            in: cid,
            messageId: messageId,
            text: text,
            pinning: pinning,
            command: nil,
            arguments: nil,
            parentMessageId: nil,
            attachments: attachments,
            mentionedUserIds: mentionedUserIds,
            showReplyInChannel: false,
            isSilent: isSilent,
            isSystem: isSystem,
            quotedMessageId: quotedMessageId,
            createdAt: nil,
            skipPush: skipPush,
            skipEnrichUrl: skipEnrichUrl,
            poll: pollPayload,
            location: nil,
            restrictedVisibility: restrictedVisibility,
            extraData: extraData
        )
    }
}

protocol MessageSearchDatabaseSession {
    func saveQuery(query: MessageSearchQuery) -> MessageSearchQueryDTO

    func deleteQuery(_ query: MessageSearchQuery)
}

protocol ChannelDatabaseSession {
    /// Creates `ChannelDTO` objects for the given channel payloads and `query`. ignores items that could not be saved
    @discardableResult
    func saveChannelList(
        payload: ChannelListPayload,
        query: ChannelListQuery?
    ) -> [ChannelDTO]

    /// Creates a new `ChannelDTO` object in the database with the given `payload` and `query`.
    @discardableResult
    func saveChannel(
        payload: ChannelPayload,
        query: ChannelListQuery?,
        cache: PreWarmedCache?
    ) throws -> ChannelDTO

    /// Creates a new `ChannelDTO` object in the database with the given `payload` and `query`.
    @discardableResult
    func saveChannel(
        payload: ChannelDetailPayload,
        query: ChannelListQuery?,
        cache: PreWarmedCache?
    ) throws -> ChannelDTO

    /// Loads the `ChannelListQueryDTO` corresponding to the given `ChannelListQuery`.
    /// Lookup uses `query.queryHash` — `groupKey` when set, otherwise `filter.filterHash`.
    /// - Parameter query: The channel list query.
    func channelListQuery(_ query: ChannelListQuery) -> ChannelListQueryDTO?

    /// Returns the query with persisted predefined filter/sort applied.
    /// `nil` when the input has no `predefinedFilter` or no cached DTO exists.
    func loadPredefinedFilter(for query: ChannelListQuery) -> ChannelListQuery?

    /// Loads all channel list queries from the database.
    /// - Returns: The array of channel list queries.
    func loadAllChannelListQueries() -> [ChannelListQueryDTO]

    func loadFilteredGroupChannelListQueries() -> [ChannelListQueryDTO]

    func unlinkGroupedChannels(in groupKey: String) throws

    func canLinkChannel(_ channel: ChannelDTO, toGroup groupKey: String) throws -> Bool
    
    @discardableResult
    func saveQuery(query: ChannelListQuery, predefinedFilter: PredefinedFilterPayload?) -> ChannelListQueryDTO

    /// Fetches `ChannelDTO` with the given `cid` from the database.
    func channel(cid: ChannelId) -> ChannelDTO?

    /// Removes channel list query from database.
    func delete(query: ChannelListQuery)

    /// Removes a list of channels based on their id
    func removeChannels(cids: Set<ChannelId>)

    /// Delete the draft message.
    func deleteDraftMessage(in cid: ChannelId, threadId: MessageId?)
}

extension ChannelDatabaseSession {
    @discardableResult
    func saveQuery(query: ChannelListQuery) -> ChannelListQueryDTO {
        saveQuery(query: query, predefinedFilter: nil)
    }
}

protocol ChannelReadDatabaseSession {
    /// Creates a new `ChannelReadDTO` object in the database. Throws an error if the ChannelRead fails to be created.
    @discardableResult
    func saveChannelRead(
        payload: ChannelReadPayload,
        for cid: ChannelId,
        cache: PreWarmedCache?
    ) throws -> ChannelReadDTO

    /// Creates (if doesn't exist) and fetches  `ChannelReadDTO` with the given `cid` and `userId`
    /// from the DB.
    func loadOrCreateChannelRead(cid: ChannelId, userId: UserId) -> ChannelReadDTO?

    /// Fetches `ChannelReadDTO` with the given `cid` and `userId` from the DB.
    /// Returns `nil` if no `ChannelReadDTO` matching the `cid` and `userId`  exists.
    func loadChannelRead(cid: ChannelId, userId: UserId) -> ChannelReadDTO?

    /// Fetches `ChannelReadDTO`entities for the given `userId` from the DB.
    func loadChannelReads(for userId: UserId) -> [ChannelReadDTO]

    /// Sets the channel `cid` as read for `userId`
    func markChannelAsRead(cid: ChannelId, userId: UserId, at: Date)

    /// Sets the channel `cid` as unread for `userId` starting from the message id or timestamp.
    /// Uses `lastReadAt` and `unreadMessagesCount` if passed, otherwise it calculates it.
    func markChannelAsUnread(
        for cid: ChannelId,
        userId: UserId,
        from request: MarkUnreadRequest,
        lastReadMessageId: MessageId?,
        lastReadAt: Date?,
        unreadMessagesCount: Int?
    )

    /// Removes the read object of the given user in the given channel if it exists.
    /// - Parameters:
    ///   - cid: The channel identifier which should be marked as unread.
    ///   - userId: The user identifier who's read should be removed.
    func markChannelAsUnread(cid: ChannelId, by userId: UserId)

    func clearSoftUnread(for cid: ChannelId, userId: UserId)

    /// Applies the changes to the read and, for the current user, updates the unread channel counts of filtered groups.
    func updateChannelRead(_ read: ChannelReadDTO, changes: (ChannelReadDTO) -> Void)
}

protocol ChannelMuteDatabaseSession {
    /// Creates a new `ChannelMuteDTO` object in the database. Throws an error if the `ChannelMuteDTO` fails to be created.
    @discardableResult
    func saveChannelMute(payload: MutedChannelPayload) throws -> ChannelMuteDTO
}

protocol MemberDatabaseSession {
    /// Creates a new `MemberDTO` object in the database with the given `payload` in the channel with `channelId`.
    @discardableResult
    func saveMember(
        payload: MemberPayload,
        channelId: ChannelId,
        query: ChannelMemberListQuery?,
        cache: PreWarmedCache?
    ) throws -> MemberDTO

    /// Creates new `MemberDTO` objects in the database with the given `response` in the channel with `channelId`.
    @discardableResult
    func saveMembers(
        response: MembersResponse,
        channelId: ChannelId,
        query: ChannelMemberListQuery?
    ) -> [MemberDTO]

    /// Fetches `MemberDTO`entity for the given `userId` and `cid`.
    func member(userId: UserId, cid: ChannelId) -> MemberDTO?

    /// Saves slim channel-member info for the given user in the channel with `cid`.
    @discardableResult
    func saveMemberInfo(
        payload: MemberInfoPayload,
        userId: UserId,
        cid: ChannelId,
        cache: PreWarmedCache?
    ) -> MemberInfoDTO
}

protocol MemberListQueryDatabaseSession {
    /// Fetches `MemberListQueryDatabaseSession` entity for the given `filterHash`.
    func channelMemberListQuery(queryHash: String) -> ChannelMemberListQueryDTO?

    /// Creates a new `MemberListQueryDatabaseSession` object in the database based in the given `ChannelMemberListQuery`.
    @discardableResult
    func saveQuery(_ query: ChannelMemberListQuery) throws -> ChannelMemberListQueryDTO
}

protocol AttachmentDatabaseSession {
    /// Fetches `AttachmentDTO`entity for the given `id`.
    func attachment(id: AttachmentId) -> AttachmentDTO?

    /// Creates a new `AttachmentDTO` object in the database with the given `payload` for the message
    /// with the given `messageId` in the channel with the given `cid`.
    @discardableResult
    func saveAttachment(
        payload: MessageAttachmentPayload,
        id: AttachmentId
    ) throws -> AttachmentDTO

    /// Creates a new `AttachmentDTO` object in the database from the given model for the message
    /// with the given `messageId` in the channel with the given `cid`.
    @discardableResult
    func createNewAttachment(
        attachment: AnyAttachmentPayload,
        id: AttachmentId
    ) throws -> AttachmentDTO

    /// Deletes the provided dto from a database
    /// - Parameter attachment: The DTO to be deleted
    func delete(attachment: AttachmentDTO)
    
    /// All the attachments with the local status being downloaded.
    func allLocallyDownloadedAttachments() -> [AttachmentDTO]
}

protocol QueuedRequestDatabaseSession {
    func allQueuedRequests() -> [QueuedRequestDTO]
    func deleteQueuedRequest(id: String)
}

protocol ThreadDatabaseSession {
    /// Loads the thread with the given parentMessageId in case it is available locally.
    func thread(
        parentMessageId: MessageId,
        cache: PreWarmedCache?
    ) -> ThreadDTO?

    /// Creates `ThreadDTO` objects for the given thread payloads.
    @discardableResult
    func saveThreadList(payload: QueryThreadsResponse) -> [ThreadDTO]
    
    /// Creates a new `ThreadDTO` object in the database with the given `payload`.
    @discardableResult
    func saveThread(
        payload: ThreadStateResponse,
        cache: PreWarmedCache?
    ) throws -> ThreadDTO

    /// Updates the thread with partial thread information.
    @discardableResult
    func saveThread(partialPayload: ThreadResponse) throws -> ThreadDTO?

    /// Creates a new `ThreadParticipantDTO` object in the database with the given `payload`.
    @discardableResult
    func saveThreadParticipant(
        payload: ThreadParticipantPayload,
        threadId: String,
        cache: PreWarmedCache?
    ) throws -> ThreadParticipantDTO

    /// Cleans all the threads in the database.
    func deleteAllThreads() throws

    /// Deletes a thread.
    func delete(thread: ThreadDTO)
}

protocol ThreadReadDatabaseSession {
    /// Creates a new `ThreadReadDTO` object in the database with the given `payload`.
    @discardableResult
    func saveThreadRead(
        payload: ReadStateResponse,
        parentMessageId: String,
        cache: PreWarmedCache?
    ) throws -> ThreadReadDTO

    /// Fetches `ThreadReadDTO` with the given `parentMessageId` and `userId` from the DB.
    func loadThreadRead(parentMessageId: MessageId, userId: String) -> ThreadReadDTO?

    /// Fetches `ThreadReadDTO`entities for the given `userId` from the DB.
    func loadThreadReads(for userId: UserId) -> [ThreadReadDTO]

    /// Increments the thread unread count for the given user id.
    @discardableResult
    func incrementThreadUnreadCount(parentMessageId: MessageId, for userId: String) -> ThreadReadDTO?

    /// Sets the thread with `parentMessageId` as read for `userId`
    func markThreadAsRead(parentMessageId: MessageId, userId: UserId, at readAt: Date)

    /// Marks the whole thread as unread.
    func markThreadAsUnread(
        for parentMessageId: MessageId,
        userId: UserId
    )
}

protocol UserGroupDatabaseSession {
    /// Saves a user group with the provided model.
    @discardableResult
    func saveUserGroup(payload: UserGroup) throws -> UserGroupDTO

    /// Saves a user group member with the provided model.
    @discardableResult
    func saveUserGroupMember(payload: UserGroupMember) throws -> UserGroupMemberDTO

    /// Deletes a user group with the provided identifier.
    func deleteUserGroup(id: String)
}

protocol ReminderDatabaseSession {
    /// Saves a reminder with the provided payload.
    /// - Parameters:
    ///   - payload: The `ReminderPayload` containing the details of the reminder to be saved.
    ///   - cache: An optional `PreWarmedCache` to optimize the save operation.
    /// - Returns: A `MessageReminderDTO` representing the saved reminder.
    /// - Throws: An error if the save operation fails.
    @discardableResult
    func saveReminder(
        payload: ReminderPayload,
        cache: PreWarmedCache?
    ) throws -> MessageReminderDTO
    
    /// Deletes a reminder for the specified message ID.
    func deleteReminder(messageId: MessageId)
}

protocol ScheduledMessageDatabaseSession {
    /// Creates a scheduled message locally, which is sent to the server once its attachments are uploaded.
    @discardableResult
    func createNewScheduledMessage(
        id: String,
        cid: ChannelId,
        content: ScheduledMessageContent,
        scheduledAt: Date
    ) throws -> ScheduledMessageDTO

    /// Changes a scheduled message locally, which is synced with the server once its attachments are uploaded.
    @discardableResult
    func updateScheduledMessage(
        id: String,
        content: ScheduledMessageContent?,
        scheduledAt: Date?
    ) throws -> ScheduledMessageDTO

    func scheduledMessagesUsage(cid: ChannelId) throws -> ScheduledMessagesUsage

    /// Creates or updates a scheduled message with the provided payload.
    ///
    /// The content is kept when it has local changes that are not on the server yet.
    @discardableResult
    func saveScheduledMessage(payload: ScheduledMessageResponse) throws -> ScheduledMessageDTO

    /// Returns the scheduled message with the specified id, if it exists.
    func scheduledMessage(id: String) -> ScheduledMessageDTO?

    /// Deletes the scheduled message with the specified id.
    func deleteScheduledMessage(id: String)

    /// Saves the scheduled messages of a channel query, which are all the scheduled messages of the channel.
    func saveScheduledMessages(payload: [ScheduledMessageResponse], cid: ChannelId)

    /// Deletes the scheduled messages missing from the whole list of the server, except the ones that are not on the server yet.
    func deleteScheduledMessages(notIn ids: Set<String>, cid: ChannelId?)

    /// Changes the state to `.pendingSync` for all scheduled messages in `.syncing` state, at the beginning of the session.
    /// They get stuck there when the app is killed while their changes are sent to the server.
    func rescueScheduledMessagesStuckInSyncing()

    /// Uploads again the attachments of the scheduled messages whose upload failed without a connection. The messages
    /// stay pending meanwhile, and are sent once their attachments are uploaded.
    func restartFailedUploadsOfPendingScheduledMessages()

    /// Deletes again on the server the scheduled messages whose delete the server rejected.
    func restartFailedScheduledMessageDeletes()
}

protocol PollDatabaseSession {
    /// Saves a poll with the provided payload.
    /// - Parameters:
    ///   - payload: The `PollPayload` containing the details of the poll to be saved.
    ///   - cache: An optional `PreWarmedCache` to optimize the save operation.
    ///   - fromEvent: Whether the payload comes from an event, in which case `ownVotes` is ignored.
    /// - Returns: A `PollDTO` representing the saved poll.
    /// - Throws: An error if the save operation fails.
    @discardableResult
    func savePoll(payload: PollPayload, cache: PreWarmedCache?, fromEvent: Bool) throws -> PollDTO

    @discardableResult
    func savePolls(payload: QueryPollsResponse, query: PollListQuery) -> [PollDTO]
    
    /// Saves a list of poll votes with the provided payload.
    /// - Parameters:
    ///   - payload: The `PollVoteListResponse` containing the details of the poll votes to be saved.
    ///   - query: An optional `PollVoteListQuery` to specify the query parameters.
    ///   - cache: An optional `PreWarmedCache` to optimize the save operation.
    /// - Returns: An array of `PollVoteDTO` representing the saved poll votes.
    /// - Throws: An error if the save operation fails.
    @discardableResult
    func savePollVotes(
        payload: PollVoteListResponse,
        query: PollVoteListQuery?,
        cache: PreWarmedCache?
    ) throws -> [PollVoteDTO]
    
    /// Saves a poll vote with the provided payload.
    /// - Parameters:
    ///   - payload: The `PollVotePayload` containing the details of the poll vote to be saved.
    ///   - query: An optional `PollVoteListQuery` to specify the query parameters.
    ///   - cache: An optional `PreWarmedCache` to optimize the save operation.
    /// - Returns: A `PollVoteDTO` representing the saved poll vote.
    /// - Throws: An error if the save operation fails.
    @discardableResult
    func savePollVote(
        payload: PollVotePayload,
        query: PollVoteListQuery?,
        cache: PreWarmedCache?
    ) throws -> PollVoteDTO
    
    /// Saves a poll vote with the specified parameters.
    /// - Parameters:
    ///   - pollId: The ID of the poll.
    ///   - optionId: The ID of the poll option.
    ///   - answerText: An optional text answer for the poll vote.
    ///   - userId: An optional ID of the user.
    ///   - query: An optional `PollVoteListQuery` to specify the query parameters.
    /// - Returns: A `PollVoteDTO` representing the saved poll vote.
    /// - Throws: An error if the save operation fails.
    @discardableResult
    func savePollVote(
        voteId: String?,
        pollId: String,
        optionId: String?,
        answerText: String?,
        userId: String?,
        query: PollVoteListQuery?
    ) throws -> PollVoteDTO
    
    /// Retrieves a poll by its ID.
    /// - Parameter id: The ID of the poll to retrieve.
    /// - Returns: A `PollDTO` representing the poll, or `nil` if the poll is not found.
    /// - Throws: An error if the retrieval operation fails.
    func poll(id: String) throws -> PollDTO?
    
    /// Retrieves a poll option by its ID and poll ID.
    /// - Parameters:
    ///   - id: The ID of the poll option to retrieve.
    ///   - pollId: The ID of the poll containing the option.
    /// - Returns: A `PollOptionDTO` representing the poll option, or `nil` if the option is not found.
    /// - Throws: An error if the retrieval operation fails.
    func option(id: String, pollId: String) throws -> PollOptionDTO?
    
    /// Retrieves a poll vote by its ID and poll ID.
    /// - Parameters:
    ///   - id: The ID of the poll vote to retrieve.
    ///   - pollId: The ID of the poll containing the vote.
    /// - Returns: A `PollVoteDTO` representing the poll vote, or `nil` if the vote is not found.
    /// - Throws: An error if the retrieval operation fails.
    func pollVote(id: String, pollId: String) throws -> PollVoteDTO?
    
    /// Retrieves all poll votes for a specific user and poll.
    /// - Parameters:
    ///   - userId: The ID of the user whose votes are to be retrieved.
    ///   - pollId: The ID of the poll containing the votes.
    /// - Returns: An array of `PollVoteDTO` representing the user's poll votes.
    /// - Throws: An error if the retrieval operation fails.
    func pollVotes(for userId: String, pollId: String) throws -> [PollVoteDTO]
    
    /// Deletes a poll.
    /// - Parameter pollId: The ID of the poll to delete.
    /// - Returns: The deleted poll.
    /// - Throws: An error if the deletion operation fails.
    func deletePoll(pollId: String) throws -> PollDTO?
    
    func deletePollOption(id: String, pollId: String) throws

    @discardableResult
    func savePollOption(payload: PollOptionPayload, pollId: String, cache: PreWarmedCache?) throws -> PollOptionDTO

    /// Removes a poll vote by its ID and poll ID.
    /// - Parameters:
    ///   - id: The ID of the poll vote to remove.
    ///   - pollId: The ID of the poll containing the vote.
    /// - Returns: The deleted vote.
    /// - Throws: An error if the removal operation fails.
    func removePollVote(with id: String, pollId: String) throws -> PollVoteDTO?
    
    /// Links a vote with a specific filter hash within a poll.
    /// - Parameters:
    ///   - id: The ID of the vote to link.
    ///   - pollId: The ID of the poll containing the vote.
    ///   - filterHash: An optional filter hash to link the vote to.
    /// - Throws: An error if the linking operation fails.
    func linkVote(with id: String, in pollId: String, to filterHash: String?) throws
    
    /// Deletes a poll vote.
    /// - Parameter pollVote: The `PollVoteDTO` representing the poll vote to delete.
    func delete(pollVote: PollVoteDTO)
}

extension PollDatabaseSession {
    @discardableResult
    func savePoll(payload: PollPayload, cache: PreWarmedCache?) throws -> PollDTO {
        try savePoll(payload: payload, cache: cache, fromEvent: false)
    }
}

protocol LocationDatabaseSession {
    /// Saves the provided location response to the DB.
    @discardableResult
    func saveLocation(payload: SharedLocation, cache: PreWarmedCache?) throws -> SharedLocationDTO
}

protocol DatabaseSession: UserDatabaseSession,
    CurrentUserDatabaseSession,
    MessageDatabaseSession,
    MessageSearchDatabaseSession,
    ChannelReadDatabaseSession,
    ChannelDatabaseSession,
    MemberDatabaseSession,
    MemberListQueryDatabaseSession,
    AttachmentDatabaseSession,
    ChannelMuteDatabaseSession,
    QueuedRequestDatabaseSession,
    ThreadDatabaseSession,
    ThreadReadDatabaseSession,
    PollDatabaseSession,
    ReminderDatabaseSession,
    ScheduledMessageDatabaseSession,
    UserGroupDatabaseSession,
    LocationDatabaseSession,
    PollDatabaseSession {}

extension DatabaseSession {
    @discardableResult
    func saveChannel(payload: ChannelPayload) throws -> ChannelDTO {
        try saveChannel(payload: payload, query: nil, cache: nil)
    }

    // Events such as `member.updated` can carry a `channel` snapshotted before a concurrent
    // `channel.updated`, so a snapshot older than the stored channel is skipped to not rewind it.
    @discardableResult
    func saveChannelSnapshot(payload: ChannelDetailPayload) throws -> ChannelDTO {
        if let dto = channel(cid: payload.cid), dto.updatedAt.bridgeDate.isLaterAtServerPrecision(than: payload.updatedAt) {
            return dto
        }
        return try saveChannel(payload: payload, query: nil, cache: nil)
    }

    @discardableResult
    func saveUser(payload: UserPayload) throws -> UserDTO {
        try saveUser(payload: payload, query: nil, cache: nil)
    }

    @discardableResult
    func saveUser(fullResponse: FullUserResponse) throws -> UserDTO {
        try saveUser(fullResponse: fullResponse, query: nil, cache: nil)
    }

    @discardableResult
    func saveMember(
        payload: MemberPayload,
        channelId: ChannelId
    ) throws -> MemberDTO {
        try saveMember(payload: payload, channelId: channelId, query: nil, cache: nil)
    }

    // MARK: - Event

    func saveEvent(event: WSEvent) throws {
        let payload = event.commonData
        // Save a user data.
        if let userPayload = payload.user {
            try saveUser(payload: userPayload)
        }

        // Save a channel detail data.
        if let channelDetailPayload = payload.channel {
            if case .typeMemberUpdatedEvent = event {
                try saveChannelSnapshot(payload: channelDetailPayload)
            } else {
                try saveChannel(payload: channelDetailPayload, query: nil, cache: nil)
            }
        }

        if let currentUserPayload = payload.currentUser {
            try saveCurrentUser(payload: currentUserPayload)
        }

        if let unreadCount = payload.unreadCount {
            try saveCurrentUserUnreadCount(count: unreadCount)
        }

        if let unreadChannelCountsByGroup = payload.groupedUnreadChannels {
            try mergeCurrentUserUnreadChannelCountsByGroup(unreadChannelCountsByGroup)
        }

        if let threadPayload = payload.thread {
            try saveThread(partialPayload: threadPayload)
        }

        try saveMessageIfNeeded(from: event)

        // handle reaction events for messages that already exist in the database and for this user
        // this is needed because WS events do not contain message.own_reactions
        if let currentUser = self.currentUser, currentUser.user.id == payload.user?.id {
            do {
                switch event {
                case let .typeReactionNewEvent(event):
                    guard let reactionPayload = event.reaction else { break }
                    let reaction = try saveReaction(payload: reactionPayload, query: nil, cache: nil)
                    if !reaction.message.ownReactions.contains(reaction.id) {
                        reaction.message.ownReactions.append(reaction.id)
                    }
                case let .typeReactionUpdatedEvent(event):
                    guard let reactionPayload = event.reaction else { break }
                    try saveReaction(payload: reactionPayload, query: nil, cache: nil)
                default:
                    break
                }
            } catch {
                log.warning("Failed to update message reaction in the database, error: \(error)")
            }
        }

        // Saving the message does not delete stored reactions missing from `latestReactions`,
        // so delete the reaction DTO for any user to keep reaction lists in sync.
        if case let .typeReactionDeletedEvent(event) = event,
           let reactionPayload = event.reaction {
            let messageId = event.message?.id ?? reactionPayload.messageId
            let userId = event.user?.id ?? reactionPayload.userId
            if let dto = reaction(messageId: messageId, userId: userId, type: reactionPayload.type) {
                dto.message.ownReactions.removeAll(where: { $0 == dto.id })
                dto.message.latestReactions.removeAll(where: { $0 == dto.id })
                delete(reaction: dto)
            }
        }
        
        switch event {
        case let .typeNotificationChannelPartialUpdatedEvent(event):
            handleNotificationChannelPartialUpdatedEvent(channel: event.channel)
        case let .typePollVoteCastedEvent(pollEvent):
            try handlePollVoteCastedEvent(vote: pollEvent.pollVote)
        case let .typePollVoteChangedEvent(pollEvent):
            try handlePollVoteChangedEvent(vote: pollEvent.pollVote)
        case let .typePollVoteRemovedEvent(pollEvent):
            if let dto = try? pollVote(id: pollEvent.pollVote.id, pollId: pollEvent.pollVote.pollId) {
                delete(pollVote: dto)
            }
        default:
            break
        }
        
        if let poll = payload.poll {
            let dto = try savePoll(payload: poll, cache: nil, fromEvent: true)
            if case .typePollDeletedEvent = event {
                dto.queries = []
            }
        }
    }

    func saveMessageIfNeeded(from event: WSEvent) throws {
        let payload = event.commonData
        guard let messagePayload = payload.message else {
            // Event does not contain message
            return
        }

        guard let cid = payload.cid, let channelDTO = channel(cid: cid) else {
            // Channel does not exist locally
            return
        }

        let messageExistsLocally = message(id: messagePayload.id) != nil
        let messageMustBeCreated = shouldCreateMessageInDatabase(event: event, message: messagePayload)

        guard messageExistsLocally || messageMustBeCreated else {
            // Message does not exits locally and should not be saved
            return
        }

        let savedMessage = try saveMessage(
            payload: messagePayload,
            channelDTO: channelDTO,
            syncOwnReactions: false,
            skipDraftUpdate: false,
            cache: nil
        )

        if case let .typeMessageDeletedEvent(deleted) = event, deleted.hardDelete == true {
            // We should in fact delete it from the DB, but right now this produces a crash
            // This should be fixed in this ticket: https://stream-io.atlassian.net/browse/CIS-1963
            savedMessage.isHardDeleted = true
            return
        }

        // Update the message if deleted only for the current user.
        if case let .typeMessageDeletedEvent(deleted) = event, deleted.deletedForMe == true {
            savedMessage.deletedForMe = true
        }

        // When a message is updated, make sure to update
        // the messages quoting the edited message by triggering a DB Update.
        if case .typeMessageUpdatedEvent = event {
            savedMessage.quotedBy.forEach { message in
                message.updatedAt = savedMessage.updatedAt
            }
        }

        let isNewMessage: Bool
        switch event {
        case .typeMessageNewEvent, .typeNotificationNewMessageEvent:
            isNewMessage = true
        default:
            isNewMessage = false
        }
        let isThreadReply = savedMessage.parentMessageId != nil
        if isNewMessage && isThreadReply {
            savedMessage.showInsideThread = true
        }

        if isNewMessage && savedMessage.localMessageState != nil {
            savedMessage.markMessageAsSent()
        }
        
        if let messageCount = payload.channelMessageCount {
            channelDTO.messageCount = NSNumber(value: messageCount)
        }
    }

    func handleNotificationChannelPartialUpdatedEvent(channel payload: ChannelPartialUpdateResponse) {
        channel(cid: payload.cid)?.savePartialChannel(payload: payload)
    }

    func handlePollVoteChangedEvent(vote: PollVotePayload) throws {
        var voteUpdated = false
        let userId = vote.userId ?? "anon"
        if !vote.optionId.isEmpty {
            let id = PollVoteDTO.localVoteId(
                optionId: vote.optionId,
                pollId: vote.pollId,
                userId: vote.userId
            )
            if let dto = try pollVote(id: id, pollId: vote.pollId) {
                dto.id = vote.id
                voteUpdated = true
            }

            let votes = try pollVotes(for: userId, pollId: vote.pollId)
            for existing in votes {
                if vote.id != existing.id && existing.isAnswer == false {
                    delete(pollVote: existing)
                }
            }
        } else if vote.isAnswer == true {
            let votes = try pollVotes(for: userId, pollId: vote.pollId)
            for existing in votes {
                if vote.id != existing.id && existing.isAnswer == true {
                    delete(pollVote: existing)
                }
            }
        }

        if !voteUpdated {
            try savePollVote(payload: vote, query: nil, cache: nil)
        }
    }
    
    func handlePollVoteCastedEvent(vote: PollVotePayload) throws {
        var voteUpdated = false
        if vote.isAnswer == true, let userId = vote.userId {
            let votes = try pollVotes(for: userId, pollId: vote.pollId)
            for existing in votes {
                if existing.optionId == nil || existing.optionId?.isEmpty == true {
                    delete(pollVote: existing)
                }
            }
        } else {
            if !vote.optionId.isEmpty {
                let id = PollVoteDTO.localVoteId(
                    optionId: vote.optionId,
                    pollId: vote.pollId,
                    userId: vote.userId
                )
                if let dto = try pollVote(id: id, pollId: vote.pollId) {
                    dto.id = vote.id
                    voteUpdated = true
                }
            }
        }
        
        if !voteUpdated {
            try savePollVote(payload: vote, query: nil, cache: nil)
        }
    }
}

private extension DatabaseSession {
    func shouldCreateMessageInDatabase(event: WSEvent, message: MessageResponse) -> Bool {
        switch event {
        case .typeChannelUpdatedEvent, .typeMessageNewEvent, .typeNotificationNewMessageEvent, .typeChannelTruncatedEvent:
            return true
        case .typeMessageUpdatedEvent:
            guard let currentUserId = currentUser?.user.id else { return false }
            return message.restrictedVisibility.contains(currentUserId)
        default:
            return false
        }
    }
}
