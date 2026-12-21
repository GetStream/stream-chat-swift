//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation
@testable import StreamChat

public extension UnifiedSearchResults {
    /// Creates a new `UnifiedSearchResults` object from the provided data.
    static func mock(
        messages: UnifiedSearchSection<UnifiedSearchMessageResult>? = nil,
        users: UnifiedSearchSection<ChatUser>? = nil,
        channels: UnifiedSearchSection<ChatChannel>? = nil,
        messagesWarning: UnifiedSearchMessagesWarning? = nil
    ) -> Self {
        .init(messages: messages, users: users, channels: channels, messagesWarning: messagesWarning)
    }
}

public extension UnifiedSearchSection {
    /// Creates a new `UnifiedSearchSection` object from the provided data.
    static func mock(
        items: [Item] = [],
        hasMoreItems: Bool = false,
        error: UnifiedSearchSectionError? = nil,
        isCursorRejected: Bool = false
    ) -> Self {
        .init(
            items: items,
            next: hasMoreItems ? .unique : nil,
            error: error,
            isCursorRejected: isCursorRejected
        )
    }
}

public extension UnifiedSearchMessageResult {
    /// Creates a new `UnifiedSearchMessageResult` object from the provided data.
    static func mock(
        message: ChatMessage = .mock(),
        channel: ChatChannel? = nil
    ) -> Self {
        .init(message: message, channel: channel)
    }
}

public extension UnifiedSearchMessagesWarning {
    /// Creates a new `UnifiedSearchMessagesWarning` object from the provided data.
    static func mock(
        description: String = "Limited search to 500 accessible channels",
        code: Int = 1,
        searchedChannelCount: Int? = 500
    ) -> Self {
        .init(description: description, code: code, searchedChannelCount: searchedChannelCount)
    }
}
