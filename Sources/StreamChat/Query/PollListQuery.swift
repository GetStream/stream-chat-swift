//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

import Foundation

/// A namespace for the `FilterKey`s suitable to be used for `PollListQuery`.
public struct PollListFilterScope: FilterScope {}

extension VotingVisibility: FilterValue {}

extension VotingVisibility: CustomStringConvertible {
    public var description: String { rawValue }
}

/// Filter keys for the poll list.
extension FilterKey where Scope == PollListFilterScope {
    /// A filter key for matching the `allow_answers` value.
    /// Supported operators: `equal`
    public static var allowAnswers: FilterKey<Scope, Bool> { "allow_answers" }

    /// A filter key for matching the `allow_user_suggested_options` value.
    /// Supported operators: `equal`
    public static var allowUserSuggestedOptions: FilterKey<Scope, Bool> { "allow_user_suggested_options" }

    /// A filter key for matching the `created_at` value.
    /// Supported operators: `equal`, `greaterThan`, `lessThan`, `greaterOrEqual`, `lessOrEqual`
    public static var createdAt: FilterKey<Scope, Date> { "created_at" }

    /// A filter key for matching the id of the user who created the poll.
    /// Supported operators: `in`, `equal`
    public static var createdById: FilterKey<Scope, UserId> { "created_by_id" }

    /// A filter key for matching the `id` value.
    /// Supported operators: `in`, `equal`
    public static var id: FilterKey<Scope, String> { "id" }

    /// A filter key for matching the `is_closed` value.
    /// Supported operators: `equal`
    public static var isClosed: FilterKey<Scope, Bool> { "is_closed" }

    /// A filter key for matching the `max_votes_allowed` value.
    /// Supported operators: `equal`, `greaterThan`, `lessThan`, `greaterOrEqual`, `lessOrEqual`
    public static var maxVotesAllowed: FilterKey<Scope, Int> { "max_votes_allowed" }

    /// A filter key for matching the `name` value.
    /// Supported operators: `in`, `equal`
    public static var name: FilterKey<Scope, String> { "name" }

    /// A filter key for matching the `updated_at` value.
    /// Supported operators: `equal`, `greaterThan`, `lessThan`, `greaterOrEqual`, `lessOrEqual`
    public static var updatedAt: FilterKey<Scope, Date> { "updated_at" }

    /// A filter key for matching the `voting_visibility` value.
    /// Supported operators: `equal`
    public static var votingVisibility: FilterKey<Scope, VotingVisibility> { "voting_visibility" }
}

/// The type describing a value that can be used for sorting when querying polls.
public struct PollListSortingKey: RawRepresentable, Hashable, SortingKey {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }
}

/// The supported sorting keys for polls.
extension PollListSortingKey {
    /// Sorts polls by `created_at` field.
    public static let createdAt = Self(rawValue: "created_at")

    /// Sorts polls by `id` field.
    public static let id = Self(rawValue: "id")

    /// Sorts polls by `is_closed` field.
    public static let isClosed = Self(rawValue: "is_closed")

    /// Sorts polls by `name` field.
    public static let name = Self(rawValue: "name")

    /// Sorts polls by `updated_at` field.
    public static let updatedAt = Self(rawValue: "updated_at")
}

/// A query for fetching polls with ``PollListController`` or ``PollList``.
public struct PollListQuery: Sendable {
    /// A filter for the query (see `Filter`).
    public let filter: Filter<PollListFilterScope>?
    /// A sorting for the query (see `Sorting`). The server supports sorting by one key, optionally followed by `id`.
    public let sort: [Sorting<PollListSortingKey>]
    /// A pagination.
    public var pagination: Pagination

    /// Creates a poll list query.
    ///
    /// - Parameters:
    ///   - filter: A filter for the polls. All polls are matched if `nil` is passed.
    ///   - sort: A sorting list for the polls. The server supports sorting by one key, optionally followed by `id`.
    ///   - pageSize: The number of polls in a page.
    public init(
        filter: Filter<PollListFilterScope>? = nil,
        sort: [Sorting<PollListSortingKey>] = [],
        pageSize: Int = 25
    ) {
        self.filter = filter
        self.sort = sort
        pagination = Pagination(pageSize: pageSize)
    }
}

extension PollListQuery {
    var queryHash: String {
        [
            "polls",
            filter?.filterHash,
            sort.map(\.description).joined()
        ].compactMap { $0 }.joined(separator: "-")
    }

    func toRequest() -> QueryPollsRequest {
        QueryPollsRequest(
            filter: filter,
            limit: pagination.pageSize,
            next: pagination.cursor,
            sort: sort.isEmpty ? nil : sort.map { SortParamRequest(direction: $0.direction, field: $0.key.rawValue) }
        )
    }
}
