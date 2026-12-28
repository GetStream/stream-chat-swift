//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// When we receive events, we need to check if a channel should be added or removed from
/// the current group-based query depending on the following events:
/// - Channel created: We analyse if the channel should be added to the current group.
/// - New message sent: This means the channel will reorder and appear on first position,
///   so we also analyse if it should be added to the current group.
/// - Channel is updated: We re-evaluate membership — the channel's `"group"` extra-data may have
///   changed, which can move it into or out of this query.
/// - Channel is hidden, deleted, disabled, or the current user was removed from it: the backend
///   leaves it out of grouped queries, so it is unlinked. Channel visible re-links it.
///
/// Only channels the current user is a member of are linked, and the channel's `"group"` extra-data value decides where:
/// - The ``GroupedChannelKey/all`` query is a catch-all: every channel links into it, including channels without a group.
/// - Any other `groupKey` links a channel only when its `"group"` value equals the query's `groupKey`;
///   otherwise the channel is unlinked.
///
/// When the group was queried with a filter, the channel must also match it, evaluated as a Core Data predicate.
/// The backend sends no event when a channel passes a `query_timestamp` cutoff, so linked channels are
/// re-checked periodically and unlinked once they no longer match. Reconnect sync re-checks them too,
/// because the events it replays are not posted.
///
/// `notification.message_new` and `notification.channel_partial_updated` carry no membership, so a channel without a stored
/// one is watched first and linked once watching saves it. It isn't linked when the query doesn't watch.
final class GroupedChannelListLinker: Sendable, ChannelListLinking {
    private let channelWatcherHandler: ChannelWatcherHandling
    private let databaseContainer: DatabaseContainer
    private nonisolated(unsafe) var eventObservers = [EventObserver]()
    private nonisolated(unsafe) var expirySweepTimer: RepeatingTimerControl?
    private let query: ChannelListQuery
    private nonisolated(unsafe) let timerType: TimerScheduling.Type

    init(
        query: ChannelListQuery,
        databaseContainer: DatabaseContainer,
        channelWatcherHandler: ChannelWatcherHandling,
        timerType: TimerScheduling.Type = DefaultTimer.self
    ) {
        self.channelWatcherHandler = channelWatcherHandler
        self.databaseContainer = databaseContainer
        self.query = query
        self.timerType = timerType
    }

    func start(with nc: EventNotificationCenter) {
        guard eventObservers.isEmpty else { return }
        eventObservers = [
            EventObserver(
                notificationCenter: nc,
                transform: { $0 as? NotificationAddedToChannelEvent },
                callback: { [weak self] event in self?.updateLinking(for: event.channel.cid) }
            ),
            EventObserver(
                notificationCenter: nc,
                transform: { $0 as? MessageNewEvent },
                callback: { [weak self] event in
                    self?.updateLinking(
                        for: event.channel.cid,
                        isNewMessage: true,
                        wasChannelSoftUnread: event.wasChannelSoftUnread
                    )
                }
            ),
            EventObserver(
                notificationCenter: nc,
                transform: { $0 as? NotificationMessageNewEvent },
                // Members who aren't watching receive it without membership, so a channel without one is watched first.
                // Note that we check for local channel state where membership information might still be there.
                callback: { [weak self] event in
                    guard let self else { return }
                    if event.channel.membership != nil {
                        self.updateLinking(
                            for: event.cid,
                            isNewMessage: true,
                            wasChannelSoftUnread: event.wasChannelSoftUnread
                        )
                    } else if self.isInGroup(event.channel.extraData[GroupedChannelKey.group]?.stringValue) {
                        self.watchAndLinkIfNeeded(
                            event.cid,
                            queryTimestamp: event.queryTimestamp,
                            isNewMessage: true,
                            wasChannelSoftUnread: event.wasChannelSoftUnread
                        )
                    }
                }
            ),
            EventObserver(
                notificationCenter: nc,
                transform: { $0 as? ChannelUpdatedEvent },
                callback: { [weak self] event in self?.updateLinking(for: event.channel.cid) }
            ),
            EventObserver(
                notificationCenter: nc,
                transform: { $0 as? ChannelHiddenEvent },
                callback: { [weak self] event in self?.updateLinking(for: event.cid) }
            ),
            EventObserver(
                notificationCenter: nc,
                transform: { $0 as? ChannelDeletedEvent },
                callback: { [weak self] event in self?.updateLinking(for: event.cid) }
            ),
            EventObserver(
                notificationCenter: nc,
                transform: { $0 as? NotificationChannelDeletedEvent },
                callback: { [weak self] event in self?.updateLinking(for: event.cid) }
            ),
            EventObserver(
                notificationCenter: nc,
                transform: { $0 as? NotificationRemovedFromChannelEvent },
                callback: { [weak self] event in self?.updateLinking(for: event.cid) }
            ),
            EventObserver(
                notificationCenter: nc,
                transform: { $0 as? ChannelVisibleEvent },
                callback: { [weak self] event in self?.updateLinking(for: event.cid) }
            ),
            EventObserver(
                notificationCenter: nc,
                transform: { $0 as? NotificationChannelPartialUpdatedEvent },
                // Members who aren't watching receive it without membership (we also check membership state from the local store).
                callback: { [weak self] event in self?.handlePartialUpdate(event) }
            )
        ]
        expirySweepTimer = timerType.scheduleRepeating(
            timeInterval: 60,
            queue: .global(qos: .utility),
            onFire: { [weak self] in self?.removeExpiredChannels() }
        )
        expirySweepTimer?.resume()
    }

    private func handlePartialUpdate(_ event: NotificationChannelPartialUpdatedEvent) {
        if event.hasMembership {
            updateLinking(for: event.cid, skipsBelowLoadedChannels: true)
        } else if isInGroup(event.group) {
            watchAndLinkIfNeeded(event.cid, queryTimestamp: event.queryTimestamp)
        }
    }

    private func watchAndLinkIfNeeded(
        _ cid: ChannelId,
        queryTimestamp: Date,
        isNewMessage: Bool = false,
        wasChannelSoftUnread: Bool = false
    ) {
        // Watching fetches and saves the channel, then it can be linked to the query.
        databaseContainer.read({ [query] session in
            guard let queryDTO = session.channelListQuery(query) else { return false }
            return queryDTO.watch && Self.isWithinLoadedChannels(queryTimestamp, of: queryDTO)
        }, completion: { [weak self] result in
            if case .success(true) = result {
                self?.channelWatcherHandler.attemptToWatch(channelIds: [cid]) { [weak self] error in
                    if let error {
                        log.warning("Failed to start watching channel before linking: \(cid), error: \(error.localizedDescription)")
                    } else {
                        self?.updateLinking(
                            for: cid,
                            isNewMessage: isNewMessage,
                            wasChannelSoftUnread: wasChannelSoftUnread,
                            startsWatching: false
                        )
                    }
                }
            }
        })
    }

    private func removeExpiredChannels() {
        guard let groupKey = query.groupKey else { return }
        databaseContainer.write({ session in
            try session.unlinkGroupedChannels(in: groupKey)
        }, completion: { error in
            guard let error else { return }
            log.error(error)
        })
    }

    /// Links or unlinks the channel for the current grouped query in a single DB write, based on
    /// whether it should belong to the query and whether it is already part of the list.
    /// After a fresh link, starts watching the channel when the query was issued with
    /// ``QueryOptions/watch`` and the channel isn't already linked to another query.
    private func updateLinking(
        for cid: ChannelId,
        isNewMessage: Bool = false,
        wasChannelSoftUnread: Bool = false,
        skipsBelowLoadedChannels: Bool = false,
        startsWatching: Bool = true
    ) {
        databaseContainer.write(converting: { [query] session -> Bool in
            guard let groupKey = query.groupKey, let (channelDTO, queryDTO) = session.getChannelWithQuery(cid: cid, query: query) else { return false }
            let shouldBelong = try session.canLinkChannel(channelDTO, toGroup: groupKey)
            let isInList = queryDTO.channels.contains(channelDTO)
            if shouldBelong, !isInList, !skipsBelowLoadedChannels || Self.isWithinLoadedChannels(channelDTO.queryTimestamp.bridgeDate, of: queryDTO) {
                // Channel isn't linked to any query yet, so it isn't already being watched.
                let shouldStartWatching = startsWatching && queryDTO.watch && channelDTO.queries.isEmpty
                queryDTO.channels.insert(channelDTO)
                // A channel that was already unread (by message count or soft unread) before this message was counted as not loaded.
                if isNewMessage, queryDTO.groupFilterJSONData != nil, let currentUserId = session.currentUser?.user.id,
                   wasChannelSoftUnread
                   || ChannelListQueryDTO.isSoftUnread(of: channelDTO, currentUserId: currentUserId)
                   || ChannelListQueryDTO.unreadMessageCount(of: channelDTO, currentUserId: currentUserId) > 1 {
                    queryDTO.groupNotLoadedUnreadCount = max(0, queryDTO.groupNotLoadedUnreadCount - 1)
                }
                session.updateFilteredGroupUnreadChannelCounts(for: [queryDTO])
                return shouldStartWatching
            } else if !shouldBelong, isInList {
                queryDTO.channels.remove(channelDTO)
                session.updateFilteredGroupUnreadChannelCounts(for: [queryDTO])
            }
            return false
        }, completion: { [channelWatcherHandler] result in
            switch result {
            case .failure(let error):
                log.error(error)
            case .success(let shouldStartWatching):
                guard shouldStartWatching else { return }
                channelWatcherHandler.attemptToWatch(channelIds: [cid]) { error in
                    guard let error else { return }
                    log.warning("Failed to start watching linked channel: \(cid), error: \(error.localizedDescription)")
                }
            }
        })
    }

    private func isInGroup(_ group: String?) -> Bool {
        query.groupKey == GroupedChannelKey.all || (group != nil && query.groupKey == group)
    }

    private static func isWithinLoadedChannels(_ queryTimestamp: Date, of queryDTO: ChannelListQueryDTO) -> Bool {
        guard queryDTO.next != nil, let lastLoaded = queryDTO.channels.map(\.queryTimestamp.bridgeDate).min() else { return true }
        return queryTimestamp >= lastLoaded
    }
}
