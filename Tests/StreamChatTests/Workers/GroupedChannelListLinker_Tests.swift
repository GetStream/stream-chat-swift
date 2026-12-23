//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class GroupedChannelListLinker_Tests: XCTestCase {
    private var channelWatcherHandler: ChannelWatcherHandler_Mock!
    private var database: DatabaseContainer_Spy!
    private var eventNotificationCenter: PersistentEventNotificationCenter!
    private var time: VirtualTime!
    private var linker: GroupedChannelListLinker!
    private let query = ChannelListQuery(groupKey: "expired")
    private let currentUserId = UserId.unique

    override func setUp() {
        super.setUp()
        database = DatabaseContainer_Spy()
        eventNotificationCenter = PersistentEventNotificationCenter(database: database)
        time = VirtualTime()
        VirtualTimeTimer.time = time
        channelWatcherHandler = ChannelWatcherHandler_Mock()
        linker = GroupedChannelListLinker(
            query: query,
            databaseContainer: database,
            channelWatcherHandler: channelWatcherHandler,
            timerType: VirtualTimeTimer.self
        )
        linker.start(with: eventNotificationCenter)
    }

    override func tearDown() {
        linker = nil
        VirtualTimeTimer.invalidate()
        time = nil
        eventNotificationCenter = nil
        database = nil
        channelWatcherHandler = nil
        super.tearDown()
    }

    func test_messageNew_whenChannelActivityIsWithinCutoff_linksChannel() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup()
        // The event's message is already saved when observers are notified.
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), isLinked: false)

        try process(messageNewEvent(cid: cid))

        XCTAssertEqual(true, isLinked(cid))
    }

    func test_messageNew_whenChannelActivityIsOutsideCutoff_unlinksChannel() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup()
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(30), isLinked: true)

        try process(messageNewEvent(cid: cid))

        XCTAssertEqual(false, isLinked(cid))
    }

    func test_messageNew_whenNotLoadedUnreadChannelIsLinked_movesItOutOfTheNotLoadedCount() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup(groupNotLoadedUnreadCount: 2)
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), unreadMessages: 2, isLinked: false)

        try process(messageNewEvent(cid: cid))

        XCTAssertEqual(["expired": 2], unreadChannelCountsByGroup())
    }

    func test_messageNew_whenNotLoadedSoftUnreadChannelIsLinked_movesItOutOfTheNotLoadedCount() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup(groupNotLoadedUnreadCount: 1)
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), unreadMessages: 1, isLinked: false)

        try process(messageNewEvent(cid: cid, wasChannelSoftUnread: true))

        XCTAssertEqual(["expired": 1], unreadChannelCountsByGroup())
    }

    func test_messageNew_whenNotLoadedSoftUnreadChannelReceivesOwnMessage_movesItOutOfTheNotLoadedCount() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup(groupNotLoadedUnreadCount: 1)
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), unreadMessages: 0, isLinked: false)

        try process(messageNewEvent(cid: cid, wasChannelSoftUnread: true))

        XCTAssertEqual(["expired": 0], unreadChannelCountsByGroup())
    }

    func test_messageNew_whenNotLoadedChannelRemainsSoftUnread_movesItOutOfTheNotLoadedCount() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup(groupNotLoadedUnreadCount: 1)
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), unreadMessages: 0, softUnread: true, isLinked: false)

        try process(messageNewEvent(cid: cid))

        XCTAssertEqual(["expired": 1], unreadChannelCountsByGroup())
    }

    func test_messageNewDTO_throughReadUpdaterMiddleware_whenNotLoadedSoftUnreadChannelIsLinked_doesNotOvercount() throws {
        let cid = ChannelId.unique
        let sender = UserPayload.dummy(userId: .unique)
        try saveFilteredGroup(groupNotLoadedUnreadCount: 1)
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), unreadMessages: 0, softUnread: true, isLinked: false)

        struct DomainEventReaderMiddleware: EventMiddleware {
            func handle(event: Event, session: DatabaseSession) -> Event? {
                if let dto = event as? EventDTO {
                    _ = dto.toDomainEvent(session: session)
                }
                return event
            }
        }
        eventNotificationCenter.add(middlewares: [
            EventDataProcessorMiddleware(),
            ChannelReadUpdaterMiddleware(
                newProcessedMessageIds: { [weak eventNotificationCenter] in eventNotificationCenter?.newMessageIds ?? [] }
            ),
            DomainEventReaderMiddleware(),
            GroupedUnreadChannelsMiddleware(),
            EventDTOConverterMiddleware()
        ])

        let message: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: sender.id,
            createdAt: Date()
        )
        let dto = MessageNewEventDTO(
            cid: cid,
            createdAt: message.createdAt,
            message: message,
            user: sender
        )
        try process(WSEvent.typeMessageNewEvent(dto))

        XCTAssertEqual(true, isLinked(cid))
        XCTAssertEqual(["expired": 1], unreadChannelCountsByGroup())
    }

    func test_messageNewDTO_whenOwnMessageSentLocallyInNotLoadedSoftUnreadChannel_decrementsFilteredGroupCount() throws {
        let cid = ChannelId.unique
        let currentUserPayload = UserPayload.dummy(userId: currentUserId)
        try saveFilteredGroup(groupNotLoadedUnreadCount: 1)
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), unreadMessages: 0, softUnread: true, isLinked: false)

        eventNotificationCenter.add(middlewares: [
            EventDataProcessorMiddleware(),
            ChannelReadUpdaterMiddleware(
                newProcessedMessageIds: { [weak eventNotificationCenter] in eventNotificationCenter?.newMessageIds ?? [] }
            ),
            GroupedUnreadChannelsMiddleware(),
            EventDTOConverterMiddleware()
        ])

        let messageId = MessageId.unique
        let message: MessagePayload = .dummy(
            messageId: messageId,
            authorUserId: currentUserId,
            createdAt: Date(),
            cid: cid
        )
        let messageRepository = MessageRepository(database: database, apiClient: APIClient_Spy())
        let savedResult = try waitFor {
            messageRepository.saveSuccessfullySentMessage(message: message, completion: $0)
        }
        XCTAssertNotNil(try? savedResult.get())
        XCTAssertEqual(["expired": 0], unreadChannelCountsByGroup())

        let dto = MessageNewEventDTO(
            cid: cid,
            createdAt: message.createdAt,
            message: message,
            user: currentUserPayload
        )
        try process(WSEvent.typeMessageNewEvent(dto))

        XCTAssertEqual(true, isLinked(cid))
        XCTAssertEqual(["expired": 0], unreadChannelCountsByGroup())
    }

    func test_saveSentReaction_whenNotLoadedSoftUnreadChannel_decrementsFilteredGroupCount() throws {
        let cid = ChannelId.unique
        let messageId = MessageId.unique
        try saveFilteredGroup(groupNotLoadedUnreadCount: 1)
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), unreadMessages: 0, softUnread: true, isLinked: false)

        let message = MessageResponse.dummy(messageId: messageId, authorUserId: .unique, cid: cid)
        let reaction = MessageReactionPayload(
            type: MessageReactionType(rawValue: "like"),
            score: 1,
            messageId: messageId,
            createdAt: Date(),
            updatedAt: Date(),
            user: .dummy(userId: currentUserId),
            extraData: [:]
        )
        let messageRepository = MessageRepository(database: database, apiClient: APIClient_Spy())
        try waitFor { completion in
            messageRepository.saveSentReaction(message: message, reaction: reaction, version: nil) {
                completion(())
            }
        }

        XCTAssertEqual(["expired": 0], unreadChannelCountsByGroup())
    }

    func test_markUnread_whenUnlinkedChannelMarkedSoftUnreadThenReceivesMessage_keepsFilteredGroupCountAccurate() throws {
        let cid = ChannelId.unique
        let currentUserPayload = UserPayload.dummy(userId: currentUserId)
        let sender = UserPayload.dummy(userId: .unique)
        try saveFilteredGroup(groupNotLoadedUnreadCount: 1)
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), unreadMessages: 0, softUnread: false, isLinked: false)

        eventNotificationCenter.add(middlewares: [
            EventDataProcessorMiddleware(),
            ChannelReadUpdaterMiddleware(
                newProcessedMessageIds: { [weak eventNotificationCenter] in eventNotificationCenter?.newMessageIds ?? [] }
            ),
            GroupedUnreadChannelsMiddleware(),
            EventDTOConverterMiddleware()
        ])

        let markUnreadDTO = NotificationMarkUnreadEventDTO(
            cid: cid,
            createdAt: Date(),
            firstUnreadMessageId: nil,
            lastReadAt: nil,
            softUnread: true,
            totalUnreadCount: 2,
            unreadChannels: 2,
            unreadMessages: 0,
            user: currentUserPayload
        )
        try process(WSEvent.typeNotificationMarkUnreadEvent(markUnreadDTO))
        XCTAssertEqual(["expired": 2], unreadChannelCountsByGroup())

        // Duplicate soft-unread event should not increment again.
        try process(WSEvent.typeNotificationMarkUnreadEvent(markUnreadDTO))
        XCTAssertEqual(["expired": 2], unreadChannelCountsByGroup())

        let message: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: sender.id,
            createdAt: Date()
        )
        let messageDTO = MessageNewEventDTO(
            cid: cid,
            createdAt: message.createdAt,
            message: message,
            user: sender
        )
        try process(WSEvent.typeMessageNewEvent(messageDTO))

        XCTAssertEqual(true, isLinked(cid))
        XCTAssertEqual(["expired": 2], unreadChannelCountsByGroup())
    }

    func test_expirySweep_whenUnreadChannelExpires_unlinksItAndUpdatesFilteredGroupUnreadCount() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup()
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(30), unreadMessages: 1, isLinked: true)
        try database.writeSynchronously { session in
            session.updateFilteredGroupUnreadChannelCounts(for: [session.channelListQuery(self.query)].compactMap { $0 })
        }
        XCTAssertEqual(["expired": 1], unreadChannelCountsByGroup())

        time.run(numberOfSeconds: 60)
        try database.writeSynchronously { _ in }

        XCTAssertEqual(false, isLinked(cid))
        XCTAssertEqual(["expired": 0], unreadChannelCountsByGroup())
    }

    func test_expirySweep_whenGroupHasNoFilter_unlinksOnlyChannelThatLeftTheGroup() throws {
        let leftCid = ChannelId.unique
        let stayingCid = ChannelId.unique
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: .dummy(userId: self.currentUserId, role: .user))
            _ = session.saveQuery(query: self.query)
        }
        try saveChannel(cid: stayingCid, lastMessageAt: daysBeforeNow(30), isLinked: true)
        try saveChannel(cid: leftCid, lastMessageAt: daysBeforeNow(0), isLinked: true)
        // Events replayed by reconnect sync are not posted, so only the stored group changes.
        try saveChannel(cid: leftCid, group: "ended", lastMessageAt: daysBeforeNow(0), isLinked: false)

        time.run(numberOfSeconds: 60)
        try database.writeSynchronously { _ in }

        XCTAssertEqual(false, isLinked(leftCid))
        XCTAssertEqual(true, isLinked(stayingCid))
    }

    func test_channelUpdated_whenStoredGroupLeavesTheGroup_unlinksChannel() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup()
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), isLinked: true)
        try saveChannel(cid: cid, group: "ended", lastMessageAt: daysBeforeNow(0), isLinked: false)

        // The group is read from the stored channel, not from the event payload.
        let staleChannel = ChatChannel.mock(cid: cid, extraData: [GroupedChannelKey.group: .string("expired")])
        try process(ChannelUpdatedEvent(channel: staleChannel, user: nil, message: nil, createdAt: .unique))

        XCTAssertEqual(false, isLinked(cid))
    }

    func test_channelHidden_unlinksChannel_andChannelVisibleLinksItBack() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup()
        // Middlewares update the hidden state before observers are notified.
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), isHidden: true, isLinked: true)

        try process(ChannelHiddenEvent(cid: cid, user: .unique, isHistoryCleared: false, createdAt: .unique))
        XCTAssertEqual(false, isLinked(cid))

        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), isLinked: false)
        try process(ChannelVisibleEvent(cid: cid, user: .unique, createdAt: .unique))
        XCTAssertEqual(true, isLinked(cid))
    }

    func test_messageNew_whenChannelStaysHidden_doesNotLinkChannel() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup()
        // A message from a blocked user does not unhide the channel.
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), isHidden: true, isLinked: false)

        try process(messageNewEvent(cid: cid))

        XCTAssertEqual(false, isLinked(cid))
    }

    func test_channelDeleted_unlinksChannel() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup()
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), deletedAt: .unique, isLinked: true)

        try process(ChannelDeletedEvent(channel: .mock(cid: cid), user: nil, createdAt: .unique))

        XCTAssertEqual(false, isLinked(cid))
    }

    func test_notificationChannelDeleted_unlinksChannel() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup()
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), deletedAt: .unique, isLinked: true)

        try process(NotificationChannelDeletedEvent(cid: cid, channel: .mock(cid: cid), createdAt: .unique))

        XCTAssertEqual(false, isLinked(cid))
    }

    func test_channelUpdated_whenChannelIsDisabled_unlinksChannel() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup()
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), isDisabled: true, isLinked: true)

        try process(ChannelUpdatedEvent(channel: .mock(cid: cid), user: nil, message: nil, createdAt: .unique))

        XCTAssertEqual(false, isLinked(cid))
    }

    func test_notificationRemovedFromChannel_unlinksChannelAndUpdatesFilteredGroupUnreadCount() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup()
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), unreadMessages: 1, isLinked: true)
        try database.writeSynchronously { session in
            session.updateFilteredGroupUnreadChannelCounts(for: [session.channelListQuery(self.query)].compactMap { $0 })
        }
        XCTAssertEqual(["expired": 1], unreadChannelCountsByGroup())

        // The middleware clears the membership before observers are notified.
        try database.writeSynchronously { session in session.channel(cid: cid)?.membership = nil }
        try process(NotificationRemovedFromChannelEvent(user: .unique, cid: cid, member: .mock(id: currentUserId), createdAt: .unique))

        XCTAssertEqual(false, isLinked(cid))
        XCTAssertEqual(["expired": 0], unreadChannelCountsByGroup())
    }

    func test_messageNew_inFilteredAllGroup_linksChannelsMatchingTheirBranch() throws {
        let allQuery = ChannelListQuery(groupKey: GroupedChannelKey.all)
        let allLinker = GroupedChannelListLinker(
            query: allQuery,
            databaseContainer: database,
            channelWatcherHandler: ChannelWatcherHandler_Mock(),
            timerType: VirtualTimeTimer.self
        )
        allLinker.start(with: eventNotificationCenter)
        try saveFilteredGroup(query: allQuery, filter: .or([
            .and([.equal(.group, to: "ended"), .greaterOrEqual(.queryTimestamp, than: .daysAgo(7))]),
            .in(.group, values: ["new"])
        ]))
        let recentEndedCid = ChannelId.unique
        let oldEndedCid = ChannelId.unique
        let oldNewCid = ChannelId.unique
        try saveChannel(cid: recentEndedCid, group: "ended", lastMessageAt: daysBeforeNow(3), isLinked: false)
        try saveChannel(cid: oldEndedCid, group: "ended", lastMessageAt: daysBeforeNow(30), isLinked: false)
        try saveChannel(cid: oldNewCid, group: "new", lastMessageAt: daysBeforeNow(400), isLinked: false)

        for cid in [recentEndedCid, oldEndedCid, oldNewCid] {
            try process(messageNewEvent(cid: cid))
        }

        XCTAssertEqual(true, isLinked(recentEndedCid, in: allQuery))
        XCTAssertEqual(false, isLinked(oldEndedCid, in: allQuery))
        XCTAssertEqual(true, isLinked(oldNewCid, in: allQuery))
    }

    func test_messageNew_whenChannelHasNoGroup_linksItOnlyIntoAllGroup() throws {
        let allQuery = ChannelListQuery(groupKey: GroupedChannelKey.all)
        let allLinker = GroupedChannelListLinker(
            query: allQuery,
            databaseContainer: database,
            channelWatcherHandler: ChannelWatcherHandler_Mock(),
            timerType: VirtualTimeTimer.self
        )
        allLinker.start(with: eventNotificationCenter)
        try saveFilteredGroup()
        try saveFilteredGroup(query: allQuery)
        let cid = ChannelId.unique
        try saveChannel(cid: cid, group: nil, lastMessageAt: daysBeforeNow(0), isLinked: false)

        try process(messageNewEvent(cid: cid))

        XCTAssertEqual(true, isLinked(cid, in: allQuery))
        XCTAssertEqual(false, isLinked(cid))
    }

    func test_messageNew_whenCurrentUserIsNotMember_doesNotLinkChannel() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup()
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), isMember: false, isLinked: false)

        try process(messageNewEvent(cid: cid))

        XCTAssertEqual(false, isLinked(cid))
    }

    func test_notificationMessageNew_whenChannelHasMembership_linksChannel() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup()
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), isLinked: false)

        try process(notificationMessageNewEvent(cid: cid, isMember: true))

        XCTAssertEqual(true, isLinked(cid))
    }

    func test_notificationMessageNew_whenChannelHasNoMembership_watchesAndLinksChannel() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup(watch: true)
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), isMember: false, isLinked: false)

        try process(notificationMessageNewEvent(cid: cid, isMember: false))
        XCTAssertEqual([cid], channelWatcherHandler.attemptToWatch_channelIds)
        XCTAssertEqual(false, isLinked(cid))

        // Watching saves the channel with its membership before the completion runs.
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), isLinked: false)
        channelWatcherHandler.attemptToWatch_completion?(nil)
        try database.writeSynchronously { _ in }

        XCTAssertEqual(true, isLinked(cid))
        XCTAssertEqual(1, channelWatcherHandler.attemptToWatch_callCount)
    }

    func test_channelPartialUpdated_whenStoredChannelEntersTheGroup_linksChannel() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup()
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), isLinked: false)

        try process(channelPartialUpdatedEvent(cid: cid, group: "expired", hasMembership: true))

        XCTAssertEqual(true, isLinked(cid))
    }

    func test_channelPartialUpdated_whenChannelIsNotStoredAndJoinsTheGroup_watchesAndLinksChannel() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup(watch: true)

        try process(channelPartialUpdatedEvent(cid: cid, group: "expired", hasMembership: false))
        XCTAssertEqual([cid], channelWatcherHandler.attemptToWatch_channelIds)
        XCTAssertEqual(false, isLinked(cid))

        // Watching saves the channel before the completion runs.
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(0), isLinked: false)
        channelWatcherHandler.attemptToWatch_completion?(nil)
        try database.writeSynchronously { _ in }

        XCTAssertEqual(true, isLinked(cid))
        XCTAssertEqual(1, channelWatcherHandler.attemptToWatch_callCount)
    }

    func test_channelPartialUpdated_whenChannelIsNotStoredAndGroupDoesNotWatch_doesNotWatchChannel() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup(watch: false)

        try process(channelPartialUpdatedEvent(cid: cid, group: "expired", hasMembership: false))

        XCTAssertEqual(0, channelWatcherHandler.attemptToWatch_callCount)
    }

    func test_channelPartialUpdated_whenChannelIsNotStoredAndBelongsToAnotherGroup_doesNotWatchChannel() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup()

        try process(channelPartialUpdatedEvent(cid: cid, group: "ended", hasMembership: false))

        XCTAssertEqual(0, channelWatcherHandler.attemptToWatch_callCount)
    }

    func test_channelPartialUpdated_whenStoredChannelSortsBelowLoadedPages_doesNotLinkChannel() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup(next: "next")
        try saveChannel(cid: .unique, lastMessageAt: daysBeforeNow(2), isLinked: true)
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(5), isLinked: false)

        try process(channelPartialUpdatedEvent(cid: cid, group: "expired", hasMembership: true))

        XCTAssertEqual(false, isLinked(cid))
    }

    func test_channelPartialUpdated_whenStoredChannelSortsWithinLoadedPages_linksChannel() throws {
        let cid = ChannelId.unique
        try saveFilteredGroup(next: "next")
        try saveChannel(cid: .unique, lastMessageAt: daysBeforeNow(2), isLinked: true)
        try saveChannel(cid: cid, lastMessageAt: daysBeforeNow(1), isLinked: false)

        try process(channelPartialUpdatedEvent(cid: cid, group: "expired", hasMembership: true))

        XCTAssertEqual(true, isLinked(cid))
    }

    // MARK: - Helpers

    // The cutoff is resolved when the predicate is built, so dates are relative to the wall clock.
    private func daysBeforeNow(_ days: Int) -> Date {
        Date().addingTimeInterval(-TimeInterval(days) * 86400)
    }

    private func saveFilteredGroup(
        query: ChannelListQuery? = nil,
        filter: Filter<GroupedChannelsFilterScope> = .greaterOrEqual(.queryTimestamp, than: .daysAgo(14)),
        groupNotLoadedUnreadCount: Int64 = 0,
        next: String? = nil,
        watch: Bool = false
    ) throws {
        let filterJSONData = try JSONEncoder.stream.encode(filter)
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: .dummy(userId: self.currentUserId, role: .user))
            let queryDTO = session.saveQuery(query: query ?? self.query)
            queryDTO.groupFilterJSONData = filterJSONData
            queryDTO.groupNotLoadedUnreadCount = groupNotLoadedUnreadCount
            queryDTO.next = next
            queryDTO.watch = watch
            session.updateFilteredGroupUnreadChannelCounts(for: [queryDTO])
        }
    }

    private func saveChannel(
        cid: ChannelId,
        group: String? = "expired",
        lastMessageAt: Date,
        unreadMessages: Int = 0,
        softUnread: Bool = false,
        isHidden: Bool = false,
        isDisabled: Bool = false,
        deletedAt: Date? = nil,
        isMember: Bool = true,
        isLinked: Bool
    ) throws {
        let read = ChannelReadPayload(
            user: .dummy(userId: currentUserId),
            lastReadAt: lastMessageAt,
            lastReadMessageId: nil,
            unreadMessagesCount: unreadMessages,
            softUnread: softUnread
        )
        let payload = ChannelPayload.dummy(
            channel: .dummy(
                cid: cid,
                extraData: group.map { [GroupedChannelKey.group: .string($0)] } ?? [:],
                lastMessageAt: lastMessageAt,
                createdAt: lastMessageAt,
                deletedAt: deletedAt,
                isDisabled: isDisabled,
                isHidden: isHidden
            ),
            membership: isMember ? .dummy(user: .dummy(userId: currentUserId)) : nil,
            channelReads: [read]
        )
        try database.writeSynchronously { session in
            let channelDTO = try session.saveChannel(payload: payload)
            if isLinked {
                session.channelListQuery(self.query)?.channels.insert(channelDTO)
            }
        }
    }

    private func unreadChannelCountsByGroup() -> [String: Int]? {
        try? database.readSynchronously { $0.currentUser?.unreadChannelCountsByGroup }
    }

    private func isLinked(_ cid: ChannelId, in query: ChannelListQuery? = nil) -> Bool? {
        try? database.readSynchronously { session in
            session.channelListQuery(query ?? self.query)?.channels.contains { $0.cid == cid.rawValue } ?? false
        }
    }

    private func messageNewEvent(cid: ChannelId, wasChannelSoftUnread: Bool = false) -> MessageNewEvent {
        MessageNewEvent(
            user: .unique,
            message: .mock(cid: cid),
            channel: .mock(cid: cid),
            createdAt: .unique,
            watcherCount: nil,
            unreadCount: nil,
            wasChannelSoftUnread: wasChannelSoftUnread
        )
    }

    private func notificationMessageNewEvent(cid: ChannelId, isMember: Bool) -> NotificationMessageNewEvent {
        NotificationMessageNewEvent(
            channel: .mock(
                cid: cid,
                membership: isMember ? .mock(id: currentUserId) : nil,
                extraData: [GroupedChannelKey.group: .string("expired")]
            ),
            message: .mock(cid: cid),
            queryTimestamp: .unique,
            createdAt: .unique,
            unreadCount: nil
        )
    }

    private func channelPartialUpdatedEvent(cid: ChannelId, group: String, hasMembership: Bool) -> NotificationChannelPartialUpdatedEvent {
        NotificationChannelPartialUpdatedEvent(
            cid: cid,
            group: group,
            hasMembership: hasMembership,
            queryTimestamp: .unique,
            createdAt: .unique
        )
    }

    // Observers are notified before the completion runs and the linker's write is queued on the serial
    // writable context, so an empty write after it is a barrier for the linking result.
    // The same holds for the linker's reads on the serial read-only context.
    private func process(_ event: Event) throws {
        let expectation = expectation(description: "Event processed")
        eventNotificationCenter.process([event], completion: { expectation.fulfill() })
        wait(for: [expectation], timeout: defaultTimeout)
        try database.writeSynchronously { _ in }
        try database.readSynchronously { _ in }
    }
}
