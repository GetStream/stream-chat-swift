//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation
import StreamChat

/// A formatter that generates a name for the given channel.
public protocol ChannelNameFormatter {
    @MainActor func format(channel: ChatChannel, forCurrentUserId currentUserId: UserId?) -> String?

    /// Generates a name for the channel of a scheduled message.
    @MainActor func format(channel: ScheduledMessageChannel, forCurrentUserId currentUserId: UserId?) -> String?
}

extension ChannelNameFormatter {
    /// Names the channel of a scheduled message the same way `DefaultChatChannelNamer` names a channel.
    @MainActor public func format(channel: ScheduledMessageChannel, forCurrentUserId currentUserId: UserId?) -> String? {
        channel.defaultName(forCurrentUserId: currentUserId)
    }
}

/// The default channel name formatter.
open class DefaultChannelNameFormatter: ChannelNameFormatter {
    public init() {}

    /// Internal static property to add backwards compatibility to `Components.channelNamer`
    @MainActor static var channelNamer: (
        _ channel: ChatChannel,
        _ currentUserId: UserId?
    ) -> String? = DefaultChatChannelNamer()

    open func format(channel: ChatChannel, forCurrentUserId currentUserId: UserId?) -> String? {
        Self.channelNamer(channel, currentUserId)
    }

    open func format(channel: ScheduledMessageChannel, forCurrentUserId currentUserId: UserId?) -> String? {
        channel.defaultName(forCurrentUserId: currentUserId)
    }
}

private extension ScheduledMessageChannel {
    func defaultName(forCurrentUserId currentUserId: UserId?) -> String? {
        defaultChannelName(
            name: name,
            isDirectMessageChannel: isDirectMessageChannel,
            memberCount: memberCount,
            members: members,
            currentUserId: currentUserId
        )
    }
}
