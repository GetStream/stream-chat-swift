//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// Makes a channel query call to the backend and updates the local storage with the results.
class ChannelUpdater: Worker, @unchecked Sendable {
    private let channelRepository: ChannelRepository
    private let messageRepository: MessageRepository
    let paginationStateHandler: MessagesPaginationStateHandling

    init(
        channelRepository: ChannelRepository,
        messageRepository: MessageRepository,
        paginationStateHandler: MessagesPaginationStateHandling,
        database: DatabaseContainer,
        apiClient: APIClient
    ) {
        self.channelRepository = channelRepository
        self.messageRepository = messageRepository
        self.paginationStateHandler = paginationStateHandler
        super.init(database: database, apiClient: apiClient)
    }

    var paginationState: MessagesPaginationState {
        paginationStateHandler.state
    }

    /// Makes a channel query call to the backend and updates the local storage with the results.
    ///
    /// - Parameters:
    ///   - channelQuery: The channel query used in the request
    ///   - isInRecoveryMode: Determines whether the SDK is in offline recovery mode
    ///   - onChannelCreated: For some type of channels we need to obtain id from backend.
    ///     This callback is called with the obtained `cid` before the channel payload is saved to the DB.
    ///   - actions: Additional operations to run while saving the channel payload.
    ///   - completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    ///
    /// **Note**: If query messages pagination parameter is `nil` AKA updater is asked to fetch the first page of messages,
    /// the local channel's message history will be cleared before the channel payload is saved to the local storage.
    ///
    func update(
        channelQuery: ChannelQuery,
        isInRecoveryMode: Bool,
        onChannelCreated: (@Sendable (ChannelId) -> Void)? = nil,
        actions: ChannelUpdateActions? = nil,
        completion: (@Sendable (Result<ChannelPayload, Error>) -> Void)? = nil
    ) {
        // Drop any stale mid-page slice (and its bounds) synchronously before issuing
        // the request, so any database observers the caller starts in parallel with
        // `update` see a clean cache rather than briefly emitting the previous
        // mid-page snapshot.
        cleanStaleMidPageStateIfNeeded(for: channelQuery, isInRecoveryMode: isInRecoveryMode)

        let pagination = channelQuery.pagination
        paginationStateHandler.begin(pagination: pagination)

        let didLoadFirstPage = channelQuery.pagination?.parameter == nil

        let completion: @Sendable (Result<ChannelPayload, Error>) -> Void = { result in
            do {
                let pagination = channelQuery.pagination
                self.paginationStateHandler.end(pagination: pagination, with: result.map(\.messages))

                let payload = try result.get()
                self.saveChannelPayload(
                    payload,
                    resetState: didLoadFirstPage,
                    actions: actions,
                    onChannelCreated: onChannelCreated,
                    completion: completion
                )
            } catch {
                completion?(.failure(error))
            }
        }

        let endpoint = channelQuery.endpoint

        if isInRecoveryMode {
            apiClient.recoveryRequest(endpoint: endpoint, completion: completion)
        } else {
            apiClient.request(endpoint: endpoint, completion: completion)
        }
    }

    func findExistingChannel(
        channelQuery: ChannelQuery,
        isInRecoveryMode: Bool,
        onChannelFound: (@Sendable (ChannelId) -> Void)? = nil,
        completion: (@Sendable (Result<ChannelPayload?, Error>) -> Void)? = nil
    ) {
        var listQuery: ChannelListQuery
        if let cid = channelQuery.cid {
            listQuery = ChannelListQuery(
                filter: .equal(.cid, to: cid),
                pageSize: 1,
                messagesLimit: channelQuery.pagination?.pageSize,
                membersLimit: channelQuery.membersLimit
            )
        } else if !channelQuery.memberIds.isEmpty {
            var filters: [Filter<ChannelListFilterScope>] = [
                .equal(.type, to: channelQuery.type),
                .equal(.members, values: channelQuery.memberIds.sorted())
            ]
            if let team = channelQuery.team {
                filters.append(.equal(.team, to: team))
            }
            listQuery = ChannelListQuery(
                filter: .and(filters),
                pageSize: .channelsPageSize,
                messagesLimit: channelQuery.pagination?.pageSize,
                membersLimit: channelQuery.membersLimit
            )
        } else {
            completion?(.success(nil))
            return
        }

        listQuery.options = channelQuery.options
        listQuery.includeScheduledMessages = channelQuery.includeScheduledMessages

        let pagination = channelQuery.pagination
        paginationStateHandler.begin(pagination: pagination)

        let requestCompletion: @Sendable (Result<ChannelListPayload, Error>) -> Void = { result in
            switch result {
            case let .success(listPayload):
                let existingPayload = Self.matchingExistingChannel(in: listPayload.channels, for: channelQuery)
                self.paginationStateHandler.end(
                    pagination: pagination,
                    with: .success(existingPayload?.messages ?? [])
                )
                guard let existingPayload else {
                    completion?(.success(nil))
                    return
                }
                self.saveChannelPayload(
                    existingPayload,
                    resetState: pagination?.parameter == nil,
                    actions: nil,
                    onChannelCreated: onChannelFound
                ) { saveResult in
                    completion?(saveResult.map(Optional.some))
                }
            case let .failure(error):
                self.paginationStateHandler.end(pagination: pagination, with: .failure(error))
                completion?(.failure(error))
            }
        }

        let endpoint = listQuery.endpoint

        if isInRecoveryMode {
            apiClient.recoveryRequest(endpoint: endpoint, completion: requestCompletion)
        } else {
            apiClient.request(endpoint: endpoint, completion: requestCompletion)
        }
    }

    private static func matchingExistingChannel(
        in channels: [ChannelPayload],
        for channelQuery: ChannelQuery
    ) -> ChannelPayload? {
        if let cid = channelQuery.cid {
            return channels.first { $0.channel.cid == cid }
        }
        let expectedTeam = channelQuery.team
        return channels.first {
            $0.channel.cid.isDirectMessageChannel && $0.channel.team == expectedTeam
        }
    }

    private func saveChannelPayload(
        _ payload: ChannelPayload,
        resetState: Bool,
        actions: ChannelUpdateActions?,
        onChannelCreated: (@Sendable (ChannelId) -> Void)?,
        completion: (@Sendable (Result<ChannelPayload, Error>) -> Void)?
    ) {
        onChannelCreated?(payload.channel.cid)

        database.write { [weak self] session in
            guard let self else { return }
            // State layer returns paginated members using the member list query dto.
            // Fetching channel data should prepopulate it. Then we can save an API call
            // for providing member data.
            let memberListQuery = ChannelMemberListQuery(cid: payload.channel.cid, sort: actions?.updateMemberList ?? [])

            if let channelDTO = session.channel(cid: payload.channel.cid), resetState {
                channelDTO.cleanAllMessagesExcludingLocalOnly()
                if let memberListQueryDTO = session.channelMemberListQuery(queryHash: memberListQuery.queryHash) {
                    memberListQueryDTO.members.removeAll()
                }
                channelDTO.members.removeAll()
                channelDTO.reads.removeAll()
                channelDTO.watchers.removeAll()
            }

            let updatedChannel = try session.saveChannel(payload: payload)
            updatedChannel.oldestMessageAt = self.paginationState.oldestMessageAt?.bridgeDate
            updatedChannel.newestMessageAt = self.paginationState.newestMessageAt?.bridgeDate

            // Share member data with member list query without any filters (requires ChannelDTO to be saved first)
            let memberListQueryDTO: ChannelMemberListQueryDTO = try {
                if let dto = session.channelMemberListQuery(queryHash: memberListQuery.queryHash) {
                    return dto
                }
                return try session.saveQuery(memberListQuery)
            }()
            memberListQueryDTO.members.formUnion(updatedChannel.members)
        } completion: { error in
            if let error {
                completion?(.failure(error))
                return
            }
            completion?(.success(payload))
        }
    }

    /// Updates specific channel with new data.
    /// - Parameters:
    ///   - cid: The channel to update.
    ///   - completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    func updateChannel(
        cid: ChannelId,
        name: String?,
        imageURL: URL?,
        team: String?,
        members: Set<UserId>,
        invites: Set<UserId>,
        filterTags: Set<String>,
        autoTranslationLanguages: Set<TranslationLanguage>?,
        extraData: [String: RawJSON],
        completion: (@Sendable (Error?) -> Void)? = nil
    ) {
        database.read { session in
            let channelDTO = session.channel(cid: cid)
            let allMembers = members.union(invites)
            let autoTranslationLanguage = autoTranslationLanguages.map {
                $0.map(\.languageCode).sorted().joined(separator: ",")
            }
            return UpdateChannelRequest(
                addFilterTags: filterTags.isEmpty ? nil : Array(filterTags),
                data: ChannelInputRequest(
                    autoTranslationEnabled: channelDTO?.isAutoTranslationEnabled,
                    autoTranslationLanguage: autoTranslationLanguage ?? channelDTO?.autoTranslationLanguage,
                    custom: ChannelInput.customData(name: name, imageURL: imageURL, extraData: extraData),
                    disabled: channelDTO?.isDisabled,
                    frozen: channelDTO?.isFrozen,
                    invites: invites.isEmpty ? nil : invites.map { ChannelMemberRequest(userId: $0) },
                    members: allMembers.isEmpty ? nil : allMembers.map { ChannelMemberRequest(userId: $0) },
                    team: team ?? channelDTO?.team
                )
            )
        } completion: { [weak self] result in
            switch result {
            case let .success(request):
                self?.updateChannel(cid: cid, request: request, completion: completion)
            case let .failure(error):
                completion?(error)
            }
        }
    }

    /// Updates specific channel with provided data, and removes unneeded properties.
    /// - Parameters:
    ///   - cid: The channel to update.
    ///   - unsetProperties: Properties from the channel that are going to be cleared/unset.
    ///   - completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    func partialChannelUpdate(
        cid: ChannelId,
        name: String?,
        imageURL: URL?,
        team: String?,
        members: Set<UserId>,
        invites: Set<UserId>,
        filterTags: Set<String>,
        extraData: [String: RawJSON],
        unsetProperties: [String],
        completion: (@Sendable (Error?) -> Void)? = nil
    ) {
        var set = ChannelInput.customData(name: name, imageURL: imageURL, extraData: extraData)
        if let team {
            set[ChannelCodingKeys.team.rawValue] = .string(team)
        }
        if !invites.isEmpty {
            set[ChannelCodingKeys.invites.rawValue] = .array(invites.map { .string($0) })
        }
        if !filterTags.isEmpty {
            set[ChannelCodingKeys.filterTags.rawValue] = .array(filterTags.map { .string($0) })
        }
        let allMembers = members.union(invites)
        if !allMembers.isEmpty {
            set[ChannelCodingKeys.members.rawValue] = .array(allMembers.map { .string($0) })
        }
        let request = UpdateChannelPartialRequest(set: set, unset: unsetProperties)
        updateChannelPartial(cid: cid, request: request, completion: completion)
    }

    /// Loads channel members and reads for these members using channel query endpoint.
    ///
    /// - Note: Use it only if we would like to paginate channel reads (reads pagination can only be done through paginating members using the channel query endpoint).
    func loadMembersWithReads(
        in cid: ChannelId,
        membersPagination: Pagination,
        memberListSorting: [Sorting<ChannelMemberListSortingKey>],
        completion: @escaping @Sendable (Result<([ChatChannelMember]), Error>) -> Void
    ) {
        if membersPagination.pageSize <= 0 {
            completion(.success([]))
            return
        }
        // Fetch only members by setting optional values to 0 (otherwise server returns default set of messages)
        var channelQuery = ChannelQuery(
            cid: cid,
            pageSize: 0,
            messagesPagination: MessagesPagination(pageSize: 0),
            membersPagination: membersPagination,
            watchersLimit: 0
        )
        channelQuery.options = .state
        apiClient.request(endpoint: channelQuery.endpoint) { [database] result in
            nonisolated(unsafe) var paginatedMembers: [ChatChannelMember]?
            switch result {
            case .success(let payload):
                database.write { session in
                    // State layer uses member list query to return all the paginated members
                    // In addition to this, we want to save channel data because reads are
                    // stored and returned through channel data.
                    let memberListQuery = ChannelMemberListQuery(cid: cid, sort: memberListSorting)

                    // Keep the default logic where loading the first page, resets the pagination state.
                    if membersPagination.offset == 0 {
                        let channelDTO = session.channel(cid: cid)
                        channelDTO?.members.removeAll()
                        channelDTO?.reads.removeAll()
                        session.channelMemberListQuery(queryHash: memberListQuery.queryHash)?.members.removeAll()
                    }
                    let updatedChannel = try session.saveChannel(payload: payload)
                    let memberListQueryDTO = try session.saveQuery(memberListQuery)
                    memberListQueryDTO.members.formUnion(updatedChannel.members)

                    paginatedMembers = payload.members.compactMapLoggingError {
                        guard let userId = $0.memberId else { return nil }
                        return try session.member(userId: userId, cid: cid)?.asModel()
                    }
                } completion: { error in
                    if let paginatedMembers {
                        completion(.success(paginatedMembers))
                    } else {
                        completion(.failure(error ?? ClientError.Unknown()))
                    }
                }
            case .failure(let apiError):
                completion(.failure(apiError))
            }
        }
    }

    /// Mutes the specific channel.
    /// - Parameters:
    ///   - cid: The channel identifier.
    ///   - expiration: Duration of mute in milliseconds.
    ///   - completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    func muteChannel(cid: ChannelId, expiration: Int? = nil, completion: (@Sendable (Error?) -> Void)? = nil) {
        apiClient.request(
            endpoint: .muteChannel(
                muteChannelRequest: .init(channelCids: [cid.rawValue], expiration: expiration)
            )
        ) { [weak self] (result: Result<MutedChannelPayloadResponse, Error>) in
            switch result {
            case .success(let payload):
                guard let channelMute = payload.channelMute else {
                    completion?(nil)
                    return
                }
                self?.database.write({ session in
                    try session.saveChannelMute(payload: channelMute)
                }) { _ in
                    completion?(nil)
                }
            case .failure(let error):
                completion?(error)
            }
        }
    }

    /// Unmutes the specific channel.
    /// - Parameters:
    ///   - cid: The channel identifier.
    ///   - completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    func unmuteChannel(cid: ChannelId, completion: (@Sendable (Error?) -> Void)? = nil) {
        apiClient.request(
            endpoint: .unmuteChannel(
                unmuteChannelRequest: .init(channelCids: [cid.rawValue])
            )
        ) { [weak self] (result: Result<UnmuteUsersResponse, Error>) in
            switch result {
            case .success:
                self?.database.write({ session in
                    let channel = session.channel(cid: cid)
                    if let mute = channel?.mute {
                        session.delete(mute: mute)
                        channel?.mute = nil
                    }
                }) { _ in
                    completion?(nil)
                }
            case .failure(let error):
                completion?(error)
            }
        }
    }

    /// Deletes the specific channel.
    /// - Parameters:
    ///   - cid: The channel identifier.
    ///   - completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    func deleteChannel(cid: ChannelId, completion: (@Sendable (Error?) -> Void)? = nil) {
        apiClient.request(
            endpoint: .deleteChannel(type: cid.type.rawValue, id: cid.id, hardDelete: nil)
        ) { [weak self] result in
            switch result {
            case let .success(payload):
                self?.database.write { session in
                    if let channelPayload = payload.channel {
                        try session.saveChannel(payload: channelPayload, query: nil, cache: nil)
                    }
                } completion: { error in
                    completion?(error)
                }
            case let .failure(error):
                log.error("Delete Channel on request fail \(error)")
                // Note: not removing local channel if not removed on backend
                completion?(result.error)
            }
        }
    }

    /// Truncates messages of the channel, but doesn't affect the channel data or members.
    /// - Parameters:
    ///   - cid: The channel identifier.
    ///   - skipPush: If true, skips sending push notification to channel members.
    ///   - hardDelete: If true, messages are deleted instead of hiding.
    ///   - systemMessage: A system message to be added via truncation.
    ///   - completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    func truncateChannel(
        cid: ChannelId,
        skipPush: Bool = false,
        hardDelete: Bool = true,
        systemMessage: SystemMessage? = nil,
        completion: (@Sendable (Error?) -> Void)? = nil
    ) {
        apiClient.request(
            endpoint: .truncateChannel(
                type: cid.type.rawValue,
                id: cid.id,
                truncateChannelRequest: TruncateChannelRequest(
                    hardDelete: hardDelete,
                    message: systemMessage?.toMessageRequest(),
                    skipPush: skipPush
                )
            )
        ) { [weak self] result in
            switch result {
            case let .success(payload):
                self?.database.write { session in
                    if let channel = payload.channel {
                        try session.saveChannel(payload: channel, query: nil, cache: nil)
                    }
                    if let message = payload.message {
                        try session.saveMessage(
                            payload: message,
                            syncOwnReactions: true,
                            skipDraftUpdate: false,
                            cache: nil
                        )
                    }
                } completion: { error in
                    completion?(error)
                }
            case let .failure(error):
                log.error(error)
                completion?(error)
            }
        }
    }

    /// Hides the channel from queryChannels for the user until a message is added.
    /// - Parameters:
    ///   - cid: The channel identifier.
    ///   - clearHistory: Flag to remove channel history.
    ///   - completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    func hideChannel(cid: ChannelId, clearHistory: Bool, completion: (@Sendable (Error?) -> Void)? = nil) {
        let request = HideChannelRequest(clearHistory: clearHistory)
        apiClient.request(endpoint: .hideChannel(type: cid.type.rawValue, id: cid.id, hideChannelRequest: request)) { [weak self] result in
            if result.error == nil {
                // If the API call is a success, we mark the channel as hidden
                // We do this because if the channel was already hidden, but the SDK
                // is not aware of this, we won't get `channel.hidden` event and we won't
                // hide the channel
                self?.database.write {
                    if let channel = $0.channel(cid: cid) {
                        channel.isHidden = true
                        if clearHistory {
                            channel.truncatedAt = DBDate()
                        }
                    }
                } completion: {
                    completion?($0)
                }
            } else {
                completion?(result.error)
            }
        }
    }

    /// Removes hidden status for the specific channel.
    /// - Parameters:
    ///   - channel: The channel you want to show.
    ///   - completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    func showChannel(cid: ChannelId, completion: (@Sendable (Error?) -> Void)? = nil) {
        apiClient.request(endpoint: .showChannel(type: cid.type.rawValue, id: cid.id)) {
            completion?($0.error)
        }
    }

    /// Creates a new message in the local DB and sets its local state to `.pendingSend`.
    ///
    /// - Parameters:
    ///   - cid: The cid of the channel the message is create in.
    ///   - messageId: The id for the sent message.
    ///   - text: Text of the message.
    ///   - pinning: Pins the new message. Nil if should not be pinned.
    ///   - isSilent: A flag indicating whether the message is a silent message. Silent messages are special messages that don't increase the unread messages count nor mark a channel as unread.
    ///   - isSystem: A flag indicating whether the message is a system message.
    ///   - attachments: An array of the attachments for the message.
    ///   - quotedMessageId: An id of the message new message quotes. (inline reply)
    ///   - skipPush: If true, skips sending push notification to channel members.
    ///   - skipEnrichUrl: If true, the url preview won't be attached to the message.
    ///   - extraData: Additional extra data of the message object.
    ///   - completion: Called when saving the message to the local DB finishes.
    ///
    func createNewMessage(
        in cid: ChannelId,
        messageId: MessageId?,
        text: String,
        pinning: MessagePinning? = nil,
        isSilent: Bool,
        isSystem: Bool,
        command: String?,
        arguments: String?,
        attachments: [AnyAttachmentPayload] = [],
        mentionedUserIds: [UserId],
        mentionedHere: Bool = false,
        mentionedChannel: Bool = false,
        mentionedGroupIds: [String] = [],
        mentionedRoles: [String] = [],
        quotedMessageId: MessageId?,
        skipPush: Bool,
        skipEnrichUrl: Bool,
        restrictedVisibility: [UserId] = [],
        poll: PollPayload? = nil,
        location: NewLocationInfo? = nil,
        extraData: [String: RawJSON],
        completion: (@Sendable (Result<ChatMessage, Error>) -> Void)? = nil
    ) {
        nonisolated(unsafe) var newMessage: ChatMessage?
        database.write({ (session) in
            let newMessageDTO = try session.createNewMessage(
                in: cid,
                messageId: messageId,
                text: text,
                pinning: pinning,
                command: command,
                arguments: arguments,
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
                poll: poll,
                location: location,
                restrictedVisibility: restrictedVisibility,
                extraData: extraData
            )
            newMessageDTO.mentionedHere = mentionedHere
            newMessageDTO.mentionedChannel = mentionedChannel
            newMessageDTO.mentionedGroupIds = mentionedGroupIds
            newMessageDTO.mentionedRoles = mentionedRoles
            if quotedMessageId != nil {
                newMessageDTO.showInsideThread = true
            }
            newMessageDTO.localMessageState = .pendingSend
            newMessage = try newMessageDTO.asModel()
        }) { error in
            if let message = newMessage, error == nil {
                completion?(.success(message))
            } else {
                completion?(.failure(error ?? ClientError.Unknown()))
            }
        }
    }

    /// Add users to the channel as members.
    /// - Parameters:
    ///   - cid: The Id of the channel where you want to add the users.
    ///   - members: The members input data to be added.
    ///   - systemMessage: Optional system message sent when adding a member.
    ///   - hideHistory: Hide the history of the channel to the added member.
    ///   - hideHistoryBefore: Hide the history of the channel before this date. If both `hideHistoryBefore` and `hideHistory` are set, `hideHistoryBefore` takes precedence.
    ///   - completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    func addMembers(
        cid: ChannelId,
        members: [MemberInfo],
        systemMessage: SystemMessage? = nil,
        hideHistory: Bool,
        hideHistoryBefore: Date? = nil,
        completion: (@Sendable (Error?) -> Void)? = nil
    ) {
        let request = UpdateChannelRequest(
            addMembers: members.map { ChannelMemberRequest(memberInfo: $0) },
            hideHistory: hideHistoryBefore == nil ? hideHistory : nil,
            hideHistoryBefore: hideHistoryBefore,
            message: systemMessage?.toMessageRequest()
        )
        updateChannel(cid: cid, request: request, completion: completion)
    }

    /// Remove users to the channel as members.
    /// - Parameters:
    ///   - cid: The Id of the channel where you want to remove the users.
    ///   - userIds: User ids to remove from the channel.
    ///   - systemMessage: Optional system message sent when removing a member.
    ///   - completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    func removeMembers(
        cid: ChannelId,
        userIds: Set<UserId>,
        systemMessage: SystemMessage? = nil,
        completion: (@Sendable (Error?) -> Void)? = nil
    ) {
        let request = UpdateChannelRequest(
            message: systemMessage?.toMessageRequest(),
            removeMembers: Array(userIds)
        )
        updateChannel(cid: cid, request: request, completion: completion)
    }

    /// Invite members to a channel. They can then accept or decline the invitation
    /// - Parameters:
    ///   - cid: The channel identifier
    ///   - userIds: Set of ids of users to be invited to the channel
    ///   - completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    func inviteMembers(
        cid: ChannelId,
        userIds: Set<UserId>,
        completion: (@Sendable (Error?) -> Void)? = nil
    ) {
        let request = UpdateChannelRequest(invites: userIds.map { ChannelMemberRequest(userId: $0) })
        updateChannel(cid: cid, request: request, completion: completion)
    }

    /// Accept invitation to a channel
    /// - Parameters:
    ///   - cid: A channel identifier of a channel a user was invited to.
    ///   - message: A message for invitation acceptance
    ///   - completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    func acceptInvite(
        cid: ChannelId,
        message: String?,
        completion: (@Sendable (Error?) -> Void)? = nil
    ) {
        let request = UpdateChannelRequest(
            acceptInvite: true,
            message: message.map { MessageRequest(id: .newUniqueId, text: $0) }
        )
        updateChannel(cid: cid, request: request, completion: completion)
    }

    /// Reject invitation to a channel
    /// - Parameters:
    ///   - cid: A channel identifier of a channel a user was invited to.
    ///   - completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    func rejectInvite(
        cid: ChannelId,
        completion: (@Sendable (Error?) -> Void)? = nil
    ) {
        updateChannel(cid: cid, request: UpdateChannelRequest(rejectInvite: true), completion: completion)
    }

    /// Marks a channel as read
    /// - Parameters:
    ///   - cid: Channel id of the channel to be marked as read
    ///   - completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    func markRead(cid: ChannelId, userId: UserId, completion: (@Sendable (Error?) -> Void)? = nil) {
        channelRepository.markRead(cid: cid, userId: userId, completion: completion)
    }

    /// Marks a channel as read locally, without making a network request.
    ///
    /// Used when server-side read events are disabled (e.g. livestream channels).
    func markReadLocally(cid: ChannelId, userId: UserId, completion: (@Sendable (Error?) -> Void)? = nil) {
        channelRepository.markReadLocally(cid: cid, userId: userId, completion: completion)
    }

    /// Marks a subset of the messages of the channel as unread. All the following messages, including the one that is
    /// passed as parameter, will be marked as not read.
    /// - Parameters:
    ///   - cid: The id of the channel to be marked as unread
    ///   - userId: The id of the current user
    ///   - request: The id or timestamp of the first message that will be marked as unread.
    ///   - lastReadMessageId: The id of the last message that was read.
    ///   - completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    func markUnread(
        cid: ChannelId,
        userId: UserId,
        from request: MarkUnreadRequest,
        lastReadMessageId: MessageId?,
        completion: (@Sendable (Result<ChatChannel, Error>) -> Void)? = nil
    ) {
        channelRepository.markUnread(
            for: cid,
            userId: userId,
            from: request,
            lastReadMessageId: lastReadMessageId,
            completion: completion
        )
    }

    ///
    /// When slow mode is enabled, users can only send a message every `cooldownDuration` time interval.
    /// `cooldownDuration` is specified in seconds, and should be between 0-120.
    /// For more information, please check [documentation](https://getstream.io/chat/docs/javascript/slow_mode/?language=swift).
    ///
    /// - Parameters:
    ///   - cid: Channel id of the channel to be marked as read
    ///   - cooldownDuration: Duration of the time interval users have to wait between messages.
    ///   - completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    func enableSlowMode(cid: ChannelId, cooldownDuration: Int, completion: (@Sendable (Error?) -> Void)? = nil) {
        let request = UpdateChannelPartialRequest(set: ["cooldown": .number(Double(cooldownDuration))])
        updateChannelPartial(cid: cid, request: request, completion: completion)
    }

    /// Disables slow mode for the channel.
    func disableSlowMode(cid: ChannelId, completion: @escaping @Sendable (Error?) -> Void) {
        enableSlowMode(cid: cid, cooldownDuration: 0, completion: completion)
    }

    /// Start watching a channel
    ///
    /// Watching a channel is defined as observing notifications about this channel.
    /// Usually you don't need to call this function since `ChannelController` watches channels
    /// by default.
    ///
    /// Please check [documentation](https://getstream.io/chat/docs/android/watch_channel/?language=swift) for more information.
    ///
    /// - Parameter cid: Channel id of the channel to be watched
    /// - Parameter includeScheduledMessages: Whether the current user's scheduled messages in the channel are fetched and saved
    /// - Parameter isInRecoveryMode: Determines whether the SDK is in offline recovery mode
    /// - Parameter completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    func startWatching(cid: ChannelId, includeScheduledMessages: Bool = false, isInRecoveryMode: Bool, completion: (@Sendable (Error?) -> Void)? = nil) {
        var query = ChannelQuery(cid: cid)
        query.includeScheduledMessages = includeScheduledMessages
        query.options = .all
        let endpoint = query.endpoint
        let completion: @Sendable (Result<ChannelStateResponse, Error>) -> Void = { [database] result in
            // Scheduled messages are the only part of the response that is saved, since `/sync` does not replay their events.
            guard let scheduledMessages = result.value?.scheduledMessages else {
                completion?(result.error)
                return
            }
            database.write({ session in
                session.saveScheduledMessages(payload: scheduledMessages, cid: cid)
            }, completion: { completion?($0) })
        }
        if isInRecoveryMode {
            apiClient.recoveryRequest(endpoint: endpoint, completion: completion)
        } else {
            apiClient.request(endpoint: endpoint, completion: completion)
        }
    }

    /// Stop watching a channel
    ///
    /// Watching a channel is defined as observing notifications about this channel.
    ///
    /// Please check [documentation](https://getstream.io/chat/docs/android/watch_channel/?language=swift) for more information.
    /// - Parameter cid: Channel id of the channel to stop watching
    /// - Parameter completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    func stopWatching(cid: ChannelId, completion: (@Sendable (Error?) -> Void)? = nil) {
        apiClient.request(endpoint: .stopWatchingChannel(type: cid.type.rawValue, id: cid.id)) {
            completion?($0.error)
        }
    }

    /// Queries the watchers of a channel.
    ///
    /// For more information about channel watchers, please check [documentation](https://getstream.io/chat/docs/ios/watch_channel/?language=swift)
    ///
    /// - Parameters:
    ///   - query: Query object for watchers. See `ChannelWatcherListQuery`
    ///   - completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    func channelWatchers(query: ChannelWatcherListQuery, completion: (@Sendable (Result<ChannelPayload, Error>) -> Void)? = nil) {
        let endpoint: Endpoint<ChannelStateResponse> = .getOrCreateChannel(
            type: query.cid.type.rawValue,
            id: query.cid.id,
            channelGetOrCreateRequest: query.toRequest(),
            requiresConnectionId: true
        )
        apiClient.request(endpoint: endpoint) { result in
            do {
                let payload = try result.get()
                self.database.write { (session) in
                    if let channel = session.channel(cid: query.cid) {
                        if query.pagination.offset == 0, payload.watchers?.isEmpty ?? false {
                            // This is the first page of the watchers, and backend reported empty array
                            // We can clear the existing watchers safely
                            channel.watchers.removeAll()
                        }
                    }
                    // In any case (backend reported another page of watchers or no watchers)
                    // we should save the payload as it's the latest state of the channel
                    try session.saveChannel(payload: payload)
                } completion: { error in
                    if let error {
                        completion?(.failure(error))
                    } else {
                        completion?(result)
                    }
                }
            } catch {
                completion?(.failure(error))
            }
        }
    }

    /// Freezes/Unfreezes the channel.
    ///
    /// Freezing a channel will disallow sending new messages and sending / deleting reactions.
    /// For more information, see https://getstream.io/chat/docs/ios-swift/freezing_channels/?language=swift
    ///
    /// - Parameters:
    ///   - freeze: Freeze or unfreeze.
    /// - Parameter cid: Channel id of the channel to be watched
    /// - Parameter completion: Called when the API call is finished. Called with `Error` if the remote update fails.
    func freezeChannel(_ freeze: Bool, cid: ChannelId, completion: (@Sendable (Error?) -> Void)? = nil) {
        let request = UpdateChannelPartialRequest(set: ["frozen": .bool(freeze)])
        updateChannelPartial(cid: cid, request: request, completion: completion)
    }

    func uploadFile(
        type: AttachmentType,
        localFileURL: URL,
        cid: ChannelId,
        progress: (@Sendable (Double) -> Void)? = nil,
        completion: @escaping @Sendable (Result<UploadedAttachment, Error>) -> Void
    ) {
        do {
            let attachmentFile = try AttachmentFile(url: localFileURL)
            let attachment = AnyChatMessageAttachment(
                id: .init(cid: cid, messageId: "", index: 0), // messageId and index won't be used for uploading
                type: type,
                payload: .init(), // payload won't be used for uploading
                downloadingState: nil,
                uploadingState: .init(
                    localFileURL: localFileURL,
                    state: .pendingUpload, // will not be used
                    file: attachmentFile
                )
            )
            apiClient.uploadAttachment(attachment, progress: progress, completion: completion)
        } catch {
            completion(.failure(ClientError.InvalidAttachmentFileURL(localFileURL)))
        }
    }

    func setPushPreference(
        _ preference: PushPreferenceInput,
        cid: ChannelId,
        completion: @escaping @Sendable (Result<PushPreference, Error>) -> Void
    ) {
        let request = UpsertPushPreferencesRequest(preferences: [preference])
        apiClient.request(endpoint: .updatePushNotificationPreferences(upsertPushPreferencesRequest: request)) { [weak self] result in
            switch result {
            case let .success(response):
                guard let channelPreference = response.userChannelPreferences.values.compactMap({ $0[cid.rawValue] }).first else {
                    completion(.failure(ClientError.ChannelDoesNotExist(cid: cid)))
                    return
                }
                self?.database.write({
                    let dto = try $0.savePushPreference(id: cid.rawValue, payload: channelPreference)
                    $0.channel(cid: cid)?.pushPreference = dto
                }, completion: { error in
                    if let error = error {
                        completion(.failure(error))
                    } else {
                        completion(.success(channelPreference))
                    }
                })
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }

    /// Get the link attachment preview data from the provided url.
    ///
    /// This will return the data present in the OG Metadata.
    public func enrichUrl(_ url: URL, completion: @escaping @Sendable (Result<LinkAttachmentPayload, Error>) -> Void) {
        apiClient.request(endpoint: .getOG(url: url.absoluteString)) { result in
            switch result {
            case let .success(response):
                do {
                    completion(.success(try response.asModel()))
                } catch {
                    log.debug("Failed enriching url with error: \(error)")
                    completion(.failure(error))
                }
            case let .failure(error):
                log.debug("Failed enriching url with error: \(error)")
                completion(.failure(error))
            }
        }
    }

    /// Loads messages pinned in the given channel based on the provided query.
    ///
    /// - Parameters:
    ///   - cid: The channel identifier messages are pinned at.
    ///   - query: The query describing page size and pagination option.
    ///   - completion: The completion that will be called with API request results.
    func loadPinnedMessages(
        in cid: ChannelId,
        query: PinnedMessagesQuery,
        completion: @escaping @Sendable (Result<[ChatMessage], Error>) -> Void
    ) {
        apiClient.request(
            endpoint: .getPinnedMessages(
                type: cid.type.rawValue,
                id: cid.id,
                limit: query.pageSize,
                offset: query.pagination?.offset,
                idGte: query.pagination?.messageIdAfterOrEqual,
                idGt: query.pagination?.messageIdAfter,
                idLte: query.pagination?.messageIdBeforeOrEqual,
                idLt: query.pagination?.messageIdBefore,
                pinnedAtAfterOrEqual: query.pagination?.timestampAfterOrEqual,
                pinnedAtAfter: query.pagination?.timestampAfter,
                pinnedAtBeforeOrEqual: query.pagination?.timestampBeforeOrEqual,
                pinnedAtBefore: query.pagination?.timestampBefore,
                idAround: query.pagination?.aroundMessageId,
                pinnedAtAround: query.pagination?.aroundTimestamp,
                sort: query.sorting.isEmpty ? nil : query.sorting.map {
                    SortParamRequest(direction: $0.direction, field: $0.key.rawValue)
                },
                memberCustomInclude: nil
            )
        ) { [weak self] result in
            switch result {
            case let .success(payload):
                nonisolated(unsafe) var pinnedMessages: [ChatMessage] = []
                self?.database.write { (session) in
                    pinnedMessages = session.saveMessages(payload.messages, syncOwnReactions: false)
                        .compactMap { try? $0.asModel() }
                } completion: { _ in
                    completion(.success(pinnedMessages.compactMap { $0 }))
                }
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }
    
    func deleteFile(in cid: ChannelId, url: String, completion: (@Sendable (Error?) -> Void)? = nil) {
        apiClient.request(endpoint: .deleteChannelFile(type: cid.type.rawValue, id: cid.id, url: url), completion: {
            completion?($0.error)
        })
    }
    
    func deleteImage(in cid: ChannelId, url: String, completion: (@Sendable (Error?) -> Void)? = nil) {
        apiClient.request(endpoint: .deleteChannelImage(type: cid.type.rawValue, id: cid.id, url: url), completion: {
            completion?($0.error)
        })
    }

    // MARK: - private

    private func updateChannel(
        cid: ChannelId,
        request: UpdateChannelRequest,
        completion: (@Sendable (Error?) -> Void)?
    ) {
        apiClient.request(
            endpoint: .updateChannel(type: cid.type.rawValue, id: cid.id, updateChannelRequest: request)
        ) { [weak self] result in
            switch result {
            case let .success(payload):
                self?.database.write { session in
                    if let channel = payload.channel {
                        try session.saveChannel(payload: channel, query: nil, cache: nil)
                    }
                    for member in payload.members {
                        try session.saveMember(payload: member, channelId: cid)
                    }
                    if let message = payload.message {
                        try session.saveMessage(
                            payload: message,
                            syncOwnReactions: true,
                            skipDraftUpdate: false,
                            cache: nil
                        )
                    }
                } completion: { error in
                    completion?(error)
                }
            case let .failure(error):
                log.error(error)
                completion?(error)
            }
        }
    }

    private func updateChannelPartial(
        cid: ChannelId,
        request: UpdateChannelPartialRequest,
        completion: (@Sendable (Error?) -> Void)?
    ) {
        apiClient.request(
            endpoint: .updateChannelPartial(type: cid.type.rawValue, id: cid.id, updateChannelPartialRequest: request)
        ) { [weak self] result in
            switch result {
            case let .success(payload):
                self?.database.write { session in
                    if let channel = payload.channel {
                        try session.saveChannel(payload: channel, query: nil, cache: nil)
                    }
                    for member in payload.members {
                        try session.saveMember(payload: member, channelId: cid)
                    }
                } completion: { error in
                    completion?(error)
                }
            case let .failure(error):
                log.error(error)
                completion?(error)
            }
        }
    }

    /// When the channel was last left in a mid-page state (the user jumped to a message and
    /// navigated away before scrolling back to the bottom), the local cache still holds the
    /// mid-page slice and the corresponding `oldestMessageAt`/`newestMessageAt` bounds.
    ///
    /// On a fresh first-page fetch we want the message list to start empty and only get
    /// populated by the incoming first-page response, instead of briefly rendering the stale
    /// mid-page slice that the database observers would otherwise pick up. We achieve that
    /// by dropping the cached messages and resetting the bounds before the observers fire.
    ///
    /// The cleanup runs synchronously on the writable context so that observers started by the
    /// caller in parallel with `update` see a clean cache. The closure short-circuits when the
    /// channel is not in a mid-page state, so the common path is a single uncontested
    /// `performAndWait` followed by an early return.
    private func cleanStaleMidPageStateIfNeeded(
        for channelQuery: ChannelQuery,
        isInRecoveryMode: Bool
    ) {
        let isFirstPageFetch = channelQuery.pagination?.parameter == nil
        guard !isInRecoveryMode,
              isFirstPageFetch,
              let cid = channelQuery.cid else {
            return
        }

        let writableContext = database.writableContext
        writableContext.performAndWait {
            guard let channelDTO = writableContext.channel(cid: cid),
                  channelDTO.newestMessageAt != nil else { return }
            channelDTO.cleanAllMessagesExcludingLocalOnly()
            channelDTO.oldestMessageAt = nil
            channelDTO.newestMessageAt = nil
            do {
                if writableContext.hasChanges {
                    try writableContext.save()
                }
            } catch {
                log.error("Failed to clean stale mid-page state: \(error)", subsystems: .database)
                writableContext.reset()
            }
        }
    }
}

// MARK: - Async

extension ChannelUpdater {
    func acceptInvite(cid: ChannelId, message: String?) async throws {
        try await withCheckedThrowingContinuation { continuation in
            acceptInvite(cid: cid, message: message) { error in
                continuation.resume(with: error)
            }
        }
    }

    func addMembers(
        cid: ChannelId,
        members: [MemberInfo],
        systemMessage: SystemMessage? = nil,
        hideHistory: Bool,
        hideHistoryBefore: Date? = nil
    ) async throws {
        try await withCheckedThrowingContinuation { continuation in
            addMembers(
                cid: cid,
                members: members,
                systemMessage: systemMessage,
                hideHistory: hideHistory,
                hideHistoryBefore: hideHistoryBefore
            ) { error in
                continuation.resume(with: error)
            }
        }
    }

    func channelWatchers(for query: ChannelWatcherListQuery) async throws -> [ChatUser] {
        let payload = try await withCheckedThrowingContinuation { continuation in
            channelWatchers(query: query) { result in
                continuation.resume(with: result)
            }
        }
        guard let ids = payload.watchers?.map(\.id) else { return [] }
        return try await database.read { session in
            try ids.compactMap { try session.user(id: $0)?.asModel() }
        }
    }

    func createNewMessage(
        in cid: ChannelId,
        messageId: MessageId?,
        text: String,
        pinning: MessagePinning? = nil,
        isSilent: Bool,
        isSystem: Bool,
        command: String?,
        arguments: String?,
        attachments: [AnyAttachmentPayload] = [],
        mentionedUserIds: [UserId],
        mentionedHere: Bool = false,
        mentionedChannel: Bool = false,
        mentionedGroupIds: [String] = [],
        mentionedRoles: [String] = [],
        quotedMessageId: MessageId?,
        skipPush: Bool,
        skipEnrichUrl: Bool,
        restrictedVisibility: [UserId],
        extraData: [String: RawJSON]
    ) async throws -> ChatMessage {
        try await withCheckedThrowingContinuation { continuation in
            createNewMessage(
                in: cid,
                messageId: messageId,
                text: text,
                pinning: pinning,
                isSilent: isSilent,
                isSystem: isSystem,
                command: command,
                arguments: arguments,
                attachments: attachments,
                mentionedUserIds: mentionedUserIds,
                mentionedHere: mentionedHere,
                mentionedChannel: mentionedChannel,
                mentionedGroupIds: mentionedGroupIds,
                mentionedRoles: mentionedRoles,
                quotedMessageId: quotedMessageId,
                skipPush: skipPush,
                skipEnrichUrl: skipEnrichUrl,
                restrictedVisibility: restrictedVisibility,
                extraData: extraData
            ) { result in
                continuation.resume(with: result)
            }
        }
    }

    func deleteChannel(cid: ChannelId) async throws {
        try await withCheckedThrowingContinuation { continuation in
            deleteChannel(cid: cid) { error in
                continuation.resume(with: error)
            }
        }
    }

    func deleteFile(in cid: ChannelId, url: String) async throws {
        try await withCheckedThrowingContinuation { continuation in
            deleteFile(in: cid, url: url) { error in
                continuation.resume(with: error)
            }
        }
    }

    func deleteImage(in cid: ChannelId, url: String) async throws {
        try await withCheckedThrowingContinuation { continuation in
            deleteImage(in: cid, url: url) { error in
                continuation.resume(with: error)
            }
        }
    }

    func enableSlowMode(cid: ChannelId, cooldownDuration: Int) async throws {
        try await withCheckedThrowingContinuation { continuation in
            enableSlowMode(cid: cid, cooldownDuration: cooldownDuration) { error in
                continuation.resume(with: error)
            }
        }
    }

    func enrichUrl(_ url: URL) async throws -> LinkAttachmentPayload {
        try await withCheckedThrowingContinuation { continuation in
            enrichUrl(url) { result in
                continuation.resume(with: result)
            }
        }
    }

    func freezeChannel(_ freeze: Bool, cid: ChannelId) async throws {
        try await withCheckedThrowingContinuation { continuation in
            freezeChannel(freeze, cid: cid) { error in
                continuation.resume(with: error)
            }
        }
    }

    func hideChannel(cid: ChannelId, clearHistory: Bool) async throws {
        try await withCheckedThrowingContinuation { continuation in
            hideChannel(cid: cid, clearHistory: clearHistory) { error in
                continuation.resume(with: error)
            }
        }
    }

    func inviteMembers(cid: ChannelId, userIds: Set<UserId>) async throws {
        try await withCheckedThrowingContinuation { continuation in
            inviteMembers(cid: cid, userIds: userIds) { error in
                continuation.resume(with: error)
            }
        }
    }

    func loadMembersWithReads(
        in cid: ChannelId,
        membersPagination: Pagination,
        memberListSorting: [Sorting<ChannelMemberListSortingKey>]
    ) async throws -> [ChatChannelMember] {
        try await withCheckedThrowingContinuation { continuation in
            loadMembersWithReads(in: cid, membersPagination: membersPagination, memberListSorting: memberListSorting) { result in
                continuation.resume(with: result)
            }
        }
    }

    func loadPinnedMessages(in cid: ChannelId, query: PinnedMessagesQuery) async throws -> [ChatMessage] {
        try await withCheckedThrowingContinuation { continuation in
            loadPinnedMessages(in: cid, query: query) { result in
                continuation.resume(with: result)
            }
        }
    }

    func muteChannel(cid: ChannelId, expiration: Int? = nil) async throws {
        try await withCheckedThrowingContinuation { continuation in
            muteChannel(cid: cid, expiration: expiration) { error in
                continuation.resume(with: error)
            }
        }
    }

    func unmuteChannel(cid: ChannelId) async throws {
        try await withCheckedThrowingContinuation { continuation in
            unmuteChannel(cid: cid) { error in
                continuation.resume(with: error)
            }
        }
    }

    func rejectInvite(cid: ChannelId) async throws {
        try await withCheckedThrowingContinuation { continuation in
            rejectInvite(cid: cid) { error in
                continuation.resume(with: error)
            }
        }
    }

    func removeMembers(
        cid: ChannelId,
        userIds: Set<UserId>,
        systemMessage: SystemMessage? = nil
    ) async throws {
        try await withCheckedThrowingContinuation { continuation in
            removeMembers(
                cid: cid,
                userIds: userIds,
                systemMessage: systemMessage
            ) { error in
                continuation.resume(with: error)
            }
        }
    }

    func showChannel(cid: ChannelId) async throws {
        try await withCheckedThrowingContinuation { continuation in
            showChannel(cid: cid) { error in
                continuation.resume(with: error)
            }
        }
    }

    func startWatching(cid: ChannelId, includeScheduledMessages: Bool = false, isInRecoveryMode: Bool) async throws {
        try await withCheckedThrowingContinuation { continuation in
            startWatching(cid: cid, includeScheduledMessages: includeScheduledMessages, isInRecoveryMode: isInRecoveryMode) { error in
                continuation.resume(with: error)
            }
        }
    }

    func stopWatching(cid: ChannelId) async throws {
        try await withCheckedThrowingContinuation { continuation in
            stopWatching(cid: cid) { error in
                continuation.resume(with: error)
            }
        }
    }

    func truncateChannel(
        cid: ChannelId,
        skipPush: Bool,
        hardDelete: Bool,
        systemMessage: SystemMessage?
    ) async throws {
        try await withCheckedThrowingContinuation { continuation in
            truncateChannel(
                cid: cid,
                skipPush: skipPush,
                hardDelete: hardDelete,
                systemMessage: systemMessage
            ) { error in
                continuation.resume(with: error)
            }
        }
    }

    @discardableResult func update(
        channelQuery: ChannelQuery,
        memberSorting: [Sorting<ChannelMemberListSortingKey>] = []
    ) async throws -> ChannelPayload {
        // Just populate the closure since we select the endpoint based on it.
        var useCreateEndpoint: (@Sendable (ChannelId) -> Void)?
        if channelQuery.cid == nil {
            useCreateEndpoint = { _ in }
        }
        return try await withCheckedThrowingContinuation { continuation in
            update(
                channelQuery: channelQuery,
                isInRecoveryMode: false,
                onChannelCreated: useCreateEndpoint,
                actions: ChannelUpdateActions(updateMemberList: memberSorting),
                completion: { continuation.resume(with: $0) }
            )
        }
    }

    func update(
        cid: ChannelId,
        name: String?,
        imageURL: URL?,
        team: String?,
        members: Set<UserId>,
        invites: Set<UserId>,
        filterTags: Set<String>,
        autoTranslationLanguages: Set<TranslationLanguage>?,
        extraData: [String: RawJSON]
    ) async throws {
        try await withCheckedThrowingContinuation { continuation in
            updateChannel(
                cid: cid,
                name: name,
                imageURL: imageURL,
                team: team,
                members: members,
                invites: invites,
                filterTags: filterTags,
                autoTranslationLanguages: autoTranslationLanguages,
                extraData: extraData
            ) { error in
                continuation.resume(with: error)
            }
        }
    }

    func updatePartial(
        cid: ChannelId,
        name: String?,
        imageURL: URL?,
        team: String?,
        members: Set<UserId>,
        invites: Set<UserId>,
        filterTags: Set<String>,
        extraData: [String: RawJSON],
        unsetProperties: [String]
    ) async throws {
        try await withCheckedThrowingContinuation { continuation in
            partialChannelUpdate(
                cid: cid,
                name: name,
                imageURL: imageURL,
                team: team,
                members: members,
                invites: invites,
                filterTags: filterTags,
                extraData: extraData,
                unsetProperties: unsetProperties
            ) { error in
                continuation.resume(with: error)
            }
        }
    }

    func uploadFile(
        type: AttachmentType,
        localFileURL: URL,
        cid: ChannelId,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> UploadedAttachment {
        try await withCheckedThrowingContinuation { continuation in
            uploadFile(
                type: type,
                localFileURL: localFileURL,
                cid: cid,
                progress: progress
            ) { result in
                continuation.resume(with: result)
            }
        }
    }

    func loadMessages(with channelQuery: ChannelQuery, pagination: MessagesPagination) async throws -> [ChatMessage] {
        let payload = try await update(channelQuery: channelQuery.withPagination(pagination))
        guard let cid = channelQuery.cid else { return [] }
        guard let fromDate = payload.messages.first?.createdAt else { return [] }
        guard let toDate = payload.messages.last?.createdAt else { return [] }
        return try await messageRepository.messages(from: fromDate, to: toDate, in: cid)
    }

    func loadMessages(
        before messageId: MessageId?,
        limit: Int?,
        channelQuery: ChannelQuery,
        loaded: [ChatMessage]
    ) async throws {
        guard !paginationState.isLoadingPreviousMessages else { return }
        guard !paginationState.hasLoadedAllPreviousMessages else { return }
        let lastLocalMessageId: () -> MessageId? = { loaded.last { !$0.isLocalOnly }?.id }
        guard let messageId = messageId ?? paginationState.oldestFetchedMessage?.id ?? lastLocalMessageId() else {
            throw ClientError.ChannelEmptyMessages()
        }
        let limit = limit ?? channelQuery.pagination?.pageSize ?? .messagesPageSize
        let pagination = MessagesPagination(pageSize: limit, parameter: .lessThan(messageId))
        try await update(channelQuery: channelQuery.withPagination(pagination))
    }

    func loadMessages(
        after messageId: MessageId?,
        limit: Int?,
        channelQuery: ChannelQuery,
        loaded: [ChatMessage]
    ) async throws {
        guard !paginationState.isLoadingNextMessages else { return }
        guard !paginationState.hasLoadedAllNextMessages else { return }
        guard let messageId = messageId ?? paginationState.newestFetchedMessage?.id ?? loaded.first?.id else {
            throw ClientError.ChannelEmptyMessages()
        }
        let limit = limit ?? channelQuery.pagination?.pageSize ?? .messagesPageSize
        let pagination = MessagesPagination(pageSize: limit, parameter: .greaterThan(messageId))
        try await update(channelQuery: channelQuery.withPagination(pagination))
    }

    func loadMessages(
        around messageId: MessageId,
        limit: Int?,
        channelQuery: ChannelQuery,
        loaded: [ChatMessage]
    ) async throws {
        guard !paginationState.isLoadingMiddleMessages else { return }
        let limit = limit ?? channelQuery.pagination?.pageSize ?? .messagesPageSize
        let pagination = MessagesPagination(pageSize: limit, parameter: .around(messageId))
        try await update(channelQuery: channelQuery.withPagination(pagination))
    }
}

extension ChannelUpdater {
    /// Additional operations while updating the channel.
    struct ChannelUpdateActions {
        /// Store members in channel payload for corresponding member list query consisting of cid and sorting.
        ///
        /// If nil, member list query is not updated, if non-nil, corresponding member list query is updated.
        ///
        /// - Note: Used by the state layer which creates default (all channel members) member list query internally.
        let updateMemberList: [Sorting<ChannelMemberListSortingKey>]?
    }
}

extension CheckedContinuation where T == Void, E == Error {
    func resume(with error: Error?) {
        if let error {
            resume(throwing: error)
        } else {
            resume(returning: ())
        }
    }
}

extension ChannelQuery {
    func withPagination(_ pagination: MessagesPagination) -> Self {
        var result = self
        result.pagination = pagination
        return result
    }

    func withOptions(forWatching watch: Bool) -> Self {
        var result = self
        result.options = watch ? .all : .state
        return result
    }
}
