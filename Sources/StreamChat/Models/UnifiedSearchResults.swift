//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

import Foundation

/// The results of a unified search, with one section per searched entity.
///
/// A section is `nil` when its entity was not searched.
public struct UnifiedSearchResults: Sendable {
    /// The messages matching the search text.
    public let messages: UnifiedSearchSection<UnifiedSearchMessageResult>?

    /// The users matching the search text.
    public let users: UnifiedSearchSection<ChatUser>?

    /// The channels matching the search text.
    public let channels: UnifiedSearchSection<ChatChannel>?

    /// A warning about how the messages were searched, such as a limit on the searched channels.
    public let messagesWarning: UnifiedSearchMessagesWarning?

    /// Creates unified search results.
    public init(
        messages: UnifiedSearchSection<UnifiedSearchMessageResult>? = nil,
        users: UnifiedSearchSection<ChatUser>? = nil,
        channels: UnifiedSearchSection<ChatChannel>? = nil,
        messagesWarning: UnifiedSearchMessagesWarning? = nil
    ) {
        self.messages = messages
        self.users = users
        self.channels = channels
        self.messagesWarning = messagesWarning
    }
}

/// The results of one entity of a unified search.
public struct UnifiedSearchSection<Item: Sendable>: Sendable {
    /// The loaded results.
    public let items: [Item]

    /// The error of the last request for the first page of this section, if it failed.
    ///
    /// The other sections of the same search can still succeed.
    public let error: UnifiedSearchSectionError?

    /// Whether the server rejected the pagination cursor, so the first page was loaded instead
    /// and replaced the items which were loaded before.
    public let isCursorRejected: Bool

    /// Whether more results can be loaded.
    public let hasMoreItems: Bool

    let next: String?

    /// Creates a section of unified search results.
    public init(
        items: [Item] = [],
        hasMoreItems: Bool = false,
        error: UnifiedSearchSectionError? = nil,
        isCursorRejected: Bool = false
    ) {
        self.items = items
        next = nil
        self.hasMoreItems = hasMoreItems
        self.error = error
        self.isCursorRejected = isCursorRejected
    }

    init(
        items: [Item] = [],
        next: String?,
        error: UnifiedSearchSectionError? = nil,
        isCursorRejected: Bool = false
    ) {
        self.items = items
        self.next = next
        hasMoreItems = next != nil
        self.error = error
        self.isCursorRejected = isCursorRejected
    }
}

extension UnifiedSearchResults: Equatable {}

extension UnifiedSearchSection: Equatable where Item: Equatable {}

/// A message matching a unified search.
///
/// It is identified by the id of its message. Two results are equal when their messages,
/// channels and matched terms are equal.
public struct UnifiedSearchMessageResult: Identifiable, Hashable, Sendable {
    /// The matching message.
    public let message: ChatMessage

    /// The channel of the message.
    ///
    /// It has members only when the query sets ``UnifiedSearchQuery/includesMessageChannelMembers``.
    public let channel: ChatChannel?

    /// The terms from the message text that matched the search query.
    public let matchedTerms: [String]

    public var id: MessageId { message.id }

    /// Creates a message search result.
    public init(message: ChatMessage, channel: ChatChannel? = nil, matchedTerms: [String] = []) {
        self.message = message
        self.channel = channel
        self.matchedTerms = matchedTerms
    }
}

/// A warning about how the messages of a unified search were searched.
public struct UnifiedSearchMessagesWarning: Equatable, Sendable {
    /// The description of the warning.
    public let description: String

    /// The code of the warning.
    public let code: Int

    /// The number of channels that were searched.
    public let searchedChannelCount: Int?

    /// Creates a warning about a unified search of messages.
    public init(description: String, code: Int, searchedChannelCount: Int? = nil) {
        self.description = description
        self.code = code
        self.searchedChannelCount = searchedChannelCount
    }
}

/// The error of one section of a unified search.
public struct UnifiedSearchSectionError: Error, Equatable, Sendable {
    /// The reason a section of a unified search failed.
    public struct Code: RawRepresentable, Hashable, Sendable {
        public let rawValue: String

        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        /// The search took too long. It can be retried.
        public static let backendTimeout = Code(rawValue: "backend_timeout")
        /// The search is temporarily unavailable. It can be retried.
        public static let backendUnavailable = Code(rawValue: "backend_unavailable")
        /// The app does not support searching this entity.
        public static let unsupported = Code(rawValue: "unsupported")
        /// The search failed on the server.
        public static let internalError = Code(rawValue: "internal_error")
    }

    /// The reason the section failed.
    public let code: Code

    /// The description of the failure.
    public let message: String

    /// Whether requesting the section again can succeed.
    public var isRetryable: Bool {
        code == .backendTimeout || code == .backendUnavailable
    }

    public init(code: Code, message: String) {
        self.code = code
        self.message = message
    }
}

extension UnifiedSearchSectionError: LocalizedError {
    public var errorDescription: String? { message }
}
