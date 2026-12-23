//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import CoreData
import Foundation

@objc(CurrentUserDTO)
class CurrentUserDTO: NSManagedObject {
    /// JSON-encoded `[groupKey: unreadCount]`.
    @NSManaged var unreadGroupedChannelsCounts: Data?
    @NSManaged var unreadChannelsCount: Int64
    @NSManaged var unreadMessagesCount: Int64
    @NSManaged var unreadThreadsCount: Int64
    @NSManaged var totalUnreadCountByTeam: [String: Int]?

    /// Contains the timestamp when last sync process was finished.
    /// The date later serves as reference date for the last event synced using `/sync` endpoint
    @NSManaged var lastSynchedEventDate: DBDate?
    
    @NSManaged var blockedUserIds: Set<String>
    @NSManaged var flaggedUsers: Set<UserDTO>
    @NSManaged var flaggedMessages: Set<MessageDTO>
    @NSManaged var mutedUsers: Set<UserDTO>
    @NSManaged var user: UserDTO
    @NSManaged var devices: Set<DeviceDTO>
    @NSManaged var currentDevice: DeviceDTO?
    @NSManaged var channelMutes: Set<ChannelMuteDTO>
    @NSManaged var isInvisible: Bool

    // UserPrivacySettings. For now, these booleans are enough for the DTO to make it simpler.
    // But if new properties are added, we might need to create new DTOs specific to each setting.
    @NSManaged var isTypingIndicatorsEnabled: Bool
    @NSManaged var isReadReceiptsEnabled: Bool
    @NSManaged var isDeliveryReceiptsEnabled: Bool
    
    @NSManaged var pushPreference: PushPreferenceDTO?

    /// Returns a default fetch request for the current user.
    static var defaultFetchRequest: NSFetchRequest<CurrentUserDTO> {
        let request = NSFetchRequest<CurrentUserDTO>(entityName: CurrentUserDTO.entityName)
        CurrentUserDTO.applyPrefetchingState(to: request)
        // Sorting doesn't matter here as soon as we have a single current-user in a database.
        // It's here to make the request safe for FRC
        request.sortDescriptors = [.init(keyPath: \CurrentUserDTO.unreadMessagesCount, ascending: true)]
        return request
    }
}

extension CurrentUserDTO {
    /// Returns an existing `CurrentUserDTO`. Returns `nil` of no `CurrentUserDTO` exists in the DB.
    ///
    /// - Parameter context: The context used to fetch `CurrentUserDTO`
    fileprivate static func load(context: NSManagedObjectContext) -> CurrentUserDTO? {
        let request = NSFetchRequest<CurrentUserDTO>(entityName: CurrentUserDTO.entityName)
        CurrentUserDTO.applyPrefetchingState(to: request)
        let result = load(by: request, context: context)

        log.assert(
            result.count <= 1,
            "The database is corrupted. There is more than 1 entity of the type `CurrentUserDTO` in the DB."
        )

        return result.first
    }

    /// If the `CurrentUserDTO` entity exists in the context, fetches and returns it. Otherwise create a new `CurrentUserDTO`.
    ///
    /// - Parameter context: The context used to fetch/create `CurrentUserDTO`
    fileprivate static func loadOrCreate(context: NSManagedObjectContext) -> CurrentUserDTO {
        let request = NSFetchRequest<CurrentUserDTO>(entityName: CurrentUserDTO.entityName)
        CurrentUserDTO.applyPrefetchingState(to: request)
        let result = load(by: request, context: context)
        log.assert(
            result.count <= 1,
            "The database is corrupted. There is more than 1 entity of the type `CurrentUserDTO` in the DB."
        )
        if let existing = result.first {
            return existing
        }

        let new = NSEntityDescription.insertNewObject(into: context, for: request)
        return new
    }
    
    static func load(context: NSManagedObjectContext) throws -> CurrentChatUser {
        guard let dto = load(context: context) else { throw ClientError.CurrentUserDoesNotExist() }
        return try dto.asModel()
    }
}

extension NSManagedObjectContext: CurrentUserDatabaseSession {
    func saveCurrentUser(payload: OwnUserResponse) throws -> CurrentUserDTO {
        invalidateCurrentUserCache()
        
        let dto = CurrentUserDTO.loadOrCreate(context: self)
        dto.user = try saveUser(ownResponse: payload)

        // Save push preference
        if let pushPreference = payload.pushPreferences {
            dto.pushPreference = try savePushPreference(id: payload.id, payload: pushPreference)
        }

        dto.totalUnreadCountByTeam = payload.totalUnreadCountByTeam

        try saveCurrentUserCommonFields(
            blockedUserIds: payload.blockedUserIds ?? [],
            channelMutes: payload.channelMutes,
            devices: payload.devices,
            dto: dto,
            isInvisible: payload.invisible,
            mutes: payload.mutes,
            privacySettings: payload.privacySettings,
            totalUnreadCount: payload.totalUnreadCount,
            unreadChannels: payload.unreadChannels,
            unreadThreads: payload.unreadThreads
        )

        return dto
    }

    func saveCurrentUser(fullResponse: FullUserResponse) throws -> CurrentUserDTO {
        invalidateCurrentUserCache()

        let dto = CurrentUserDTO.loadOrCreate(context: self)
        dto.user = try saveUser(fullResponse: fullResponse)

        try saveCurrentUserCommonFields(
            blockedUserIds: fullResponse.blockedUserIds,
            channelMutes: fullResponse.channelMutes,
            devices: fullResponse.devices,
            dto: dto,
            isInvisible: fullResponse.invisible,
            mutes: fullResponse.mutes,
            privacySettings: fullResponse.privacySettings,
            totalUnreadCount: fullResponse.totalUnreadCount,
            unreadChannels: fullResponse.unreadChannels,
            unreadThreads: fullResponse.unreadThreads
        )

        return dto
    }

    private func saveCurrentUserCommonFields(
        blockedUserIds: [String],
        channelMutes: [MutedChannelPayload],
        devices: [Device],
        dto: CurrentUserDTO,
        isInvisible: Bool,
        mutes: [MutedUserPayload],
        privacySettings: UserPrivacySettings?,
        totalUnreadCount: Int?,
        unreadChannels: Int?,
        unreadThreads: Int?
    ) throws {
        dto.isInvisible = isInvisible

        // If no privacy setting is provided by the backend then we treat as enabled by default.
        // This is a bit different than the rest of the backend responses, but it was done like this
        // for backwards compatibility reasons on the server side.
        dto.isReadReceiptsEnabled = privacySettings?.readReceipts?.enabled ?? true
        dto.isTypingIndicatorsEnabled = privacySettings?.typingIndicators?.enabled ?? true
        dto.isDeliveryReceiptsEnabled = privacySettings?.deliveryReceipts?.enabled ?? true

        let mutedUsers = try mutes.compactMap { $0.target }.map { try saveUser(payload: $0) }
        dto.mutedUsers = Set(mutedUsers)

        dto.blockedUserIds = Set(blockedUserIds)

        // CHA-4826
        let channelMuteDTOs = Set(
            channelMutes.compactMapLoggingError { try saveChannelMute(payload: $0) }
        )
        dto.channelMutes.subtracting(channelMuteDTOs).forEach { delete($0) }
        dto.channelMutes = channelMuteDTOs

        if let unreadChannels, let totalUnreadCount {
            try saveCurrentUserUnreadCount(
                count: UnreadCountPayload(
                    channels: unreadChannels,
                    messages: totalUnreadCount,
                    threads: unreadThreads
                )
            )
        }

        _ = try saveCurrentUserDevices(devices, clearExisting: true)
    }

    func saveCurrentUserUnreadCount(count: UnreadCountPayload) throws {
        invalidateCurrentUserCache()

        guard let dto = currentUser else {
            throw ClientError.CurrentUserDoesNotExist()
        }

        if let unreadChannels = count.channels {
            dto.unreadChannelsCount = Int64(clamping: unreadChannels)
        }
        if let unreadMessages = count.messages {
            dto.unreadMessagesCount = Int64(clamping: unreadMessages)
        }
        if let threadsCount = count.threads {
            dto.unreadThreadsCount = Int64(clamping: threadsCount)
        }
    }

    func saveCurrentUserMutedUsers(_ mutedUsers: [MutedUserPayload]) throws -> [UserDTO] {
        invalidateCurrentUserCache()

        guard let dto = currentUser else {
            throw ClientError.CurrentUserDoesNotExist()
        }

        let userDTOs = try mutedUsers.compactMap { $0.target }.map { try saveUser(payload: $0) }
        dto.mutedUsers.formUnion(userDTOs)
        return userDTOs
    }

    /// Merges per-group unread channel counts into `CurrentUserDTO.unreadChannelCountsByGroup`.
    /// Called from `queryGroupedChannels` responses and from WS events carrying
    /// `grouped_unread_channels`; both paths use merge semantics, so keys absent from the input
    /// are left untouched and a group that disappears from a server snapshot will keep its
    /// locally-cached count until something explicitly clears it.
    func mergeCurrentUserUnreadChannelCountsByGroup(_ unreadChannelCountsByGroup: [String: Int]) throws {
        invalidateCurrentUserCache()

        guard let dto = currentUser else {
            throw ClientError.CurrentUserDoesNotExist()
        }

        // Server counts have no group filter cutoffs, so filtered groups are counted locally.
        let filteredGroupKeys = Set(loadFilteredGroupChannelListQueries().map(\.filterHash))
        let unfilteredCounts = unreadChannelCountsByGroup.filter { !filteredGroupKeys.contains($0.key) }
        dto.unreadChannelCountsByGroup = (dto.unreadChannelCountsByGroup ?? [:]).merging(unfilteredCounts) { _, new in new }
    }

    func adjustUnreadChannelCount(forGroup groupKey: String, by delta: Int) {
        invalidateCurrentUserCache()
        guard channelListQuery(ChannelListQuery(groupKey: groupKey))?.groupFilterJSONData == nil,
              let dto = currentUser, var counts = dto.unreadChannelCountsByGroup, let existing = counts[groupKey] else {
            return
        }
        counts[groupKey] = max(0, existing + delta)
        dto.unreadChannelCountsByGroup = counts
    }

    func updateFilteredGroupUnreadChannelCounts(for queries: [ChannelListQueryDTO]) {
        invalidateCurrentUserCache()
        guard let dto = currentUser else { return }
        let currentCounts = dto.unreadChannelCountsByGroup ?? [:]
        var counts = currentCounts
        for query in queries where query.groupFilterJSONData != nil {
            counts[query.filterHash] = Int(query.groupNotLoadedUnreadCount) + query.loadedUnreadChannelsCount(currentUserId: dto.user.id)
        }
        // Assigning always marks the current user as changed, which notifies its observers.
        guard counts != currentCounts else { return }
        dto.unreadChannelCountsByGroup = counts
    }

    func updateFilteredGroupUnreadChannelCountsForUnreadTransition(of channel: ChannelDTO, wasUnread: Bool) {
        guard let currentUserId = currentUser?.user.id else { return }
        let isNowUnread = ChannelListQueryDTO.hasUnread(of: channel, currentUserId: currentUserId)
        guard wasUnread != isNowUnread else { return }
        let filteredQueries = loadFilteredGroupChannelListQueries()
        guard !filteredQueries.isEmpty else { return }

        var queriesToUpdate = [ChannelListQueryDTO]()
        for query in filteredQueries {
            if query.channels.contains(channel) {
                queriesToUpdate.append(query)
            } else if (try? canLinkChannel(channel, toGroup: query.filterHash)) == true {
                let delta: Int64 = isNowUnread ? 1 : -1
                query.groupNotLoadedUnreadCount = max(0, query.groupNotLoadedUnreadCount + delta)
                queriesToUpdate.append(query)
            }
        }
        if !queriesToUpdate.isEmpty {
            updateFilteredGroupUnreadChannelCounts(for: queriesToUpdate)
        }
    }

    func saveCurrentUserDevices(_ devices: [Device], clearExisting: Bool) throws -> [DeviceDTO] {
        invalidateCurrentUserCache()

        guard let currentUser = currentUser else {
            throw ClientError.CurrentUserDoesNotExist()
        }

        if clearExisting {
            currentUser.devices.removeAll()
            if !devices.contains(where: { $0.id == currentUser.currentDevice?.id }) {
                currentUser.currentDevice = nil
            }
        }

        let deviceDTOs = devices.map { device -> DeviceDTO in
            let dto = DeviceDTO.loadOrCreate(id: device.id, context: self)
            dto.createdAt = device.createdAt.bridgeDate
            dto.disabled = device.disabled.map { NSNumber(value: $0) }
            dto.disabledReason = device.disabledReason
            dto.hardwareId = device.hardwareId
            dto.pushProvider = device.pushProvider
            dto.pushProviderName = device.pushProviderName
            dto.userId = device.userId
            dto.voip = device.voip.map { NSNumber(value: $0) }
            dto.user = currentUser
            return dto
        }

        return deviceDTOs
    }

    func saveCurrentDevice(_ deviceId: String) throws {
        invalidateCurrentUserCache()

        guard let currentUser = currentUser else {
            throw ClientError.CurrentUserDoesNotExist()
        }

        let dto = DeviceDTO.loadOrCreate(id: deviceId, context: self)
        dto.user = currentUser
        currentUser.currentDevice = dto
    }

    func deleteDevice(id: String) {
        if let dto = DeviceDTO.load(id: id, context: self) {
            delete(dto)
        }
    }

    static let currentUserKey = "io.getStream.chat.core.context.current_user_key"
    var currentUser: CurrentUserDTO? {
        if let objectId = userInfo[Self.currentUserKey] as? NSManagedObjectID {
            if let dto = try? existingObject(with: objectId) as? CurrentUserDTO {
                return dto.isDeleted ? nil : dto
            }
        }
        if let dto = CurrentUserDTO.load(context: self) {
            if !dto.objectID.isTemporaryID {
                userInfo[Self.currentUserKey] = dto.objectID
            }
            return dto
        }
        return nil
    }

    func invalidateCurrentUserCache() {
        userInfo[Self.currentUserKey] = nil
    }
    
    func deleteCurrentUser() {
        guard let currentUser else { return }
        delete(currentUser)
    }
}

extension CurrentUserDTO {
    var unreadChannelCountsByGroup: [String: Int]? {
        get {
            guard let unreadGroupedChannelsCounts else { return nil }
            return try? JSONDecoder.default.decode([String: Int].self, from: unreadGroupedChannelsCounts)
        }
        set {
            unreadGroupedChannelsCounts = newValue.flatMap { try? JSONEncoder.default.encode($0) }
        }
    }

    func wasSoftUnreadCleared(for cid: ChannelId, session: DatabaseSession) -> Bool {
        // Only grouped channel lists use it, so other apps skip fetching the read for every new message.
        guard unreadGroupedChannelsCounts != nil else { return false }
        return session.loadChannelRead(cid: cid, userId: user.id)?.softUnreadClearedInCurrentTransaction ?? false
    }
}

extension CurrentUserDTO {
    override class func prefetchedRelationshipKeyPaths() -> [String] {
        [
            KeyPath.string(\CurrentUserDTO.channelMutes),
            KeyPath.string(\CurrentUserDTO.currentDevice),
            KeyPath.string(\CurrentUserDTO.devices),
            KeyPath.string(\CurrentUserDTO.flaggedMessages),
            KeyPath.string(\CurrentUserDTO.flaggedUsers),
            KeyPath.string(\CurrentUserDTO.mutedUsers),
            KeyPath.string(\CurrentUserDTO.user)
        ]
    }
}

extension CurrentUserDTO {
    /// Snapshots the current state of `CurrentUserDTO` and returns an immutable model object from it.
    func asModel() throws -> CurrentChatUser { try .create(fromDTO: self) }
}

extension CurrentChatUser {
    fileprivate static func create(fromDTO dto: CurrentUserDTO) throws -> CurrentChatUser {
        try dto.isNotDeleted()
        
        let user = dto.user

        let extraData: [String: RawJSON]
        do {
            extraData = try JSONDecoder.stream.decodeRawJSON(from: dto.user.extraData)
        } catch {
            log.error("Failed to decode extra data for user with id: <\(dto.user.id)>, using default value instead. Error: \(error)")
            extraData = [:]
        }
        
        let mutedUsers: [ChatUser] = try dto.mutedUsers.map { try $0.asModel() }
        let flaggedUsers: [ChatUser] = try dto.flaggedUsers.map { try $0.asModel() }
        let flaggedMessagesIDs: [MessageId] = dto.flaggedMessages.map(\.id)

        let mutedChannels = Set(dto.channelMutes.compactMap { try? $0.channel.asModel() })

        let language: TranslationLanguage? = dto.user.language.map { TranslationLanguage(languageCode: $0) }
        
        let pushPreference = try dto.pushPreference?.asModel()

        return try CurrentChatUser(
            id: user.id,
            name: user.name,
            imageURL: user.imageURL,
            isOnline: user.isOnline,
            isInvisible: dto.isInvisible,
            isBanned: user.isBanned,
            userRole: UserRole(rawValue: user.userRoleRaw),
            teamsRole: user.teamsRole?.mapValues { UserRole(rawValue: $0) },
            createdAt: user.userCreatedAt.bridgeDate,
            updatedAt: user.userUpdatedAt.bridgeDate,
            deactivatedAt: user.userDeactivatedAt?.bridgeDate,
            lastActiveAt: user.lastActivityAt?.bridgeDate,
            teams: Set(user.teams),
            language: language,
            extraData: extraData,
            devices: dto.devices.map { try $0.asModel() },
            currentDevice: dto.currentDevice?.asModel(),
            blockedUserIds: dto.blockedUserIds,
            mutedUsers: Set(mutedUsers),
            flaggedUsers: Set(flaggedUsers),
            flaggedMessageIDs: Set(flaggedMessagesIDs),
            unreadCount: UnreadCount(
                channels: Int(dto.unreadChannelsCount),
                messages: Int(dto.unreadMessagesCount),
                threads: Int(dto.unreadThreadsCount)
            ),
            unreadChannelCountsByGroup: dto.unreadChannelCountsByGroup,
            totalUnreadCountByTeam: dto.totalUnreadCountByTeam,
            mutedChannels: mutedChannels,
            privacySettings: .init(
                typingIndicators: .init(enabled: dto.isTypingIndicatorsEnabled),
                readReceipts: .init(enabled: dto.isReadReceiptsEnabled),
                deliveryReceipts: .init(enabled: dto.isDeliveryReceiptsEnabled)
            ),
            avgResponseTime: dto.user.avgResponseTime?.intValue,
            pushPreference: pushPreference
        )
    }
}
