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

/// A mark a user put on a message, such as ``MessageMarkType/played`` when they played its audio or video.
///
/// There is at most one mark per message, user and type, and a mark cannot be removed.
public struct MessageMark: Hashable, Sendable {
    /// The type of the mark.
    public let type: MessageMarkType
    /// The id of the marked message.
    public let messageId: MessageId
    /// The id of the user who marked the message.
    public let userId: UserId
    /// The date when the user marked the message.
    public let createdAt: Date
    /// The user who marked the message.
    ///
    /// Only the marks loaded with ``ChatMessageController/loadMarks(type:limit:next:completion:)`` or
    /// ``Chat/loadMarks(for:type:limit:next:)`` have it.
    public let user: ChatUser?

    public init(
        type: MessageMarkType,
        messageId: MessageId,
        userId: UserId,
        createdAt: Date,
        user: ChatUser? = nil
    ) {
        self.type = type
        self.messageId = messageId
        self.userId = userId
        self.createdAt = createdAt
        self.user = user
    }
}

/// A page of the marks other users put on a message, newest first.
public struct MessageMarkPage: Sendable {
    /// The marks of the page, newest first, with the users who made them.
    public let marks: [MessageMark]
    /// The cursor of the next page, or `nil` on the last page.
    public let next: String?

    public init(marks: [MessageMark], next: String?) {
        self.marks = marks
        self.next = next
    }
}

/// The marks of one type on a message authored by the current user.
public struct MessageMarkGroup: Hashable, Sendable {
    /// The number of users who marked the message.
    public let count: Int
    /// The marks of the latest users who marked the message, newest first.
    ///
    /// The server sends up to 100, so it can hold fewer marks than ``count``.
    public let latestMarks: [MessageMark]

    public init(count: Int, latestMarks: [MessageMark]) {
        self.count = count
        self.latestMarks = latestMarks
    }
}

extension MessageMarkGroup {
    static let latestMarksLimit = 100
}

extension MessageMarkResponse {
    func asModel() -> MessageMark {
        MessageMark(type: MessageMarkType(rawValue: type), messageId: messageId, userId: userId, createdAt: createdAt)
    }
}

extension QueryMessageMarksResponse {
    func asModel() -> MessageMarkPage {
        MessageMarkPage(
            marks: marks.map {
                MessageMark(
                    type: MessageMarkType(rawValue: $0.type),
                    messageId: $0.messageId,
                    userId: $0.userId,
                    createdAt: $0.createdAt,
                    user: $0.user.asModel()
                )
            },
            next: next
        )
    }
}

extension MarkGroupResponse {
    func asModel(type: MessageMarkType, messageId: MessageId) -> MessageMarkGroup {
        MessageMarkGroup(
            count: count,
            latestMarks: latestBy.map {
                MessageMark(type: type, messageId: messageId, userId: $0.userId, createdAt: $0.createdAt)
            }
        )
    }
}

extension OwnMarkResponse {
    func asModel(messageId: MessageId, userId: UserId) -> MessageMark {
        MessageMark(type: MessageMarkType(rawValue: type), messageId: messageId, userId: userId, createdAt: createdAt)
    }
}
