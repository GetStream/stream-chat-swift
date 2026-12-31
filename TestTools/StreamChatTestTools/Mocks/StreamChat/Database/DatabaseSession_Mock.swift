//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation
@testable import StreamChat

/// This class allows you to wrap an existing `DatabaseSession` and adjust the behavior of its methods.
class DatabaseSession_Mock: DatabaseSession {
    /// The wrapped session
    let underlyingSession: DatabaseSession

    /// If set to a non-nil value, the error is returned from all throwing methods of the session
    @Atomic var errorToReturn: Error?

    init(underlyingSession: DatabaseSession) {
        self.underlyingSession = underlyingSession
    }

    var markChannelAsReadParams: (cid: ChannelId, userId: UserId, at: Date)?
    var markChannelAsUnreadParams: (cid: ChannelId, userId: UserId)?

    func addReaction(
        to messageId: MessageId,
        type: MessageReactionType,
        score: Int,
        enforceUnique: Bool,
        extraData: [String: RawJSON],
        localState: LocalReactionState?
    ) throws -> MessageReactionDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.addReaction(
            to: messageId,
            type: type,
            score: score,
            enforceUnique: enforceUnique,
            extraData: extraData,
            localState: localState
        )
    }

    func removeReaction(from messageId: MessageId, type: MessageReactionType, on version: String?) throws -> MessageReactionDTO? {
        try throwErrorIfNeeded()
        return try underlyingSession.removeReaction(from: messageId, type: type, on: version)
    }

    func saveCurrentDevice(_ deviceId: String) throws {
        try throwErrorIfNeeded()
        return try underlyingSession.saveCurrentDevice(deviceId)
    }

    func saveCurrentUserMutedUsers(_ mutedUsers: [MutedUserPayload]) throws -> [UserDTO] {
        try throwErrorIfNeeded()
        return try underlyingSession.saveCurrentUserMutedUsers(mutedUsers)
    }

    func saveCurrentUserDevices(_ devices: [Device], clearExisting: Bool) throws -> [DeviceDTO] {
        try throwErrorIfNeeded()
        return try underlyingSession.saveCurrentUserDevices(devices, clearExisting: clearExisting)
    }

    func saveChannelList(payload: ChannelListPayload, query: ChannelListQuery?) -> [ChannelDTO] {
        underlyingSession.saveChannelList(payload: payload, query: query)
    }

    func loadPredefinedFilter(for query: ChannelListQuery) -> ChannelListQuery? {
        underlyingSession.loadPredefinedFilter(for: query)
    }

    func saveQuery(query: ReactionListQuery) throws -> ReactionListQueryDTO? {
        try underlyingSession.saveQuery(query: query)
    }

    func saveReminder(payload: ReminderPayload, cache: PreWarmedCache?) throws -> MessageReminderDTO {
        try underlyingSession.saveReminder(payload: payload, cache: cache)
    }

    func deleteReminder(messageId: MessageId) {
        underlyingSession.deleteReminder(messageId: messageId)
    }

    func createNewScheduledMessage(
        id: String,
        cid: ChannelId,
        content: ScheduledMessageContent,
        scheduledAt: Date
    ) throws -> ScheduledMessageDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.createNewScheduledMessage(id: id, cid: cid, content: content, scheduledAt: scheduledAt)
    }

    func updateScheduledMessage(
        id: String,
        content: ScheduledMessageContent?,
        scheduledAt: Date?
    ) throws -> ScheduledMessageDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.updateScheduledMessage(id: id, content: content, scheduledAt: scheduledAt)
    }

    func scheduledMessagesUsage(cid: ChannelId) throws -> ScheduledMessagesUsage {
        try throwErrorIfNeeded()
        return try underlyingSession.scheduledMessagesUsage(cid: cid)
    }

    func saveScheduledMessage(payload: ScheduledMessageResponse) throws -> ScheduledMessageDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.saveScheduledMessage(payload: payload)
    }

    func scheduledMessage(id: String) -> ScheduledMessageDTO? {
        underlyingSession.scheduledMessage(id: id)
    }

    func deleteScheduledMessage(id: String) {
        underlyingSession.deleteScheduledMessage(id: id)
    }

    func saveScheduledMessages(payload: [ScheduledMessageResponse], cid: ChannelId) {
        underlyingSession.saveScheduledMessages(payload: payload, cid: cid)
    }

    func deleteScheduledMessages(notIn ids: Set<String>, cid: ChannelId?) {
        underlyingSession.deleteScheduledMessages(notIn: ids, cid: cid)
    }

    func rescueScheduledMessagesStuckInSyncing() {
        underlyingSession.rescueScheduledMessagesStuckInSyncing()
    }

    func restartFailedUploadsOfPendingScheduledMessages() {
        underlyingSession.restartFailedUploadsOfPendingScheduledMessages()
    }

    func restartFailedScheduledMessageDeletes() {
        underlyingSession.restartFailedScheduledMessageDeletes()
    }

    func saveUserGroup(payload: UserGroup) throws -> UserGroupDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.saveUserGroup(payload: payload)
    }

    func saveUserGroupMember(payload: UserGroupMember) throws -> UserGroupMemberDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.saveUserGroupMember(payload: payload)
    }

    func deleteUserGroup(id: String) {
        underlyingSession.deleteUserGroup(id: id)
    }

    func saveChannel(
        payload: ChannelDetailPayload,
        query: ChannelListQuery?,
        cache: PreWarmedCache?
    ) throws -> ChannelDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.saveChannel(payload: payload, query: query, cache: cache)
    }

    func saveUser(payload: UserPayload, query: UserListQuery?, cache: PreWarmedCache?) throws -> UserDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.saveUser(payload: payload, query: query, cache: cache)
    }

    func saveUser(fullResponse: FullUserResponse, query: UserListQuery?, cache: PreWarmedCache?) throws -> UserDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.saveUser(fullResponse: fullResponse, query: query, cache: cache)
    }

    func saveUser(ownResponse: OwnUserResponse) throws -> UserDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.saveUser(ownResponse: ownResponse)
    }

    func saveUsers(payload: UserListPayload, query: UserListQuery?) -> [UserDTO] {
        underlyingSession.saveUsers(payload: payload, query: query)
    }

    func saveQuery(query: UserListQuery) throws -> UserListQueryDTO? {
        try throwErrorIfNeeded()
        return try underlyingSession.saveQuery(query: query)
    }

    func userListQuery(filterHash: String) -> UserListQueryDTO? {
        underlyingSession.userListQuery(filterHash: filterHash)
    }

    func user(id: UserId) -> UserDTO? {
        underlyingSession.user(id: id)
    }

    func deleteQuery(_ query: UserListQuery) {
        underlyingSession.deleteQuery(query)
    }

    func removeChannels(cids: Set<ChannelId>) {
        underlyingSession.removeChannels(cids: cids)
    }

    func saveCurrentUser(payload: CurrentUserPayload) throws -> CurrentUserDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.saveCurrentUser(payload: payload)
    }

    func saveCurrentUser(fullResponse: FullUserResponse) throws -> CurrentUserDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.saveCurrentUser(fullResponse: fullResponse)
    }

    func saveCurrentUserUnreadCount(count: UnreadCountPayload) throws {
        try throwErrorIfNeeded()
        try underlyingSession.saveCurrentUserUnreadCount(count: count)
    }

    func mergeCurrentUserUnreadChannelCountsByGroup(_ unreadChannelCountsByGroup: [String: Int]) throws {
        try throwErrorIfNeeded()
        try underlyingSession.mergeCurrentUserUnreadChannelCountsByGroup(unreadChannelCountsByGroup)
    }

    func adjustUnreadChannelCount(forGroup groupKey: String, by delta: Int) {
        underlyingSession.adjustUnreadChannelCount(forGroup: groupKey, by: delta)
    }

    func updateFilteredGroupUnreadChannelCounts(for queries: [ChannelListQueryDTO]) {
        underlyingSession.updateFilteredGroupUnreadChannelCounts(for: queries)
    }

    func deleteDevice(id: DeviceId) {
        underlyingSession.deleteDevice(id: id)
    }

    var currentUser: CurrentUserDTO? { underlyingSession.currentUser }

    func deleteCurrentUser() {
        underlyingSession.deleteCurrentUser()
    }

    func savePushPreference(id: String, payload: PushPreference) throws -> PushPreferenceDTO {
        try underlyingSession.savePushPreference(id: id, payload: payload)
    }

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
        location: NewLocationInfo? = nil,
        restrictedVisibility: [UserId] = [],
        extraData: [String: RawJSON]
    ) throws -> MessageDTO {
        try throwErrorIfNeeded()

        return try underlyingSession.createNewMessage(
            in: cid,
            messageId: messageId,
            text: text,
            pinning: pinning,
            command: command,
            arguments: arguments,
            parentMessageId: parentMessageId,
            attachments: attachments,
            mentionedUserIds: mentionedUserIds,
            showReplyInChannel: showReplyInChannel,
            isSilent: isSilent,
            isSystem: isSystem,
            quotedMessageId: quotedMessageId,
            createdAt: createdAt,
            skipPush: skipPush,
            skipEnrichUrl: skipEnrichUrl,
            poll: poll,
            location: location,
            restrictedVisibility: restrictedVisibility,
            extraData: extraData
        )
    }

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
    ) throws -> MessageDTO {
        try underlyingSession.createNewDraftMessage(
            in: cid,
            text: text,
            command: command,
            arguments: arguments,
            parentMessageId: parentMessageId,
            attachments: attachments,
            mentionedUserIds: mentionedUserIds,
            showReplyInChannel: showReplyInChannel,
            isSilent: isSilent,
            quotedMessageId: quotedMessageId,
            extraData: extraData
        )
    }

    func saveMessage(
        payload: MessagePayload,
        syncOwnReactions: Bool,
        skipDraftUpdate: Bool,
        cache: PreWarmedCache?
    ) throws -> MessageDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.saveMessage(
            payload: payload,
            syncOwnReactions: syncOwnReactions,
            skipDraftUpdate: skipDraftUpdate,
            cache: cache
        )
    }

    func saveMessage(
        payload: MessagePayload,
        syncOwnReactions: Bool,
        cache: PreWarmedCache?
    ) throws -> MessageDTO {
        try saveMessage(payload: payload, syncOwnReactions: syncOwnReactions, skipDraftUpdate: false, cache: cache)
    }

    func saveMessage(
        payload: MessagePayload,
        channelDTO: ChannelDTO,
        syncOwnReactions: Bool,
        skipDraftUpdate: Bool,
        cache: PreWarmedCache?
    ) throws -> MessageDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.saveMessage(
            payload: payload,
            channelDTO: channelDTO,
            syncOwnReactions: syncOwnReactions,
            skipDraftUpdate: skipDraftUpdate,
            cache: cache
        )
    }

    func saveMessage(
        payload: MessagePayload,
        channelDTO: ChannelDTO,
        syncOwnReactions: Bool,
        cache: PreWarmedCache?
    ) throws -> MessageDTO {
        try saveMessage(
            payload: payload,
            channelDTO: channelDTO,
            syncOwnReactions: syncOwnReactions,
            skipDraftUpdate: false,
            cache: cache
        )
    }

    func saveMessages(_ messages: [MessageResponse], syncOwnReactions: Bool) -> [MessageDTO] {
        underlyingSession.saveMessages(messages, syncOwnReactions: syncOwnReactions)
    }

    func saveMessageSearch(payload: SearchResponse, for query: MessageSearchQuery) -> [MessageDTO] {
        underlyingSession.saveMessageSearch(payload: payload, for: query)
    }

    func saveLocation(payload: SharedLocation, cache: PreWarmedCache?) throws -> SharedLocationDTO {
        try underlyingSession.saveLocation(payload: payload, cache: cache)
    }

    func pin(message: MessageDTO, pinning: MessagePinning) throws {
        try throwErrorIfNeeded()
        return try underlyingSession.pin(message: message, pinning: pinning)
    }

    func unpin(message: MessageDTO) {
        underlyingSession.unpin(message: message)
    }

    func message(id: MessageId) -> MessageDTO? {
        underlyingSession.message(id: id)
    }

    func messageExists(id: MessageId) -> Bool {
        underlyingSession.messageExists(id: id)
    }

    func delete(message: MessageDTO) {
        underlyingSession.delete(message: message)
    }

    func delete(mute: ChannelMuteDTO) {
        underlyingSession.delete(mute: mute)
    }

    func saveDraftMessage(payload: DraftPayload, for cid: ChannelId, cache: PreWarmedCache?) throws -> MessageDTO {
        try underlyingSession.saveDraftMessage(payload: payload, for: cid, cache: cache)
    }

    func deleteDraftMessage(in cid: ChannelId, threadId: MessageId?) {
        underlyingSession.deleteDraftMessage(in: cid, threadId: threadId)
    }

    func rescueMessagesStuckInSending() {
        underlyingSession.rescueMessagesStuckInSending()
    }
    
    func loadMessages(from fromIncludingDate: Date, to toIncludingDate: Date, in cid: ChannelId, sortAscending: Bool) throws -> [MessageDTO] {
        try underlyingSession.loadMessages(from: fromIncludingDate, to: toIncludingDate, in: cid, sortAscending: sortAscending)
    }
    
    func loadReplies(from fromIncludingDate: Date, to toIncludingDate: Date, in messageId: MessageId, sortAscending: Bool) throws -> [MessageDTO] {
        try underlyingSession.loadReplies(from: fromIncludingDate, to: toIncludingDate, in: messageId, sortAscending: sortAscending)
    }

    func reaction(messageId: MessageId, userId: UserId, type: MessageReactionType) -> MessageReactionDTO? {
        underlyingSession.reaction(messageId: messageId, userId: userId, type: type)
    }

    func saveReaction(payload: MessageReactionPayload, query: ReactionListQuery?, cache: PreWarmedCache?) throws -> MessageReactionDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.saveReaction(payload: payload, query: query, cache: cache)
    }

    func saveReactions(payload: MessageReactionsPayload, query: ReactionListQuery?) -> [MessageReactionDTO] {
        underlyingSession.saveReactions(payload: payload, query: query)
    }

    func delete(reaction: MessageReactionDTO) {
        underlyingSession.delete(reaction: reaction)
    }

    func saveChannelRead(payload: ChannelReadPayload, for cid: ChannelId, cache: PreWarmedCache?) throws -> ChannelReadDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.saveChannelRead(payload: payload, for: cid, cache: cache)
    }

    func markChannelAsRead(cid: ChannelId, userId: UserId, at: Date) {
        markChannelAsReadParams = (cid, userId, at)
        underlyingSession.markChannelAsRead(cid: cid, userId: userId, at: at)
    }

    func markChannelAsUnread(cid: ChannelId, by userId: UserId) {
        markChannelAsUnreadParams = (cid, userId)
        underlyingSession.markChannelAsUnread(cid: cid, by: userId)
    }

    func clearSoftUnread(for cid: ChannelId, userId: UserId) {
        underlyingSession.clearSoftUnread(for: cid, userId: userId)
    }

    func updateChannelRead(_ read: ChannelReadDTO, changes: (ChannelReadDTO) -> Void) {
        underlyingSession.updateChannelRead(read, changes: changes)
    }
    
    func markChannelAsUnread(for cid: ChannelId, userId: UserId, from request: MarkUnreadRequest, lastReadMessageId: MessageId?, lastReadAt: Date?, unreadMessagesCount: Int?) {
        underlyingSession.markChannelAsUnread(
            for: cid,
            userId: userId,
            from: request,
            lastReadMessageId: lastReadMessageId,
            lastReadAt: lastReadAt,
            unreadMessagesCount: unreadMessagesCount
        )
    }

    func loadChannelRead(cid: ChannelId, userId: String) -> ChannelReadDTO? {
        underlyingSession.loadChannelRead(cid: cid, userId: userId)
    }

    func loadChannelReads(for userId: UserId) -> [ChannelReadDTO] {
        underlyingSession.loadChannelReads(for: userId)
    }

    func saveQuery(query: ChannelListQuery, predefinedFilter: PredefinedFilterPayload?) -> ChannelListQueryDTO {
        underlyingSession.saveQuery(query: query, predefinedFilter: predefinedFilter)
    }

    func channelListQuery(_ query: ChannelListQuery) -> ChannelListQueryDTO? {
        underlyingSession.channelListQuery(query)
    }

    func loadAllChannelListQueries() -> [ChannelListQueryDTO] {
        underlyingSession.loadAllChannelListQueries()
    }

    func loadFilteredGroupChannelListQueries() -> [ChannelListQueryDTO] {
        underlyingSession.loadFilteredGroupChannelListQueries()
    }

    func unlinkGroupedChannels(in groupKey: String) throws {
        try throwErrorIfNeeded()
        try underlyingSession.unlinkGroupedChannels(in: groupKey)
    }

    func canLinkChannel(_ channel: ChannelDTO, toGroup groupKey: String) throws -> Bool {
        try throwErrorIfNeeded()
        return try underlyingSession.canLinkChannel(channel, toGroup: groupKey)
    }
    
    func saveChannel(
        payload: ChannelPayload,
        query: ChannelListQuery?,
        cache: PreWarmedCache?
    ) throws -> ChannelDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.saveChannel(payload: payload, query: query, cache: cache)
    }

    func channel(cid: ChannelId) -> ChannelDTO? {
        underlyingSession.channel(cid: cid)
    }

    func saveMember(
        payload: MemberPayload,
        channelId: ChannelId,
        query: ChannelMemberListQuery?,
        cache: PreWarmedCache?
    ) throws -> MemberDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.saveMember(payload: payload, channelId: channelId, query: query, cache: cache)
    }

    func saveMembers(response: MembersResponse, channelId: ChannelId, query: ChannelMemberListQuery?) -> [MemberDTO] {
        underlyingSession.saveMembers(response: response, channelId: channelId, query: query)
    }

    func member(userId: UserId, cid: ChannelId) -> MemberDTO? {
        underlyingSession.member(userId: userId, cid: cid)
    }

    func saveMemberInfo(
        payload: MemberInfoPayload,
        userId: UserId,
        cid: ChannelId,
        cache: PreWarmedCache?
    ) -> MemberInfoDTO {
        underlyingSession.saveMemberInfo(payload: payload, userId: userId, cid: cid, cache: cache)
    }

    func channelMemberListQuery(queryHash: String) -> ChannelMemberListQueryDTO? {
        underlyingSession.channelMemberListQuery(queryHash: queryHash)
    }

    func saveQuery(_ query: ChannelMemberListQuery) throws -> ChannelMemberListQueryDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.saveQuery(query)
    }

    func attachment(id: AttachmentId) -> AttachmentDTO? {
        underlyingSession.attachment(id: id)
    }

    func saveAttachment(payload: MessageAttachmentPayload, id: AttachmentId) throws -> AttachmentDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.saveAttachment(payload: payload, id: id)
    }

    func createNewAttachment(attachment: AnyAttachmentPayload, id: AttachmentId) throws -> AttachmentDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.createNewAttachment(attachment: attachment, id: id)
    }

    func delete(attachment: AttachmentDTO) {
        underlyingSession.delete(attachment: attachment)
    }
    
    func allLocallyDownloadedAttachments() -> [StreamChat.AttachmentDTO] {
        underlyingSession.allLocallyDownloadedAttachments()
    }

    func saveChannelMute(
        payload: MutedChannelPayload
    ) throws -> ChannelMuteDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.saveChannelMute(payload: payload)
    }

    func delete(query: ChannelListQuery) {
        underlyingSession.delete(query: query)
    }

    func saveMessage(payload: SearchResultMessage, for query: MessageSearchQuery, cache: PreWarmedCache?) throws -> MessageDTO {
        try throwErrorIfNeeded()
        return try underlyingSession.saveMessage(payload: payload, for: query, cache: cache)
    }

    func deleteQuery(_ query: MessageSearchQuery) {
        underlyingSession.deleteQuery(query)
    }

    func saveQuery(query: MessageSearchQuery) -> MessageSearchQueryDTO {
        underlyingSession.saveQuery(query: query)
    }
    
    func allQueuedRequests() -> [QueuedRequestDTO] {
        underlyingSession.allQueuedRequests()
    }

    func deleteQueuedRequest(id: String) {
        underlyingSession.deleteQueuedRequest(id: id)
    }

    func loadOrCreateChannelRead(
        cid: StreamChat.ChannelId,
        userId: StreamChat.UserId
    ) -> StreamChat.ChannelReadDTO? {
        underlyingSession.loadChannelRead(cid: cid, userId: userId)
    }

    func thread(parentMessageId: MessageId, cache: PreWarmedCache?) -> ThreadDTO? {
        underlyingSession.thread(parentMessageId: parentMessageId, cache: cache)
    }

    func saveThreadList(payload: ThreadListPayload) -> [ThreadDTO] {
        underlyingSession.saveThreadList(payload: payload)
    }

    func saveThreadParticipant(payload: ThreadParticipantPayload, threadId: String, cache: PreWarmedCache?) throws -> ThreadParticipantDTO {
        try underlyingSession.saveThreadParticipant(payload: payload, threadId: threadId, cache: cache)
    }

    func saveThread(payload: ThreadPayload, cache: PreWarmedCache?) throws -> ThreadDTO {
        try underlyingSession.saveThread(payload: payload, cache: cache)
    }

    func saveThread(partialPayload: ThreadPartialPayload) throws -> ThreadDTO? {
        try underlyingSession.saveThread(partialPayload: partialPayload)
    }

    func saveThreadRead(payload: ThreadReadPayload, parentMessageId: String, cache: PreWarmedCache?) throws -> ThreadReadDTO {
        try underlyingSession.saveThreadRead(payload: payload, parentMessageId: parentMessageId, cache: cache)
    }
    
    func deleteAllThreads() throws {
        try underlyingSession.deleteAllThreads()
    }

    func delete(thread: ThreadDTO) {
        underlyingSession.delete(thread: thread)
    }

    func loadThreadRead(parentMessageId: MessageId, userId: String) -> StreamChat.ThreadReadDTO? {
        underlyingSession.loadThreadRead(parentMessageId: parentMessageId, userId: userId)
    }

    func loadThreadReads(for userId: UserId) -> [ThreadReadDTO] {
        underlyingSession.loadThreadReads(for: userId)
    }

    func incrementThreadUnreadCount(parentMessageId: MessageId, for userId: String) -> ThreadReadDTO? {
        underlyingSession.incrementThreadUnreadCount(parentMessageId: parentMessageId, for: userId)
    }

    var markThreadAsReadCallCount = 0
    var markThreadAsReadCalledWith: (MessageId, UserId, Date)?

    func markThreadAsRead(parentMessageId: MessageId, userId: UserId, at readAt: Date) {
        markThreadAsReadCallCount += 1
        markThreadAsReadCalledWith = (parentMessageId, userId, readAt)
        underlyingSession.markThreadAsRead(parentMessageId: parentMessageId, userId: userId, at: readAt)
    }

    var markThreadAsUnreadCallCount = 0
    var markThreadAsUnreadCalledWith: (MessageId, UserId)?

    func markThreadAsUnread(for parentMessageId: MessageId, userId: UserId) {
        markThreadAsUnreadCallCount += 1
        markThreadAsUnreadCalledWith = (parentMessageId, userId)
        underlyingSession.markThreadAsUnread(for: parentMessageId, userId: userId)
    }
    
    func savePoll(payload: PollPayload, cache: PreWarmedCache?, fromEvent: Bool) throws -> PollDTO {
        try underlyingSession.savePoll(payload: payload, cache: cache, fromEvent: fromEvent)
    }
    
    func savePolls(payload: QueryPollsResponse, query: PollListQuery) -> [PollDTO] {
        underlyingSession.savePolls(payload: payload, query: query)
    }

    func savePollVotes(
        payload: PollVoteListResponse,
        query: PollVoteListQuery?,
        cache: PreWarmedCache?
    ) throws -> [PollVoteDTO] {
        try underlyingSession.savePollVotes(payload: payload, query: query, cache: cache)
    }
    
    func savePollVote(
        payload: PollVotePayload,
        query: PollVoteListQuery?,
        cache: PreWarmedCache?
    ) throws -> PollVoteDTO {
        try underlyingSession.savePollVote(payload: payload, query: query, cache: cache)
    }
    
    func savePollVote(
        voteId: String?,
        pollId: String,
        optionId: String?,
        answerText: String?,
        userId: String?,
        query: PollVoteListQuery?
    ) throws -> PollVoteDTO {
        try underlyingSession.savePollVote(
            voteId: voteId,
            pollId: pollId,
            optionId: optionId,
            answerText: answerText,
            userId: userId,
            query: query
        )
    }
    
    func poll(id: String) throws -> PollDTO? {
        try underlyingSession.poll(id: id)
    }
    
    func option(id: String, pollId: String) throws -> PollOptionDTO? {
        try underlyingSession.option(id: id, pollId: pollId)
    }
    
    func pollVote(id: String, pollId: String) throws -> PollVoteDTO? {
        try underlyingSession.pollVote(id: id, pollId: pollId)
    }
    
    func pollVotes(for userId: String, pollId: String) throws -> [PollVoteDTO] {
        try underlyingSession.pollVotes(for: userId, pollId: pollId)
    }
    
    func deletePoll(pollId: String) throws -> PollDTO? {
        try underlyingSession.deletePoll(pollId: pollId)
    }

    func deletePollOption(id: String, pollId: String) throws {
        try underlyingSession.deletePollOption(id: id, pollId: pollId)
    }

    func savePollOption(payload: PollOptionPayload, pollId: String, cache: PreWarmedCache?) throws -> PollOptionDTO {
        try underlyingSession.savePollOption(payload: payload, pollId: pollId, cache: cache)
    }
    
    func removePollVote(with id: String, pollId: String) throws -> PollVoteDTO? {
        try underlyingSession.removePollVote(with: id, pollId: pollId)
    }
    
    func linkVote(with id: String, in pollId: String, to filterHash: String?) throws {
        try underlyingSession.linkVote(with: id, in: pollId, to: filterHash)
    }
    
    func delete(pollVote: PollVoteDTO) {
        underlyingSession.delete(pollVote: pollVote)
    }
}

private extension DatabaseSession_Mock {
    func throwErrorIfNeeded() throws {
        guard let error = errorToReturn else { return }
        throw error
    }
}

extension DatabaseSession {
    @discardableResult
    func saveMessage(
        payload: MessagePayload,
        syncOwnReactions: Bool,
        cache: PreWarmedCache?
    ) throws -> MessageDTO {
        try saveMessage(
            payload: payload,
            syncOwnReactions: syncOwnReactions,
            skipDraftUpdate: false,
            cache: cache
        )
    }

    @discardableResult
    func saveMessage(
        payload: MessagePayload,
        channelDTO: ChannelDTO,
        syncOwnReactions: Bool,
        cache: PreWarmedCache?
    ) throws -> MessageDTO {
        try saveMessage(
            payload: payload,
            channelDTO: channelDTO,
            syncOwnReactions: syncOwnReactions,
            skipDraftUpdate: false,
            cache: cache
        )
    }
}
