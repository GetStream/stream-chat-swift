//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// Emitted to a user when their soft unread flag on a channel is cleared by their own activity (sending a message, reacting) or by a truncation. Carries the user's unread totals after the clear. It does not mean the channel was read.
final class NotificationSoftUnreadClearedEventDTO: Sendable, Event, Decodable {
    /// The CID of the channel whose soft unread flag was cleared
    let cid: ChannelId
    /// Date/time of creation
    let createdAt: Date
    /// The unread channel count per unread bucket, for apps with grouped unread counts
    let groupedUnreadChannels: [String: Int]?
    /// The total number of unread messages
    let totalUnreadCount: Int?
    /// The type of event: "notification.soft_unread_cleared" in this case
    let type: String
    /// The number of unread channels
    let unreadChannels: Int?
    /// The number of unread threads
    let unreadThreads: Int?
    let user: UserPayload?

    init(
        cid: ChannelId,
        createdAt: Date,
        groupedUnreadChannels: [String: Int]? = nil,
        totalUnreadCount: Int? = nil,
        type: String = "notification.soft_unread_cleared",
        unreadChannels: Int? = nil,
        unreadThreads: Int? = nil,
        user: UserPayload? = nil
    ) {
        self.cid = cid
        self.createdAt = createdAt
        self.groupedUnreadChannels = groupedUnreadChannels
        self.totalUnreadCount = totalUnreadCount
        self.type = type
        self.unreadChannels = unreadChannels
        self.unreadThreads = unreadThreads
        self.user = user
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.cid = try container.decode(ChannelId.self, forKey: .cid)
        self.createdAt = try container.decode(Date.self, forKey: .createdAt)
        self.groupedUnreadChannels = try container.decodeIfPresent(
            [String: Int].self,
            forKey: .groupedUnreadChannels
        )
        self.totalUnreadCount = try container.decodeIfPresent(Int.self, forKey: .totalUnreadCount)
        self.type = try container.decode(String.self, forKey: .type)
        self.unreadChannels = try container.decodeIfPresent(Int.self, forKey: .unreadChannels)
        self.unreadThreads = try container.decodeIfPresent(Int.self, forKey: .unreadThreads)
        self.user = try container.decodeIfPresent(UserPayload.self, forKey: .user)
    }
}
