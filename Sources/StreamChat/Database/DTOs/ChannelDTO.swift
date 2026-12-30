//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import CoreData
import Foundation

@objc(ChannelDTO)
class ChannelDTO: NSManagedObject {
    // The cid without the channel type.
    @NSManaged var id: String?
    // The channel id which includes channelType:channelId.
    @NSManaged var cid: String
    @NSManaged var name: String?
    @NSManaged var imageURL: URL?
    @NSManaged var typeRawValue: String
    @NSManaged var extraData: Data
    @NSManaged var group: String?
    @NSManaged var config: ChannelConfigDTO
    @NSManaged var filterTags: Set<ChannelFilterTagDTO>
    @NSManaged var ownCapabilities: [String]

    @NSManaged var createdAt: DBDate
    @NSManaged var deletedAt: DBDate?
    @NSManaged var defaultSortingAt: DBDate
    @NSManaged var queryTimestamp: DBDate
    @NSManaged var touchedAt: DBDate?
    @NSManaged var updatedAt: DBDate
    @NSManaged var lastMessageAt: DBDate?

    // The oldest message of the channel we have locally coming from a regular channel query.
    // This property only lives locally, and it is useful to filter out older pinned/quoted messages
    // that do not belong to the regular channel query.
    @NSManaged var oldestMessageAt: DBDate?

    // Used for paginating newer messages while jumping to a mid-page.
    // We want to avoid new messages being inserted in the UI if we are in a mid-page.
    @NSManaged var newestMessageAt: DBDate?

    // This field is also used to implement the `clearHistory` option when hiding the channel.
    @NSManaged var truncatedAt: DBDate?

    @NSManaged var isDisabled: Bool
    @NSManaged var isHidden: Bool

    @NSManaged var watcherCount: Int64
    @NSManaged var memberCount: Int64
    @NSManaged var activeMemberCount: NSNumber?
    @NSManaged var messageCount: NSNumber?

    @NSManaged var isFrozen: Bool
    @NSManaged var cooldownDuration: Int
    @NSManaged var team: String?

    @NSManaged var isAutoTranslationEnabled: Bool
    // A comma separated list of language codes the channel is translated to.
    @NSManaged var autoTranslationLanguage: String?
    
    @NSManaged var isBlocked: Bool
    
    @NSManaged var pushPreference: PushPreferenceDTO?

    // MARK: - Queries

    // The channel list queries the channel is a part of
    @NSManaged var queries: Set<ChannelListQueryDTO>

    // MARK: - Relationships

    @NSManaged var createdBy: UserDTO?
    @NSManaged var truncatedBy: UserDTO?
    @NSManaged var members: Set<MemberDTO>
    @NSManaged var threads: Set<ThreadDTO>

    /// If the current user is a member of the channel, this is their MemberDTO
    @NSManaged var membership: MemberDTO?
    @NSManaged var currentlyTypingUsers: Set<UserDTO>
    @NSManaged var typingMemberInfos: Set<MemberInfoDTO>
    @NSManaged var messages: Set<MessageDTO>
    @NSManaged var pinnedMessages: Set<MessageDTO>
    @NSManaged var pendingMessages: Set<MessageDTO>
    @NSManaged var reads: Set<ChannelReadDTO>

    /// Helper properties used for sorting channels with unread counts of the current user.
    @NSManaged var currentUserUnreadMessagesCount: Int32
    @NSManaged var hasUnreadSorting: Int16

    @NSManaged var watchers: Set<UserDTO>
    @NSManaged var memberListQueries: Set<ChannelMemberListQueryDTO>
    @NSManaged var draftMessage: MessageDTO?
    @NSManaged var activeLiveLocations: Set<SharedLocationDTO>
    @NSManaged var scheduledMessages: Set<ScheduledMessageDTO>

    /// If the current channel is muted by the current user, `mute` contains details.
    @NSManaged var mute: ChannelMuteDTO?

    override func willSave() {
        super.willSave()

        guard !isDeleted else {
            return
        }

        // Update the unreadMessagesCount for the current user.
        // At the moment this computed property is used for `hasUnread` and `unreadCount` automatic channel list filtering.
        if let currentUserId = managedObjectContext?.currentUser?.user.id {
            let currentUserUnread = reads.first(where: { $0.user.id == currentUserId })
            let newUnreadCount = currentUserUnread?.unreadMessageCount ?? 0
            let newHasUnreadSorting: Int16 = (newUnreadCount > 0 || (currentUserUnread?.softUnread ?? false)) ? 1 : 0
            if newUnreadCount != currentUserUnreadMessagesCount {
                currentUserUnreadMessagesCount = newUnreadCount
            }
            if newHasUnreadSorting != hasUnreadSorting {
                hasUnreadSorting = newHasUnreadSorting
            }
        }

        // Changes to `truncatedAt` or to the message-page bounds (`oldestMessageAt` /
        // `newestMessageAt`) affect which linked messages belong to the channel's
        // active page (see `MessageDTO.channelMessagesPredicate`). NSFetchedResultsController
        // does not re-evaluate cached rows when only the parent ChannelDTO changes,
        // so mark linked messages as dirty to nudge any active FRC into re-running
        // its predicate against them.
        let changedKeys = changedValues().keys
        let pageBoundsDidChange = changedKeys.contains("truncatedAt")
            || changedKeys.contains("oldestMessageAt")
            || changedKeys.contains("newestMessageAt")
        if pageBoundsDidChange {
            messages
                .filter { !$0.hasChanges }
                .forEach {
                    // Simulate an update
                    $0.willChangeValue(for: \.id)
                    $0.didChangeValue(for: \.id)
                }
        }

        // When truncating the channel, we need to reset the newestMessageAt so that
        // the channel can render newer messages in the UI.
        if changedKeys.contains("truncatedAt"), newestMessageAt != nil {
            newestMessageAt = nil
        }
        
        // Update the date for sorting every time new message in this channel arrive.
        // This will ensure that the channel list is updated/sorted when new message arrives.
        // Note: If a channel is truncated, the server will update the lastMessageAt to a minimum value, and not remove it.
        // So, if lastMessageAt is nil or is equal to distantPast, we need to fallback to createdAt.
        var lastDate = lastMessageAt ?? createdAt
        if lastDate.bridgeDate <= .distantPast {
            lastDate = createdAt
        }
        if lastDate != defaultSortingAt {
            defaultSortingAt = lastDate
        }
        let newQueryTimestamp = max(lastDate.bridgeDate, touchedAt?.bridgeDate ?? .distantPast).bridgeDate
        if newQueryTimestamp != queryTimestamp {
            queryTimestamp = newQueryTimestamp
        }
    }

    /// The fetch request that returns all existed channels from the database
    static var allChannelsFetchRequest: NSFetchRequest<ChannelDTO> {
        let request = NSFetchRequest<ChannelDTO>(entityName: ChannelDTO.entityName)
        request.sortDescriptors = [NSSortDescriptor(keyPath: \ChannelDTO.updatedAt, ascending: false)]
        return request
    }

    static func fetchRequest(for cid: ChannelId) -> NSFetchRequest<ChannelDTO> {
        let request = NSFetchRequest<ChannelDTO>(entityName: ChannelDTO.entityName)
        ChannelDTO.applyPrefetchingState(to: request)
        request.sortDescriptors = [NSSortDescriptor(keyPath: \ChannelDTO.updatedAt, ascending: false)]
        request.predicate = NSPredicate(format: "cid == %@", cid.rawValue)
        return request
    }

    static func load(cid: ChannelId, context: NSManagedObjectContext) -> ChannelDTO? {
        let request = fetchRequest(for: cid)
        return load(by: request, context: context).first
    }

    static func load(cids: [ChannelId], context: NSManagedObjectContext) -> [ChannelDTO] {
        guard !cids.isEmpty else { return [] }
        let request = NSFetchRequest<ChannelDTO>(entityName: ChannelDTO.entityName)
        ChannelDTO.applyPrefetchingState(to: request)
        request.predicate = NSPredicate(format: "cid IN %@", cids)
        return load(by: request, context: context)
    }

    static func loadOrCreate(cid: ChannelId, context: NSManagedObjectContext, cache: PreWarmedCache?) -> ChannelDTO {
        if let cachedObject = cache?.model(for: cid.rawValue, context: context, type: ChannelDTO.self) {
            return cachedObject
        }

        let request = fetchRequest(for: cid)
        if let existing = load(by: request, context: context).first {
            return existing
        }

        let new = NSEntityDescription.insertNewObject(into: context, for: request)
        new.cid = cid.rawValue
        return new
    }
}

extension ChannelDTO {
    override class func prefetchedRelationshipKeyPaths() -> [String] {
        [
            KeyPath.string(\ChannelDTO.currentlyTypingUsers),
            KeyPath.string(\ChannelDTO.typingMemberInfos),
            KeyPath.string(\ChannelDTO.pinnedMessages),
            KeyPath.string(\ChannelDTO.messages),
            KeyPath.string(\ChannelDTO.members),
            KeyPath.string(\ChannelDTO.reads),
            KeyPath.string(\ChannelDTO.watchers),
            KeyPath.string(\ChannelDTO.draftMessage)
        ]
    }
}

// MARK: - Reset Ephemeral Values

extension ChannelDTO: EphemeralValuesContainer {
    static func resetEphemeralValuesBatchRequests() -> [NSBatchUpdateRequest] {
        []
    }
    
    static func resetEphemeralRelationshipValues(in context: NSManagedObjectContext) {
        let request = NSFetchRequest<ChannelDTO>(entityName: ChannelDTO.entityName)
        request.predicate = NSPredicate(format: "watchers.@count > 0 OR currentlyTypingUsers.@count > 0 OR typingMemberInfos.@count > 0")
        let channels = load(by: request, context: context)
        channels.forEach { channel in
            channel.resetEphemeralValues()
        }
    }
    
    func resetEphemeralValues() {
        clearAllTypingMemberInfo()
        currentlyTypingUsers.removeAll()
        watchers.removeAll()
        watcherCount = 0
    }
}

// MARK: Saving and loading the data

extension NSManagedObjectContext {
    func saveChannelList(
        payload: ChannelListPayload,
        query: ChannelListQuery?
    ) -> [ChannelDTO] {
        let cache = payload.getPayloadToModelIdMappings(context: self)

        // The query will be saved during `saveChannel` call
        // but in case this query does not have any channels,
        // the query won't be saved, which will cause any future
        // channels to not become linked to this query
        if let query = query {
            _ = saveQuery(query: query, predefinedFilter: payload.predefinedFilter)
        }

        return payload.channels.compactMapLoggingError { channelPayload in
            try saveChannel(payload: channelPayload, query: query, cache: cache)
        }
    }

    func saveChannel(
        payload: ChannelDetailPayload,
        query: ChannelListQuery?,
        cache: PreWarmedCache?
    ) throws -> ChannelDTO {
        let dto = ChannelDTO.loadOrCreate(cid: payload.cid, context: self, cache: cache)

        dto.saveChannelCustomCommonFields(payload: payload)
        dto.typeRawValue = payload.type
        dto.id = payload.cid.id
        dto.config = payload.config.asDTO(context: self, cid: dto.cid)
        if let filterTags = payload.filterTags {
            // Remove existing filter tags
            dto.filterTags.forEach { delete($0) }
            // Create new filter tag DTOs
            dto.filterTags = Set(filterTags.map { tagName in
                let tagDTO = ChannelFilterTagDTO(context: self)
                tagDTO.name = tagName
                tagDTO.channel = dto
                return tagDTO
            })
        }
        if let ownCapabilities = payload.ownCapabilities {
            dto.ownCapabilities = ownCapabilities.map(\.rawValue)
        }
        dto.createdAt = payload.createdAt.bridgeDate
        dto.deletedAt = payload.deletedAt?.bridgeDate
        dto.updatedAt = payload.updatedAt.bridgeDate
        dto.defaultSortingAt = (payload.lastMessageAt ?? payload.createdAt).bridgeDate
        dto.lastMessageAt = payload.lastMessageAt?.bridgeDate
        dto.memberCount = Int64(clamping: payload.memberCount ?? 0)
        
        if let activeMemberCount = payload.activeMemberCount {
            dto.activeMemberCount = NSNumber(value: activeMemberCount)
        }

        if let messageCount = payload.messageCount {
            dto.messageCount = NSNumber(value: messageCount)
        }

        // Because `truncatedAt` is used, client side, for both truncation and channel hiding cases, we need to avoid using the
        // value returned by the Backend in some cases.
        //
        // Whenever our Backend is not returning a value for `truncatedAt`, we simply do nothing. It is possible that our
        // DTO already has a value for it if it has been hidden in the past, but we are not touching it.
        //
        // Whenever we do receive a value from our Backend, we have 2 options:
        //  1. If we don't have a value for `truncatedAt` in the DTO -> We set the date from the payload
        //  2. If we have a value for `truncatedAt` in the DTO -> We pick the latest date.
        if let newTruncatedAt = payload.truncatedAt {
            let canUpdateTruncatedAt = dto.truncatedAt.map { $0.bridgeDate < newTruncatedAt } ?? true
            if canUpdateTruncatedAt {
                dto.truncatedAt = newTruncatedAt.bridgeDate
            }
        }

        dto.isDisabled = payload.disabled
        dto.isFrozen = payload.frozen
        
        // Backend only returns a boolean
        // for blocked 1:1 channels on channel list query
        if let isBlocked = payload.blocked {
            dto.isBlocked = isBlocked
        }

        // Backend only returns a boolean for hidden state
        // on channel query and channel list query
        if let isHidden = payload.hidden {
            dto.isHidden = isHidden
        }

        dto.cooldownDuration = payload.cooldown ?? 0
        dto.team = payload.team

        // The backend omits both keys when auto translation is off, therefore a missing
        // value means disabled and must not be treated as "leave the local value alone".
        dto.isAutoTranslationEnabled = payload.autoTranslationEnabled ?? false
        dto.autoTranslationLanguage = payload.autoTranslationLanguage

        if let createdByPayload = payload.createdBy {
            let creatorDTO = try saveUser(payload: createdByPayload)
            dto.createdBy = creatorDTO
        }

        if let truncatedByPayload = payload.truncatedBy {
            let truncatorDTO = try saveUser(payload: truncatedByPayload)
            dto.truncatedBy = truncatorDTO
        }

        try payload.members?.forEach { memberPayload in
            let member = try saveMember(payload: memberPayload, channelId: payload.cid, query: nil, cache: cache)
            dto.members.insert(member)
        }

        if let query = query {
            let queryDTO = saveQuery(query: query)
            queryDTO.channels.insert(dto)
        }

        return dto
    }

    func saveChannel(
        payload: ChannelPayload,
        query: ChannelListQuery?,
        cache: PreWarmedCache?
    ) throws -> ChannelDTO {
        let dto = try saveChannel(payload: payload.channel, query: query, cache: cache)

        // Save reads (note that returned reads are for currently fetched members)
        let reads = Set(
            try payload.read?.map {
                try saveChannelRead(payload: $0, for: payload.channel.cid, cache: cache)
            } ?? []
        )
        dto.reads.formUnion(reads)
        
        try payload.messages.forEach { _ = try saveMessage(payload: $0, channelDTO: dto, syncOwnReactions: true, cache: cache) }
        
        var pendingMessages = Set<MessageDTO>()
        try payload.pendingMessages?.compactMap(\.message).forEach {
            let pending = try saveMessage(
                payload: $0,
                channelDTO: dto,
                syncOwnReactions: true,
                cache: cache
            )
            pendingMessages.insert(pending)
        }
                
        dto.pendingMessages = pendingMessages
        
        // Recalculate reads for existing messages (saveMessage updates it for messages in the payload)
        let channelReadDTOs = dto.reads
        let currentUserId = currentUser?.user.id
        let payloadMessageIds = Set(payload.messages.map(\.id) + (payload.pendingMessages?.compactMap { $0.message?.id } ?? []))
        for message in dto.messages {
            guard message.user.id == currentUserId else { continue }
            guard !payloadMessageIds.contains(message.id) else { continue }
            message.updateReadBy(withChannelReads: channelReadDTOs)
        }
        
        dto.updateOldestMessageAt(payload: payload)

        if let draftMessage = payload.draft {
            dto.draftMessage = try saveDraftMessage(payload: draftMessage, for: payload.channel.cid, cache: nil)
        } else {
            /// If the payload does not contain a draft message, we should
            /// delete the existing draft message if it exists.
            if let draftMessage = dto.draftMessage {
                deleteDraftMessage(in: payload.channel.cid, threadId: draftMessage.parentMessageId)
            }
        }

        if let scheduledMessages = payload.scheduledMessages {
            saveScheduledMessages(payload: scheduledMessages, cid: payload.channel.cid)
        }

        dto.activeLiveLocations = Set(try payload.activeLiveLocations?.map {
            try saveLocation(payload: $0, cache: cache)
        } ?? [])

        try payload.pinnedMessages.forEach {
            _ = try saveMessage(payload: $0, channelDTO: dto, syncOwnReactions: true, cache: cache)
        }

        _ = payload.threads.compactMapLoggingError {
            try saveThread(payload: $0, cache: cache)
        }
        
        // Save push preference
        if let pushPreference = payload.pushPreferences {
            dto.pushPreference = try savePushPreference(
                id: payload.channel.cid.rawValue,
                payload: pushPreference
            )
        }

        // Note: membership payload should be saved before all the members
        if let membership = payload.membership {
            let membershipDTO = try saveMember(payload: membership, channelId: payload.channel.cid, query: nil, cache: cache)
            dto.membership = membershipDTO
        } else {
            dto.membership = nil
        }
        
        // Sometimes, `members` are not part of `ChannelDetailPayload` so they need to be saved here too.
        try payload.members.forEach {
            let member = try saveMember(payload: $0, channelId: payload.channel.cid, query: nil, cache: cache)
            dto.members.insert(member)
        }

        dto.watcherCount = Int64(clamping: payload.watcherCount ?? 0)

        if let watchers = payload.watchers {
            // We don't call `removeAll` on watchers since user could've requested
            // a different page
            try watchers.forEach {
                let user = try saveUser(payload: $0)
                dto.watchers.insert(user)
            }
        }
        // We don't reset `watchers` array if it's missing
        // since that can mean that user didn't request watchers
        // This is done in `ChannelUpdater.channelWatchers` func

        return dto
    }

    func channel(cid: ChannelId) -> ChannelDTO? {
        ChannelDTO.load(cid: cid, context: self)
    }

    func delete(query: ChannelListQuery) {
        guard let dto = channelListQuery(query) else { return }

        delete(dto)
    }

    func removeChannels(cids: Set<ChannelId>) {
        let channels = ChannelDTO.load(cids: Array(cids), context: self)
        channels.forEach(delete)
    }
}

// To get the data from the DB

extension ChannelDTO {
    static func channelListFetchRequest(
        query: ChannelListQuery,
        chatClientConfig: ChatClientConfig
    ) -> NSFetchRequest<ChannelDTO> {
        let request = NSFetchRequest<ChannelDTO>(entityName: ChannelDTO.entityName)
        ChannelDTO.applyPrefetchingState(to: request)

        // Fetch results controller requires at least one sorting descriptor.
        var sortDescriptors = query.sort.compactMap { $0.key.sortDescriptor(isAscending: $0.isAscending) }
        
        // For consistent order we need to have a sort descriptor which breaks ties
        if !sortDescriptors.isEmpty, !sortDescriptors.contains(where: { $0.key == ChannelListSortingKey.updatedAt.localKey }) {
            if let tieBreaker = ChannelListSortingKey.updatedAt.sortDescriptor(isAscending: false) {
                sortDescriptors.append(tieBreaker)
            }
        }
        
        request.sortDescriptors = sortDescriptors.isEmpty ? [ChannelListSortingKey.defaultSortDescriptor] : sortDescriptors

        let matchingQuery = NSPredicate(format: "ANY queries.filterHash == %@", query.queryHash)
        let notDeleted = NSPredicate(format: "deletedAt == nil")

        var subpredicates: [NSPredicate] = [
            matchingQuery, notDeleted
        ]

        // If a hidden filter is not provided, we add a default hidden filter == 0.
        // The backend appends a `hidden: false` filter when it's not specified, so we need to do the same.
        // Additionally we also check for blocked filter. Only if blocked or hidden filters are not provider,
        // we add default hidden filter.
        if query.filter.hiddenFilterValue == nil && query.filter.blockedFilterValue == nil {
            subpredicates.append(NSPredicate(format: "\(#keyPath(ChannelDTO.isHidden)) == 0"))
        }

        if chatClientConfig.isChannelAutomaticFilteringEnabled, let filterPredicate = query.filter.predicate {
            subpredicates.append(filterPredicate)
        }

        request.predicate = NSCompoundPredicate(type: .and, subpredicates: subpredicates)
        // Backend driven page size is enabled with Int.backendDefaultPageSize (-1). Keep CoreData fetching efficient and use default channels page size.
        let limit = query.pagination.pageSize > 0 ? query.pagination.pageSize : .channelsPageSize
        request.fetchLimit = limit
        request.fetchBatchSize = limit
        return request
    }
    
    static func directMessageChannel(participantId: UserId, context: NSManagedObjectContext) -> ChannelDTO? {
        let request = NSFetchRequest<ChannelDTO>(entityName: ChannelDTO.entityName)
        ChannelDTO.applyPrefetchingState(to: request)
        request.sortDescriptors = [NSSortDescriptor(keyPath: \ChannelDTO.updatedAt, ascending: false)]
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSPredicate(format: "cid CONTAINS ':!members'"),
            NSPredicate(format: "members.@count == 2"),
            NSPredicate(format: "ANY members.user.id == %@", participantId)
        ])
        request.fetchLimit = 1
        return try? context.fetch(request).first
    }

    static func distinctChannel(
        type: ChannelType,
        memberIds: Set<UserId>,
        team: TeamId? = nil,
        matchExactTeam: Bool = false,
        context: NSManagedObjectContext
    ) -> ChannelDTO? {
        guard !memberIds.isEmpty else { return nil }
        let request = NSFetchRequest<ChannelDTO>(entityName: ChannelDTO.entityName)
        ChannelDTO.applyPrefetchingState(to: request)
        request.sortDescriptors = [NSSortDescriptor(keyPath: \ChannelDTO.updatedAt, ascending: false)]
        var predicates: [NSPredicate] = [
            NSPredicate(format: "cid CONTAINS ':!members'"),
            NSPredicate(format: "typeRawValue == %@", type.rawValue),
            NSPredicate(format: "members.@count == %d", memberIds.count)
        ] + memberIds.sorted().map { NSPredicate(format: "ANY members.user.id == %@", $0) }
        if let team {
            predicates.append(NSPredicate(format: "team == %@", team))
        } else if matchExactTeam {
            predicates.append(NSPredicate(format: "team == nil"))
        }
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        request.fetchLimit = 1
        return try? context.fetch(request).first
    }
}

extension ChannelDTO {
    /// Snapshots the current state of `ChannelDTO` and returns an immutable model object from it.
    func asModel() throws -> ChatChannel {
        try .create(fromDTO: self, depth: 0)
    }

    /// Snapshots the current state of `ChannelDTO` and returns an immutable model object from it if the dependency depth
    /// limit has not been reached
    func relationshipAsModel(depth: Int) throws -> ChatChannel? {
        do {
            return try .create(fromDTO: self, depth: depth + 1)
        } catch {
            if error is RecursionLimitError { return nil }
            throw error
        }
    }
}

extension ChatChannel {
    /// Create a ChannelModel struct from its DTO
    fileprivate static func create(fromDTO dto: ChannelDTO, depth: Int) throws -> ChatChannel {
        guard StreamRuntimeCheck._canFetchRelationship(currentDepth: depth) else {
            throw RecursionLimitError()
        }

        try dto.isNotDeleted()

        guard let cid = try? ChannelId(cid: dto.cid),
              let context = dto.managedObjectContext,
              let clientConfig = context.chatClientConfig else {
            throw InvalidModel(dto)
        }

        let extraData: [String: RawJSON]
        do {
            extraData = try JSONDecoder.stream.decodeRawJSON(from: dto.extraData)
        } catch {
            log.error(
                "Failed to decode extra data for Channel with cid: <\(dto.cid)>, using default value instead. "
                    + "Error: \(error)"
            )
            extraData = [:]
        }
        
        // Hard-deleted messages stay in the DB (deleting them crashes; see CIS-1963)
        // but must not appear in latestMessages or lastMessageFromCurrentUser.
        let allSortedMessageDTOs = dto.messages
            .filter { !$0.isHardDeleted }
            .sorted(by: { $0.createdAt.bridgeDate > $1.createdAt.bridgeDate })
        let channelMessageDTOs = allSortedMessageDTOs
            .filter { $0.parentMessageId == nil || $0.showReplyInChannel }
        let reads: [ChatChannelRead] = try dto.reads.map { try $0.asModel() }
        let currentUserDTO = context.currentUser
        let currentUserRead = reads.first { $0.user.id == currentUserDTO?.user.id }
        let unreadCount: ChannelUnreadCount = {
            guard let currentUserDTO else {
                return .noUnread
            }
            let allUnreadMessages = currentUserRead?.unreadMessagesCount ?? 0
            if allUnreadMessages == 0 {
                return .noUnread
            }
            let unreadMentionsCount = channelMessageDTOs
                .prefix(allUnreadMessages)
                .filter { $0.mentionedUsers.contains(currentUserDTO.user) }
                .count
            return ChannelUnreadCount(
                messages: allUnreadMessages,
                mentions: unreadMentionsCount
            )
        }()
        let isSoftUnread = unreadCount.messages == 0 && (currentUserRead?.softUnread ?? false)

        let latestMessages: [ChatMessage] = {
            // channelMessageDTOs is sorted descending by createdAt, and both bounds below are
            // simple thresholds, so the first message that fails one of them guarantees every
            // following (older) message fails too — prefix(while:) can stop there instead of
            // scanning the rest, and we never build a model we'd discard.
            let lowerBound = max(
                dto.oldestMessageAt?.bridgeDate ?? .distantPast,
                dto.truncatedAt?.bridgeDate ?? .distantPast
            )
            return channelMessageDTOs
                .prefix(clientConfig.localCaching.chatChannel.latestMessagesLimit)
                .prefix(while: { $0.createdAt.bridgeDate >= lowerBound })
                .compactMap { try? $0.relationshipAsModel(depth: depth) }
        }()

        let latestMessageFromUser: ChatMessage? = {
            guard let currentUserId = context.currentUser?.user.id else { return nil }
            return try? allSortedMessageDTOs
                .first(where: { messageDTO in
                    guard messageDTO.user.id == currentUserId else { return false }
                    guard messageDTO.localMessageState == nil else { return false }
                    return messageDTO.type != MessageType.ephemeral.rawValue
                })?
                .relationshipAsModel(depth: depth)
        }()
        
        let watchers = dto.watchers
            .sorted { lhs, rhs in
                let lhsActivity = lhs.lastActivityAt?.bridgeDate ?? .distantPast
                let rhsActivity = rhs.lastActivityAt?.bridgeDate ?? .distantPast
                if lhsActivity == rhsActivity {
                    return lhs.id > rhs.id
                }
                return lhsActivity > rhsActivity
            }
            .prefix(clientConfig.localCaching.chatChannel.lastActiveWatchersLimit)
            .compactMap { try? $0.asModel() }
        
        let members = dto.members
            .sorted { lhs, rhs in
                let lhsActivity = lhs.user.lastActivityAt?.bridgeDate ?? .distantPast
                let rhsActivity = rhs.user.lastActivityAt?.bridgeDate ?? .distantPast
                if lhsActivity == rhsActivity {
                    return lhs.id > rhs.id
                }
                return lhsActivity > rhsActivity
            }
            .prefix(clientConfig.localCaching.chatChannel.lastActiveMembersLimit)
            .compactMap { try? $0.asModel() }

        let muteDetails: MuteDetails? = {
            guard let mute = dto.mute else { return nil }
            return .init(
                createdAt: mute.createdAt.bridgeDate,
                updatedAt: mute.updatedAt.bridgeDate,
                expiresAt: mute.expiresAt?.bridgeDate
            )
        }()
        let membership = try dto.membership.map { try $0.asModel() }
        let typingUsers = Set(dto.currentlyTypingUsers.compactMap { user -> TypingUser? in
            guard let chatUser = try? user.asModel() else { return nil }
            return TypingUser(user: chatUser, memberInfo: dto.typingMemberInfo(for: user.id))
        })
        let pinnedMessages = dto.pinnedMessages.compactMap { try? $0.relationshipAsModel(depth: depth) }
        let pendingMessages = dto.pendingMessages.compactMap { try? $0.relationshipAsModel(depth: depth) }
        let draftMessage = try? dto.draftMessage?.relationshipAsModel(depth: depth)
        let activeLiveLocations = try dto.activeLiveLocations.map { try $0.asModel() }
        
        let pushPreference = try dto.pushPreference?.asModel()
        let scheduledMessages = dto.scheduledMessages
            .filter { !$0.isDeleted && !$0.isDeletedLocally }
            .compactMap { try? $0.asModel() }
            .sorted { ($0.status == .failed ? 1 : 0, $0.scheduledAt) < ($1.status == .failed ? 1 : 0, $1.scheduledAt) }

        let channel = try ChatChannel(
            cid: cid,
            name: dto.name,
            imageURL: dto.imageURL,
            lastMessageAt: dto.lastMessageAt?.bridgeDate,
            createdAt: dto.createdAt.bridgeDate,
            updatedAt: dto.updatedAt.bridgeDate,
            deletedAt: dto.deletedAt?.bridgeDate,
            truncatedAt: dto.truncatedAt?.bridgeDate,
            truncatedBy: dto.truncatedBy?.asModel(),
            isHidden: dto.isHidden,
            createdBy: dto.createdBy?.asModel(),
            config: dto.config.asModel(),
            filterTags: Set(dto.filterTags.map(\.name)),
            ownCapabilities: Set(dto.ownCapabilities.map(ChannelCapability.init(rawValue:))),
            isFrozen: dto.isFrozen,
            isDisabled: dto.isDisabled,
            isBlocked: dto.isBlocked,
            lastActiveMembers: members,
            membership: membership,
            typingUsers: typingUsers,
            lastActiveWatchers: watchers,
            team: dto.team,
            isAutoTranslationEnabled: dto.isAutoTranslationEnabled,
            autoTranslationLanguages: TranslationLanguage.languages(fromCommaSeparated: dto.autoTranslationLanguage),
            unreadCount: unreadCount,
            isSoftUnread: isSoftUnread,
            watcherCount: Int(dto.watcherCount),
            memberCount: Int(dto.memberCount),
            activeMemberCount: dto.activeMemberCount?.intValue,
            messageCount: dto.messageCount?.intValue,
            reads: reads,
            cooldownDuration: Int(dto.cooldownDuration),
            extraData: extraData,
            latestMessages: latestMessages,
            lastMessageFromCurrentUser: latestMessageFromUser,
            pinnedMessages: pinnedMessages,
            pendingMessages: pendingMessages,
            muteDetails: muteDetails,
            draftMessage: draftMessage.map(DraftMessage.init),
            activeLiveLocations: activeLiveLocations,
            pushPreference: pushPreference,
            scheduledMessages: scheduledMessages
        )

        if let transformer = clientConfig.modelsTransformer {
            return transformer.transform(channel: channel)
        }

        return channel
    }
}

// MARK: - Helpers

extension ChannelDTO {
    func cleanAllMessagesExcludingLocalOnly() {
        messages = messages.filter { $0.isLocalOnly }
    }

    func savePartialChannel(payload: ChannelPartialUpdateResponse) {
        saveChannelCustomCommonFields(payload: payload)
        updatedAt = payload.updatedAt.bridgeDate
        if let payloadLastMessageAt = payload.lastMessageAt {
            lastMessageAt = max(lastMessageAt?.bridgeDate ?? payloadLastMessageAt, payloadLastMessageAt).bridgeDate
        }
        isDisabled = payload.disabled
        isFrozen = payload.frozen
        team = payload.team
    }

    fileprivate func saveChannelCustomCommonFields(payload: some ChannelCustomCommonFields) {
        name = payload.name
        imageURL = payload.imageURL
        do {
            extraData = try JSONEncoder.default.encode(payload.extraData)
        } catch {
            log.error(
                "Failed to decode extra payload for Channel with cid: <\(cid)>, using default value instead. "
                    + "Error: \(error)"
            )
            extraData = Data()
        }
        group = payload.group
        touchedAt = payload.touchedAt?.bridgeDate
    }

    /// Updates the `oldestMessageAt` of the channel. It should only update if the current `oldestMessageAt` is not older already.
    /// This property is useful to filter out older pinned/quoted messages that do not belong to the regular channel query,
    /// but are already in the database.
    func updateOldestMessageAt(payload: ChannelPayload) {
        guard let payloadOldestMessageAt = payload.messages.map(\.createdAt).min() else { return }
        let isOlderThanCurrentOldestMessage = payloadOldestMessageAt < (oldestMessageAt?.bridgeDate ?? Date.distantFuture)
        if isOlderThanCurrentOldestMessage {
            oldestMessageAt = payloadOldestMessageAt.bridgeDate
        }
    }
}
