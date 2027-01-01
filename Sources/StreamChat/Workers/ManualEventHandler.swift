//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

import Foundation

/// Handles manual event processing for channels that opt out of middleware processing.
class ManualEventHandler: @unchecked Sendable {
    /// The database used when evaluating events.
    private let database: DatabaseContainer

    /// The queue for thread-safe operations.
    private let queue: DispatchQueue

    // The channels for which events will not be processed by the middlewares.
    private var channelIds: Set<ChannelId> = []

    // Some events require the chat channel data, so we need to fetch it from local DB.
    // We try to only do this once, to avoid unnecessary DB fetches.
    private var cachedChannels: [ChannelId: ChatChannel] = [:]

    init(
        database: DatabaseContainer,
        cachedChannels: [ChannelId: ChatChannel] = [:],
        queue: DispatchQueue = DispatchQueue(label: "io.getstream.chat.manualEventHandler", qos: .utility)
    ) {
        self.database = database
        self.cachedChannels = cachedChannels
        self.queue = queue
    }

    /// Registers a channel for manual event handling.
    ///
    /// The middleware's will not process events for this channel.
    func register(channelId: ChannelId) {
        queue.async { [weak self] in
            self?.channelIds.insert(channelId)
        }
    }

    /// Unregister a channel for manual event handling.
    func unregister(channelId: ChannelId) {
        queue.async { [weak self] in
            self?.channelIds.remove(channelId)
            self?.cachedChannels.removeValue(forKey: channelId)
        }
    }

    /// Converts a manual event to its domain representation.
    func handle(_ event: Event, session: DatabaseSession) -> Event? {
        guard let wsEvent = event as? WSEvent else {
            return nil
        }

        guard let cid = wsEvent.commonData.cid else {
            return nil
        }

        guard isRegistered(channelId: cid) else {
            return nil
        }

        switch wsEvent {
        case let .typeMessageNewEvent(eventPayload):
            return createMessageNewEvent(from: eventPayload, cid: cid, session: session)

        case let .typeMessageUpdatedEvent(eventPayload):
            return createMessageUpdatedEvent(from: eventPayload, cid: cid, session: session)

        case let .typeMessageDeletedEvent(eventPayload):
            return createMessageDeletedEvent(from: eventPayload, cid: cid, session: session)

        case let .typeReactionNewEvent(eventPayload):
            return createReactionNewEvent(from: eventPayload, cid: cid, session: session)

        case let .typeReactionUpdatedEvent(eventPayload):
            return createReactionUpdatedEvent(from: eventPayload, cid: cid, session: session)

        case let .typeReactionDeletedEvent(eventPayload):
            return createReactionDeletedEvent(from: eventPayload, cid: cid, session: session)

        case let .typeTypingStartEvent(eventPayload):
            return createTypingEvent(from: eventPayload, cid: cid)

        case let .typeTypingStopEvent(eventPayload):
            return createTypingEvent(from: eventPayload, cid: cid)

        default:
            return nil
        }
    }

    private func isRegistered(channelId: ChannelId) -> Bool {
        queue.sync { channelIds.contains(channelId) }
    }

    // MARK: - Event Creation Helpers

    private func createMessageNewEvent(
        from payload: MessageNewEventDTO,
        cid: ChannelId,
        session: DatabaseSession
    ) -> MessageNewEvent? {
        guard
            let userPayload = payload.user,
            let channel = getLocalChannel(id: cid, session: session),
            let currentUserId = session.currentUser?.user.id
        else {
            return nil
        }

        let message = payload.message.asModel(cid: cid, currentUserId: currentUserId, channelReads: channel.reads)

        return MessageNewEvent(
            user: userPayload.asModel(),
            message: message,
            channel: channel,
            createdAt: payload.createdAt,
            watcherCount: payload.watcherCount,
            unreadCount: payload.totalUnreadCount.map {
                .init(
                    channels: payload.unreadChannels ?? 0,
                    messages: $0,
                    threads: 0
                )
            }
        )
    }

    private func createMessageUpdatedEvent(
        from payload: MessageUpdatedEventDTO,
        cid: ChannelId,
        session: DatabaseSession
    ) -> MessageUpdatedEvent? {
        guard
            let userPayload = payload.user,
            let currentUserId = session.currentUser?.user.id,
            let channel = getLocalChannel(id: cid, session: session)
        else { return nil }

        let message = payload.message.asModel(cid: cid, currentUserId: currentUserId, channelReads: channel.reads)

        return MessageUpdatedEvent(
            user: userPayload.asModel(),
            channel: channel,
            message: message,
            createdAt: payload.createdAt
        )
    }

    private func createMessageDeletedEvent(
        from payload: MessageDeletedEventDTO,
        cid: ChannelId,
        session: DatabaseSession
    ) -> MessageDeletedEvent? {
        guard
            let currentUserId = session.currentUser?.user.id,
            let channel = getLocalChannel(id: cid, session: session)
        else { return nil }

        let message = payload.message.asModel(cid: cid, currentUserId: currentUserId, channelReads: channel.reads)
        let userPayload = payload.user

        return MessageDeletedEvent(
            user: userPayload?.asModel(),
            channel: channel,
            message: message,
            createdAt: payload.createdAt,
            isHardDelete: payload.hardDelete ?? false,
            deletedForMe: payload.deletedForMe ?? false
        )
    }

    private func createReactionNewEvent(
        from payload: ReactionNewEventDTO,
        cid: ChannelId,
        session: DatabaseSession
    ) -> ReactionNewEvent? {
        guard
            let userPayload = payload.user,
            let messagePayload = payload.message,
            let reactionPayload = payload.reaction,
            let currentUserId = session.currentUser?.user.id,
            let channel = getLocalChannel(id: cid, session: session)
        else { return nil }

        let message = messagePayload.asModel(cid: cid, currentUserId: currentUserId, channelReads: channel.reads)

        return ReactionNewEvent(
            user: userPayload.asModel(),
            cid: cid,
            message: message,
            reaction: reactionPayload.asModel(messageId: messagePayload.id),
            createdAt: payload.createdAt
        )
    }

    private func createReactionUpdatedEvent(
        from payload: ReactionUpdatedEventDTO,
        cid: ChannelId,
        session: DatabaseSession
    ) -> ReactionUpdatedEvent? {
        guard
            let userPayload = payload.user,
            let reactionPayload = payload.reaction,
            let currentUserId = session.currentUser?.user.id,
            let channel = getLocalChannel(id: cid, session: session)
        else { return nil }

        let message = payload.message.asModel(cid: cid, currentUserId: currentUserId, channelReads: channel.reads)

        return ReactionUpdatedEvent(
            user: userPayload.asModel(),
            cid: cid,
            message: message,
            reaction: reactionPayload.asModel(messageId: payload.message.id),
            createdAt: payload.createdAt
        )
    }

    private func createTypingEvent(from payload: TypingEventDTO, cid: ChannelId) -> TypingEvent? {
        guard let userPayload = payload.user else { return nil }

        return TypingEvent(
            isTyping: payload.isTyping,
            cid: cid,
            user: userPayload.asModel(),
            memberInfo: payload.member?.asModel(),
            parentId: payload.parentId,
            createdAt: payload.createdAt
        )
    }

    private func createReactionDeletedEvent(
        from payload: ReactionDeletedEventDTO,
        cid: ChannelId,
        session: DatabaseSession
    ) -> ReactionDeletedEvent? {
        guard
            let userPayload = payload.user,
            let messagePayload = payload.message,
            let reactionPayload = payload.reaction,
            let currentUserId = session.currentUser?.user.id,
            let channel = getLocalChannel(id: cid, session: session)
        else { return nil }

        let message = messagePayload.asModel(cid: cid, currentUserId: currentUserId, channelReads: channel.reads)

        return ReactionDeletedEvent(
            user: userPayload.asModel(),
            cid: cid,
            message: message,
            reaction: reactionPayload.asModel(messageId: messagePayload.id),
            createdAt: payload.createdAt
        )
    }

    // This is only needed because some events wrongly require the channel to create them.
    private func getLocalChannel(id: ChannelId, session: DatabaseSession) -> ChatChannel? {
        if let cachedChannel = queue.sync(execute: { cachedChannels[id] }) {
            return cachedChannel
        }

        let channel = try? session.channel(cid: id)?.asModel()
        if let channel {
            queue.sync {
                cachedChannels[id] = channel
            }
        }
        return channel
    }
}
