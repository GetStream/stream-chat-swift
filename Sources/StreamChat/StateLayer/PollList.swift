//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// An object which represents a list of ``Poll`` for the specified query.
///
/// Loaded polls update with local changes and with the events that the client receives for the channel of the poll. A poll
/// that starts or stops matching the filter is added or removed the next time the list is loaded with ``get()``.
///
/// - Note: The server does not return the votes of the current user separately for a list of polls, so ``Poll/ownVotes``
/// can be incomplete.
public final class PollList: Sendable {
    private let query: PollListQuery
    private let pollsRepository: PollsRepository
    @MainActor private var stateBuilder: StateBuilder<PollListState>

    init(query: PollListQuery, client: ChatClient, environment: Environment = .init()) {
        self.query = query
        pollsRepository = client.pollsRepository
        stateBuilder = StateBuilder {
            environment.stateBuilder(
                query,
                client.databaseContainer
            )
        }
    }

    // MARK: - Accessing the State

    /// An observable object representing the current state of the poll list.
    @MainActor public var state: PollListState { stateBuilder.state }

    /// Fetches the first page of polls from the server and replaces the polls in ``PollListState/polls``.
    ///
    /// - Throws: An error while communicating with the Stream API.
    public func get() async throws {
        try await loadPolls(cursor: nil, limit: query.pagination.pageSize)
    }

    // MARK: - Polls Pagination

    /// Loads more polls and updates ``PollListState/polls``.
    ///
    /// - Parameter limit: The limit for the page size. The default limit is the page size of the query.
    ///
    /// - Throws: An error while communicating with the Stream API.
    /// - Returns: An array of loaded polls, empty when all of them are already loaded.
    @discardableResult public func loadMorePolls(limit: Int? = nil) async throws -> [Poll] {
        let (cursor, hasLoadedAllPolls) = await MainActor.run { (state.nextCursor, state.hasLoadedAllPolls) }
        guard !hasLoadedAllPolls else { return [] }
        return try await loadPolls(cursor: cursor, limit: limit ?? query.pagination.pageSize)
    }

    // MARK: - Private

    @discardableResult private func loadPolls(cursor: String?, limit: Int) async throws -> [Poll] {
        var query = query
        query.pagination = Pagination(pageSize: limit, cursor: cursor)
        let response = try await pollsRepository.queryPolls(query)
        await state.setNextCursor(response.next)
        return response.polls
    }
}

extension PollList {
    struct Environment: Sendable {
        var stateBuilder: @Sendable @MainActor (
            _ query: PollListQuery,
            _ database: DatabaseContainer
        ) -> PollListState = { @MainActor in
            PollListState(query: $0, database: $1)
        }
    }
}
