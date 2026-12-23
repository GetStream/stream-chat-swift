//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import CoreData
import Foundation

@objc(ChannelReadDTO)
class ChannelReadDTO: NSManagedObject {
    /// A composed identifier (`channel cid` + `user id`) used to look up a read without a compound predicate.
    @NSManaged private(set) var id: String?
    @NSManaged var lastReadAt: DBDate
    @NSManaged var lastReadMessageId: MessageId?
    @NSManaged var softUnread: Bool
    @NSManaged var unreadMessageCount: Int32
    @NSManaged var lastDeliveredAt: DBDate?
    @NSManaged var lastDeliveredMessageId: MessageId?

    var softUnreadClearedInCurrentTransaction = false

    // MARK: - Relationships

    @NSManaged var channel: ChannelDTO
    @NSManaged var user: UserDTO

    static func createId(cid: ChannelId, userId: String) -> String {
        [cid.rawValue, userId].joined(separator: "/")
    }

    override func willSave() {
        super.willSave()
        
        guard !isDeleted else {
            return
        }
        // When the read is updated, we need to propagate this change up to holding channel
        if hasPersistentChangedValues, !channel.hasChanges, !channel.isDeleted {
            // this will not change object, but mark it as dirty, triggering updates
            channel.cid = channel.cid
        }
    }

    override func didSave() {
        super.didSave()
        softUnreadClearedInCurrentTransaction = false
    }

    override func didTurnIntoFault() {
        super.didTurnIntoFault()
        softUnreadClearedInCurrentTransaction = false
    }

    static func fetchRequest(userId: String) -> NSFetchRequest<ChannelReadDTO> {
        let request = NSFetchRequest<ChannelReadDTO>(entityName: ChannelReadDTO.entityName)
        ChannelReadDTO.applyPrefetchingState(to: request)
        request.predicate = NSPredicate(format: "user.id == %@", userId)
        return request
    }

    static func fetchRequest(for cid: ChannelId, userId: String) -> NSFetchRequest<ChannelReadDTO> {
        let request = NSFetchRequest<ChannelReadDTO>(entityName: ChannelReadDTO.entityName)
        ChannelReadDTO.applyPrefetchingState(to: request)
        request.predicate = NSPredicate(format: "channel.cid == %@ && user.id == %@", cid.rawValue, userId)
        return request
    }

    static func load(userId: String, context: NSManagedObjectContext) -> [ChannelReadDTO] {
        load(by: fetchRequest(userId: userId), context: context)
    }

    static func load(cid: ChannelId, userId: String, context: NSManagedObjectContext) -> ChannelReadDTO? {
        load(by: fetchRequest(for: cid, userId: userId), context: context).first
    }

    static func load(id: String, context: NSManagedObjectContext) -> ChannelReadDTO? {
        load(by: id, context: context).first as? Self
    }

    static func loadOrCreate(
        cid: ChannelId,
        userId: String,
        context: NSManagedObjectContext,
        cache: PreWarmedCache?
    ) -> ChannelReadDTO {
        let readId = createId(cid: cid, userId: userId)
        if let cached = cache?.model(for: readId, context: context, type: ChannelReadDTO.self) {
            return cached
        }

        if let existing = load(id: readId, context: context) {
            return existing
        }

        let request = fetchRequest(id: readId)
        let new = NSEntityDescription.insertNewObject(into: context, for: request)
        new.id = readId
        new.channel = ChannelDTO.loadOrCreate(cid: cid, context: context, cache: cache)
        new.user = UserDTO.loadOrCreate(id: userId, context: context, cache: cache)
        return new
    }

    /// Snapshots the current state of `ChannelReadDTO` and returns an immutable model object from it.
    func asModel() throws -> ChatChannelRead { try .create(fromDTO: self) }
}

// MARK: Saving and loading the data

extension NSManagedObjectContext {
    func saveChannelRead(
        payload: ChannelReadPayload,
        for cid: ChannelId,
        cache: PreWarmedCache?
    ) throws -> ChannelReadDTO {
        let dto = ChannelReadDTO.loadOrCreate(cid: cid, userId: payload.user.id, context: self, cache: cache)

        dto.user = try saveUser(payload: payload.user)

        let isLocallyTracked = !dto.isInserted
            && chatClientConfig?.isLocalUnreadCountEnabled == true
            && !dto.channel.config.readEventsEnabled

        if !isLocallyTracked {
            dto.lastReadAt = payload.lastRead.bridgeDate
            dto.lastReadMessageId = payload.lastReadMessageId
            dto.unreadMessageCount = Int32(payload.unreadMessages)
            dto.softUnread = payload.unreadMessages == 0 && (payload.softUnread ?? false)
        }
        dto.lastDeliveredAt = payload.lastDeliveredAt?.bridgeDate
        dto.lastDeliveredMessageId = payload.lastDeliveredMessageId

        return dto
    }

    func markChannelAsRead(cid: ChannelId, userId: UserId, at: Date) {
        if let read = loadChannelRead(cid: cid, userId: userId) {
            let previousLastReadAt = read.lastReadAt
            let wasUnread = ChannelListQueryDTO.hasUnread(of: read.channel, currentUserId: userId)

            // We have a read object saved, we can update it
            read.lastReadAt = at.bridgeDate
            read.unreadMessageCount = 0
            read.softUnread = false
            if userId == currentUser?.user.id {
                updateFilteredGroupUnreadChannelCountsForUnreadTransition(of: read.channel, wasUnread: wasUnread)
            }

            // Mark messages authored by the current user sent within `previousLastReadAt...at` window
            // as seen by the channel member with `userId`.
            markMessagesFromCurrentUserAsRead(
                for: read,
                previousReadAt: previousLastReadAt
            )
        } else if let channel = channel(cid: cid), let member = channel.members.first(where: { $0.user.id == userId }) {
            // We don't have a read object, but the user is a member.
            // We can safely create a read object for the user
            let read = ChannelReadDTO.loadOrCreate(cid: cid, userId: userId, context: self, cache: nil)
            read.channel = channel
            read.user = member.user
            read.lastReadAt = at.bridgeDate
            read.unreadMessageCount = 0
            read.softUnread = false

            // Mark all locally existed messages authored by the current user
            // as seen by the channel member with `userId`.
            markMessagesFromCurrentUserAsRead(
                for: read,
                previousReadAt: Date.distantPast.bridgeDate
            )
        } else {
            // If we don't have a read object saved for the user,
            // and the user is not a member,
            // we can safely discard this event.
            log.debug(
                "Discarding read event for cid \(cid) and userId \(userId). "
                    + "This is expected when the user calls `markRead` but they're not a member."
            )
        }
    }

    func markChannelAsUnread(
        for cid: ChannelId,
        userId: UserId,
        from request: MarkUnreadRequest,
        lastReadMessageId: MessageId?,
        lastReadAt: Date?,
        unreadMessagesCount: Int?
    ) {
        if request.isSoftUnread {
            let read: ChannelReadDTO
            if let existing = loadChannelRead(cid: cid, userId: userId) {
                read = existing
            } else if let channel = channel(cid: cid) {
                read = ChannelReadDTO.loadOrCreate(cid: cid, userId: userId, context: self, cache: nil)
                read.channel = channel
                read.lastReadAt = (lastReadAt ?? Date()).bridgeDate
                read.unreadMessageCount = 0
            } else {
                return
            }

            let wasUnread = ChannelListQueryDTO.hasUnread(of: read.channel, currentUserId: userId)
            if read.unreadMessageCount == 0 {
                read.softUnread = true
            }
            if userId == currentUser?.user.id {
                updateFilteredGroupUnreadChannelCountsForUnreadTransition(of: read.channel, wasUnread: wasUnread)
            }
            return
        }

        guard let read = loadChannelRead(cid: cid, userId: userId) else { return }

        let findMessageDTO: () -> MessageDTO? = {
            if let messageId = request.messageId {
                return self.message(id: messageId)
            } else if let messageTimestamp = request.messageTimestamp {
                let clientConfig = self.chatClientConfig
                return try? MessageDTO.loadMessage(
                    beforeOrEqual: messageTimestamp,
                    cid: cid.rawValue,
                    shouldShowShadowedMessages: clientConfig?.shouldShowShadowedMessages ?? false,
                    context: self
                )
            } else {
                return nil
            }
        }
        guard let message = findMessageDTO() else { return }

        let wasUnread = ChannelListQueryDTO.hasUnread(of: read.channel, currentUserId: userId)
        let lastReadAt = lastReadAt ?? message.createdAt.bridgeDate
        read.lastReadAt = lastReadAt.bridgeDate
        read.lastReadMessageId = lastReadMessageId

        let excludesMessageId = request.messageId == nil
        let messagesCount = unreadMessagesCount ?? MessageDTO.countOtherUserMessages(
            in: read.channel.cid,
            createdAtFrom: lastReadAt,
            excludingMessageId: excludesMessageId ? message.id : nil,
            context: self
        )
        read.unreadMessageCount = Int32(messagesCount)
        read.softUnread = false
        if userId == currentUser?.user.id {
            updateFilteredGroupUnreadChannelCountsForUnreadTransition(of: read.channel, wasUnread: wasUnread)
        }
    }

    func markChannelAsUnread(cid: ChannelId, by userId: UserId) {
        guard let read = loadChannelRead(cid: cid, userId: userId) else { return }

        delete(read)
    }

    func clearSoftUnread(for cid: ChannelId, userId: UserId) {
        guard let read = loadChannelRead(cid: cid, userId: userId), read.softUnread else { return }
        let wasUnread = ChannelListQueryDTO.hasUnread(of: read.channel, currentUserId: userId)
        read.softUnread = false
        if userId == currentUser?.user.id {
            updateFilteredGroupUnreadChannelCountsForUnreadTransition(of: read.channel, wasUnread: wasUnread)
        }
    }

    func loadOrCreateChannelRead(cid: ChannelId, userId: String) -> ChannelReadDTO? {
        ChannelReadDTO.loadOrCreate(cid: cid, userId: userId, context: self, cache: nil)
    }

    func loadChannelRead(cid: ChannelId, userId: String) -> ChannelReadDTO? {
        ChannelReadDTO.load(cid: cid, userId: userId, context: self)
    }

    func loadChannelReads(for userId: UserId) -> [ChannelReadDTO] {
        ChannelReadDTO.load(userId: userId, context: self)
    }

    private func markMessagesFromCurrentUserAsRead(
        for read: ChannelReadDTO,
        previousReadAt: DBDate
    ) {
        guard read.user.currentUser == nil else {
            // Current user is not accounted in his own message reads.
            return
        }

        let messages = MessageDTO.loadCurrentUserMessages(
            in: read.channel.cid,
            createdAtFrom: previousReadAt.bridgeDate,
            createdAtThrough: read.lastReadAt.bridgeDate,
            context: self
        )

        for message in messages {
            message.reads.insert(read)
        }
    }
}

extension ChannelReadDTO {
    override class func prefetchedRelationshipKeyPaths() -> [String] {
        [KeyPath.string(\ChannelReadDTO.user)]
    }
}

extension ChatChannelRead {
    fileprivate static func create(fromDTO dto: ChannelReadDTO) throws -> ChatChannelRead {
        try dto.isNotDeleted()
        return try .init(
            lastReadAt: dto.lastReadAt.bridgeDate,
            lastReadMessageId: dto.lastReadMessageId,
            unreadMessagesCount: Int(dto.unreadMessageCount),
            softUnread: dto.softUnread,
            user: dto.user.asModel(),
            lastDeliveredAt: dto.lastDeliveredAt?.bridgeDate,
            lastDeliveredMessageId: dto.lastDeliveredMessageId
        )
    }
}

extension MarkUnreadRequest {
    var isSoftUnread: Bool {
        messageId == nil && messageTimestamp == nil && threadId == nil
    }
}
