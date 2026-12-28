//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

final class MarkUnreadRequest: Sendable, Encodable, JSONEncodable {
    /// ID of the message from where the channel is marked unread. Omit message_id, message_timestamp and thread_id to mark the whole channel soft unread: a dot without a counter
    let messageId: String?
    /// Timestamp of the message from where the channel is marked unread. Omit message_id, message_timestamp and thread_id to mark the whole channel soft unread
    let messageTimestamp: Date?
    /// Mark a thread unread. Specify at most one of thread_id, message_timestamp, or message_id; omit all three to mark the channel soft unread
    let threadId: String?

    init(messageId: String? = nil, messageTimestamp: Date? = nil, threadId: String? = nil) {
        self.messageId = messageId
        self.messageTimestamp = messageTimestamp
        self.threadId = threadId
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encodeIfPresent(messageId, forKey: .messageId)
        try container.encodeIfPresent(messageTimestamp, forKey: .messageTimestamp)
        try container.encodeIfPresent(threadId, forKey: .threadId)
    }
}

extension MarkUnreadRequest: Hashable {
    static func == (lhs: MarkUnreadRequest, rhs: MarkUnreadRequest) -> Bool {
        lhs.messageId == rhs.messageId &&
            lhs.messageTimestamp == rhs.messageTimestamp &&
            lhs.threadId == rhs.threadId
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(messageId)
        hasher.combine(messageTimestamp)
        hasher.combine(threadId)
    }
}
