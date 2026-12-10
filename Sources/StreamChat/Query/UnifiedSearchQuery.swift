//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// A kind of result the unified search returns.
public struct UnifiedSearchEntity: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(stringLiteral value: String) {
        self.init(rawValue: value)
    }
}

public extension UnifiedSearchEntity {
    /// Messages whose text matches the search text, in the channels the current user can read.
    static let messages: Self = "messages"
    /// Users whose name or username starts with the search text.
    static let users: Self = "users"
    /// Channels the current user is a member of whose name starts with the search text.
    static let channels: Self = "channels"

    /// All entities, in the order the results are returned.
    static let all: [UnifiedSearchEntity] = [.messages, .users, .channels]
}

/// A query for searching messages, users and channels with one request.
public struct UnifiedSearchQuery: Equatable, Sendable {
    /// The maximum length of the search text, counted in Unicode scalars after trimming whitespace.
    ///
    /// A character made of several scalars, such as most emoji, counts as more than one:
    /// compare it with `text.unicodeScalars.count`.
    public static let maximumTextLength = 80

    /// The maximum number of results per entity in one page.
    public static let maximumLimit = 30

    /// The search text. Whitespace around it is ignored.
    public var text: String

    /// The entities to search.
    public var entities: Set<UnifiedSearchEntity>

    /// The number of results per entity in one page, from 1 to ``maximumLimit``.
    ///
    /// Values outside the range are clamped. When `nil`, the server default of 10 is used.
    public var limit: Int?

    /// Whether channels also match by the name of their members, which finds channels without a name.
    public var matchesChannelMemberNames: Bool

    /// Whether the channel of each message result includes its first members.
    public var includesMessageChannelMembers: Bool

    public init(
        text: String,
        entities: Set<UnifiedSearchEntity> = Set(UnifiedSearchEntity.all),
        limit: Int? = nil,
        matchesChannelMemberNames: Bool = false,
        includesMessageChannelMembers: Bool = false
    ) {
        self.text = text
        self.entities = entities
        self.limit = limit
        self.matchesChannelMemberNames = matchesChannelMemberNames
        self.includesMessageChannelMembers = includesMessageChannelMembers
    }
}

extension UnifiedSearchQuery {
    var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var orderedEntities: [UnifiedSearchEntity] {
        let known = UnifiedSearchEntity.all.filter(entities.contains)
        let unknown = entities.subtracting(known).sorted { $0.rawValue < $1.rawValue }
        return known + unknown
    }
}
