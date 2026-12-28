//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// The unread information of a channel.
public final class UnreadChannel: Sendable, Decodable {
    /// The channel CID (type:id).
    public let channelId: ChannelId
    /// Whether the channel counts as unread for the user: it has messages newer than the user's last read, or the user marked it unread without a message (soft_unread). It is true for soft-unread channels even though unread_count is 0. Large channels have no unread_count and only report this.
    private let _hasUnread: Bool?
    public var hasUnread: Bool { _hasUnread ?? (unreadCount > 0 || softUnread) }
    /// The date which the current user last read the channel.
    public let lastRead: Date?
    /// True when the user marked the channel unread without a message. unread_count stays 0, and the channel adds 1 to total_unread_count; clients should key off has_unread and this field rather than unread_count > 0.
    private let _softUnread: Bool?
    public var softUnread: Bool { _softUnread ?? false }
    /// The number of unread messages inside the channel.
    public let unreadCount: Int

    init(
        channelId: ChannelId,
        hasUnread: Bool? = nil,
        lastRead: Date? = nil,
        softUnread: Bool? = nil,
        unreadCount: Int
    ) {
        self.channelId = channelId
        self._hasUnread = hasUnread
        self.lastRead = lastRead
        self._softUnread = softUnread
        self.unreadCount = unreadCount
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.channelId = try container.decode(ChannelId.self, forKey: .channelId)
        self._hasUnread = try container.decodeIfPresent(Bool.self, forKey: .hasUnread)
        self.lastRead = try container.decodeIfPresent(Date.self, forKey: .lastRead)
        self._softUnread = try container.decodeIfPresent(Bool.self, forKey: .softUnread)
        self.unreadCount = try container.decode(Int.self, forKey: .unreadCount)
    }
}
