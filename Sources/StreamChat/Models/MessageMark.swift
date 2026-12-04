//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// The type of a message mark, a fact that a user did something to a message once, such as playing it.
public struct MessageMarkType: RawRepresentable, Codable, Hashable, ExpressibleByStringLiteral, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(stringLiteral: String) {
        self.init(rawValue: stringLiteral)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(rawValue: try container.decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public extension MessageMarkType {
    /// A recipient played the message's audio, voice recording or video attachment.
    static let played: Self = "played"
}

/// The marks of one type on a message authored by the current user.
public struct MessageMarkGroup: Codable, Hashable, Sendable {
    /// The number of users who marked the message.
    public let count: Int
    /// The users who marked the message, newest first, at most 100.
    public let latestMarkers: [MessageMarker]

    public init(count: Int, latestMarkers: [MessageMarker]) {
        self.count = count
        self.latestMarkers = latestMarkers
    }
}

/// A user who marked a message, and when.
public struct MessageMarker: Codable, Hashable, Sendable {
    /// The id of the user who marked the message.
    public let userId: UserId
    /// The date when the user marked the message.
    public let createdAt: Date

    public init(userId: UserId, createdAt: Date) {
        self.userId = userId
        self.createdAt = createdAt
    }
}

/// A mark one user put on one message.
public struct MessageMark: Hashable, Sendable {
    /// The type of the mark.
    public let type: MessageMarkType
    /// The id of the marked message.
    public let messageId: MessageId
    /// The id of the user who marked the message.
    public let userId: UserId
    /// The date when the mark was written.
    public let createdAt: Date

    public init(type: MessageMarkType, messageId: MessageId, userId: UserId, createdAt: Date) {
        self.type = type
        self.messageId = messageId
        self.userId = userId
        self.createdAt = createdAt
    }
}

/// A mark one user put on one message, with that user.
public struct ChatMessageMark: Hashable, Sendable {
    /// The type of the mark.
    public let type: MessageMarkType
    /// The id of the marked message.
    public let messageId: MessageId
    /// The user who marked the message.
    public let user: ChatUser
    /// The date when the mark was written.
    public let createdAt: Date

    public init(type: MessageMarkType, messageId: MessageId, user: ChatUser, createdAt: Date) {
        self.type = type
        self.messageId = messageId
        self.user = user
        self.createdAt = createdAt
    }
}

/// One page of the marks on a message, newest first.
public struct MessageMarksPage: Sendable {
    /// The marks of this page, newest first.
    public let marks: [ChatMessageMark]
    /// The cursor of the next page, or `nil` on the last page.
    public let next: String?

    public init(marks: [ChatMessageMark], next: String?) {
        self.marks = marks
        self.next = next
    }
}

extension MessageMarkResponse {
    func asModel() -> MessageMark {
        MessageMark(type: MessageMarkType(rawValue: type), messageId: messageId, userId: userId, createdAt: createdAt)
    }
}

extension MarkGroupResponse {
    func asModel() -> MessageMarkGroup {
        MessageMarkGroup(
            count: count,
            latestMarkers: latestBy.map { MessageMarker(userId: $0.userId, createdAt: $0.createdAt) }
        )
    }
}

extension QueryMessageMarksResponse {
    func asModel() -> MessageMarksPage {
        MessageMarksPage(
            marks: marks.map {
                ChatMessageMark(
                    type: MessageMarkType(rawValue: $0.type),
                    messageId: $0.messageId,
                    user: $0.user.asModel(),
                    createdAt: $0.createdAt
                )
            },
            next: next
        )
    }
}
