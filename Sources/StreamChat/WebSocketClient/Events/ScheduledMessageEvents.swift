//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// Triggered when the current user schedules a message.
///
/// Scheduled message events are only sent to the current user's own connections.
public final class ScheduledMessageCreatedEvent: Event {
    /// The scheduled message.
    public let scheduledMessage: ScheduledMessage

    /// The channel the message is scheduled for.
    public var cid: ChannelId { scheduledMessage.cid }

    /// The event timestamp.
    public let createdAt: Date

    init(scheduledMessage: ScheduledMessage, createdAt: Date) {
        self.scheduledMessage = scheduledMessage
        self.createdAt = createdAt
    }
}

extension ScheduledMessageCreatedEventDTO: EventDTO {
    func toDomainEvent(session: any DatabaseSession) -> Event? {
        guard
            let payload = scheduledMessage,
            let scheduledMessage = try? session.saveScheduledMessage(payload: payload).asModel()
        else { return nil }
        return ScheduledMessageCreatedEvent(scheduledMessage: scheduledMessage, createdAt: createdAt)
    }
}

/// Triggered when the current user edits or reschedules a scheduled message, or when the server starts sending it.
public final class ScheduledMessageUpdatedEvent: Event {
    /// The updated scheduled message.
    public let scheduledMessage: ScheduledMessage

    /// The channel the message is scheduled for.
    public var cid: ChannelId { scheduledMessage.cid }

    /// The event timestamp.
    public let createdAt: Date

    init(scheduledMessage: ScheduledMessage, createdAt: Date) {
        self.scheduledMessage = scheduledMessage
        self.createdAt = createdAt
    }
}

extension ScheduledMessageUpdatedEventDTO: EventDTO {
    func toDomainEvent(session: any DatabaseSession) -> Event? {
        guard
            let payload = scheduledMessage,
            let scheduledMessage = try? session.saveScheduledMessage(payload: payload).asModel()
        else { return nil }
        return ScheduledMessageUpdatedEvent(scheduledMessage: scheduledMessage, createdAt: createdAt)
    }
}

/// Triggered when the current user deletes a scheduled message.
public final class ScheduledMessageDeletedEvent: Event {
    /// The deleted scheduled message.
    public let scheduledMessage: ScheduledMessage

    /// The channel the message was scheduled for.
    public var cid: ChannelId { scheduledMessage.cid }

    /// The event timestamp.
    public let createdAt: Date

    init(scheduledMessage: ScheduledMessage, createdAt: Date) {
        self.scheduledMessage = scheduledMessage
        self.createdAt = createdAt
    }
}

extension ScheduledMessageDeletedEventDTO: EventDTO {
    func toDomainEvent(session: any DatabaseSession) -> Event? {
        guard
            let payload = scheduledMessage,
            let scheduledMessage = try? session.saveScheduledMessage(payload: payload).asModel()
        else { return nil }
        session.deleteScheduledMessage(id: payload.id)
        return ScheduledMessageDeletedEvent(scheduledMessage: scheduledMessage, createdAt: createdAt)
    }
}

/// Triggered when the server sends a scheduled message.
///
/// The sent message arrives through the regular new message event, in either order.
public final class ScheduledMessageSentEvent: Event {
    /// The scheduled message that was sent.
    public let scheduledMessage: ScheduledMessage

    /// The identifier of the message created when it was sent.
    public let messageId: MessageId

    /// A Boolean value indicating whether the server sent the message right away instead of scheduling it,
    /// because its date had passed when the request reached the server.
    ///
    /// The server sends no event then, so this one is created locally. The sent message has the identifier of
    /// the scheduled message.
    public let isSentNow: Bool

    /// The channel the message was sent to.
    public var cid: ChannelId { scheduledMessage.cid }

    /// The event timestamp.
    public let createdAt: Date

    init(scheduledMessage: ScheduledMessage, messageId: MessageId, sentNow: Bool = false, createdAt: Date) {
        self.scheduledMessage = scheduledMessage
        self.messageId = messageId
        isSentNow = sentNow
        self.createdAt = createdAt
    }
}

extension ScheduledMessageSentEventDTO: EventDTO {
    func toDomainEvent(session: any DatabaseSession) -> Event? {
        guard
            let payload = scheduledMessage,
            let scheduledMessage = try? session.saveScheduledMessage(payload: payload).asModel()
        else { return nil }
        session.deleteScheduledMessage(id: payload.id)
        return ScheduledMessageSentEvent(scheduledMessage: scheduledMessage, messageId: messageId, createdAt: createdAt)
    }
}

/// Triggered when the server could not send a scheduled message.
public final class ScheduledMessageFailedEvent: Event {
    /// The scheduled message that failed, with the reason in its `failure`.
    public let scheduledMessage: ScheduledMessage

    /// The channel the message was scheduled for.
    public var cid: ChannelId { scheduledMessage.cid }

    /// The event timestamp.
    public let createdAt: Date

    init(scheduledMessage: ScheduledMessage, createdAt: Date) {
        self.scheduledMessage = scheduledMessage
        self.createdAt = createdAt
    }
}

extension ScheduledMessageFailedEventDTO: EventDTO {
    func toDomainEvent(session: any DatabaseSession) -> Event? {
        guard
            let payload = scheduledMessage,
            let scheduledMessage = try? session.saveScheduledMessage(payload: payload).asModel()
        else { return nil }
        return ScheduledMessageFailedEvent(scheduledMessage: scheduledMessage, createdAt: createdAt)
    }
}

/// Triggered when sending a scheduled message right away fails.
///
/// A special event type which is only emitted by the SDK and never the backend, for
/// `ChatChannelController.sendScheduledMessageNow(id:completion:)` and the other calls that send a scheduled message now.
/// A failure without a connection is not reported, because the message is sent once connected. Failures the server
/// reports later, when it sends the message, are reported by `ScheduledMessageFailedEvent`.
public final class ScheduledMessageSendNowErrorEvent: Event {
    /// The scheduled message that failed to be sent right away, as it was before the request.
    public let scheduledMessage: ScheduledMessage

    /// Why sending failed. It is `ClientError.ScheduledMessageAlreadySent` or `ClientError.ScheduledMessageDoesNotExist`
    /// when the server already sent the message or no longer has it, which also removes it locally. Otherwise, it is the
    /// error of the request, and `ScheduledMessage.failure` of the stored message says why.
    public let error: Error

    /// The channel the message was scheduled for.
    public var cid: ChannelId { scheduledMessage.cid }

    /// The event timestamp.
    public let createdAt: Date

    init(scheduledMessage: ScheduledMessage, error: Error, createdAt: Date) {
        self.scheduledMessage = scheduledMessage
        self.error = error
        self.createdAt = createdAt
    }
}
