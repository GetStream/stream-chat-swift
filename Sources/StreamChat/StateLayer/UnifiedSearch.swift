//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// An object which searches messages, users and channels with one request.
///
/// Text searches are debounced: 500ms for 1-2 characters, 300ms for 3 or more.
/// Calling ``search(text:)`` or ``search(query:)`` again cancels the previous search, including
/// its network request. The superseded call returns the current results rather than throwing,
/// so typing does not surface an error per keystroke.
///
/// Results are kept in ``UnifiedSearchState``, one section per entity. Each section is paginated
/// separately with ``loadMore(_:limit:)``. A section can fail on its own: it then has an
/// ``UnifiedSearchSection/error`` and can be requested again with ``reload(_:)``.
///
/// - Note: The results are not stored in the local database and are not updated by events.
/// - Note: For a delegate based alternative, please check ``ChatUnifiedSearchController``.
public class UnifiedSearch: @unchecked Sendable {
    @MainActor private var stateBuilder: StateBuilder<UnifiedSearchState>
    private let repository: UnifiedSearchRepository
    private let currentUserId: @Sendable () -> UserId?
    private let searchDebouncer: AsyncSearchDebouncer

    init(
        client: ChatClient,
        environment: Environment = .init(),
        debouncePolicy: SearchDebouncePolicy = .default
    ) {
        repository = environment.unifiedSearchRepositoryBuilder(client)
        currentUserId = { [weak client] in client?.currentUserId }
        searchDebouncer = AsyncSearchDebouncer(policy: debouncePolicy)
        stateBuilder = StateBuilder { UnifiedSearchState() }
    }

    // MARK: - Accessing the State

    /// An observable object representing the current state of the search.
    @MainActor public var state: UnifiedSearchState { stateBuilder.state }

    // MARK: - Search Results and Pagination

    /// Searches messages, users and channels for the specified text and updates ``UnifiedSearchState``.
    ///
    /// - Parameter text: The search text. An empty text clears the results.
    ///
    /// - Throws: An error while communicating with the Stream API, or if the text is longer than
    /// ``UnifiedSearchQuery/maximumTextLength``.
    /// - Returns: The results for the text. When a newer search supersedes this one, the current
    /// results of ``UnifiedSearchState`` are returned.
    @discardableResult public func search(text: String) async throws -> UnifiedSearchResults {
        try await search(query: UnifiedSearchQuery(text: text))
    }

    /// Searches with the specified query and updates ``UnifiedSearchState``.
    ///
    /// A section which fails does not throw: it is returned, and kept in the state, with no items
    /// and an ``UnifiedSearchSection/error``. This is also the case when all sections fail.
    ///
    /// If the request itself fails, the error is thrown, ``UnifiedSearchState/query`` points to
    /// the failing query and all sections of the state are `nil`.
    ///
    /// - Parameter query: The query describing the search text, the entities and the options.
    ///
    /// - Note: Searches are debounced on the length of the trimmed ``UnifiedSearchQuery/text``.
    /// An empty text clears the query and the results without a request.
    ///
    /// - Throws: An error while communicating with the Stream API. A text longer than
    /// ``UnifiedSearchQuery/maximumTextLength`` or a query without entities throws without a
    /// request and leaves the state unchanged.
    /// - Returns: The results for the query. When a newer search supersedes this one, the current
    /// results of ``UnifiedSearchState`` are returned.
    @discardableResult public func search(query: UnifiedSearchQuery) async throws -> UnifiedSearchResults {
        let trimmedText = query.trimmedText
        let textLength = trimmedText.count
        guard textLength > 0 else {
            await clearResults()
            return UnifiedSearchResults()
        }
        // The server counts Unicode scalars, so an emoji can count as more than one.
        // A rejected search still supersedes the pending one, which would otherwise land after the error.
        guard trimmedText.unicodeScalars.count <= UnifiedSearchQuery.maximumTextLength else {
            await cancelPendingSearch()
            throw ClientError.InvalidUnifiedSearchQuery(
                "The search text must be \(UnifiedSearchQuery.maximumTextLength) characters or fewer"
            )
        }
        guard !query.entities.isEmpty else {
            await cancelPendingSearch()
            throw ClientError.InvalidUnifiedSearchQuery("The search query must have at least one entity")
        }
        let results = try await searchDebouncer.schedule(queryLength: textLength) { [weak self] in
            guard let self else { throw ClientError("UnifiedSearch was deallocated") }
            return try await self.performSearch(query: query)
        }
        if let results {
            return results
        }
        return await state.results
    }

    /// Loads the next page of one entity for the current query and appends it to its section.
    ///
    /// If the server rejects the pagination cursor, the first page is loaded instead: it replaces
    /// the section and is marked with ``UnifiedSearchSection/isCursorRejected``. If loading fails,
    /// the section keeps its items and can load more again.
    ///
    /// - Parameters:
    ///   - entity: The entity to load more results for.
    ///   - limit: The number of results to load. When `nil`, the limit of the current query is used.
    ///
    /// - Throws: An error while communicating with the Stream API, or the
    /// ``UnifiedSearchSectionError`` of the section.
    /// - Returns: The loaded page, with a section only for the entity. The section is empty when
    /// there is nothing to load: the entity has no more results, is already loading more, or the
    /// current query has no results yet.
    @discardableResult public func loadMore(
        _ entity: UnifiedSearchEntity,
        limit: Int? = nil
    ) async throws -> UnifiedSearchResults {
        guard let load = await state.beginLoadingMore(entity) else {
            return .empty(for: entity)
        }
        let page: UnifiedSearchResults
        do {
            var pageQuery = load.query
            pageQuery.entities = [entity]
            pageQuery.limit = limit ?? load.query.limit
            page = try await loadPage(of: entity, query: pageQuery, cursor: load.cursor)
            if let error = page.error(for: entity) {
                throw error
            }
        } catch {
            await state.endLoadingMore(entity, token: load.token)
            throw error
        }
        guard await state.handleDidLoadMore(
            entity,
            token: load.token,
            generation: load.generation,
            cursor: load.cursor,
            page: page
        ) else {
            return .empty(for: entity)
        }
        return page
    }

    /// Requests the first page of one entity again for the current query and replaces its section.
    ///
    /// Use it to retry a section which failed. The other sections are not changed.
    ///
    /// - Parameter entity: The entity to reload.
    ///
    /// - Throws: An error while communicating with the Stream API. A section which fails again
    /// does not throw: it is returned, and kept in the state, with an ``UnifiedSearchSection/error``.
    /// - Returns: The loaded page, with a section only for the entity.
    @discardableResult public func reload(_ entity: UnifiedSearchEntity) async throws -> UnifiedSearchResults {
        guard let reload = await state.beginReload(entity) else {
            throw ClientError("Call search() before reloading a section")
        }
        var entityQuery = reload.query
        entityQuery.entities = [entity]
        let results = try await repository.search(
            query: entityQuery,
            cursors: [:],
            currentUserId: currentUserId()
        )
        await state.handleDidReload(entity, generation: reload.generation, token: reload.token, results: results)
        return results
    }

    /// Cancels any pending or in-flight search and clears the query and the results.
    public func clearResults() async {
        await searchDebouncer.cancel()
        await state.clear()
    }

    // MARK: - Private

    @MainActor private func cancelPendingSearch() async {
        // Restore the visible query before throwing, even if the cancelled request is still unwinding.
        let generation = state.searchGeneration
        await searchDebouncer.cancel()
        state.handleDidCancelQuery(generation)
    }

    private func performSearch(query: UnifiedSearchQuery) async throws -> UnifiedSearchResults {
        let generation = try await state.beginSearch(query)
        let results: UnifiedSearchResults
        do {
            results = try await repository.search(query: query, cursors: [:], currentUserId: currentUserId())
        } catch {
            // The failure of a superseded search is not reported and must not clear newer results.
            try await state.handleDidFailQuery(generation)
            throw error
        }
        try await state.handleDidFetchQuery(generation, results: results)
        return results
    }

    private func loadPage(
        of entity: UnifiedSearchEntity,
        query: UnifiedSearchQuery,
        cursor: String
    ) async throws -> UnifiedSearchResults {
        do {
            return try await repository.search(
                query: query,
                cursors: [entity: cursor],
                currentUserId: currentUserId()
            )
        } catch where error.isBackendErrorWith400StatusCode {
            // The server answers 400 when it accepts none of the cursors of a request, and a page
            // request has only one. The query was already accepted for the first page, so the
            // cursor is what it rejects. Without a restart, every later call would send it again.
            return try await repository
                .search(query: query, cursors: [:], currentUserId: currentUserId())
                .markingCursorRejected(for: entity)
        }
    }
}

extension ClientError {
    // Thrown before any request is made, so it is not a failure to fetch remote data.
    final class InvalidUnifiedSearchQuery: ClientError, @unchecked Sendable {}
}

extension UnifiedSearch {
    struct Environment {
        var unifiedSearchRepositoryBuilder: (
            _ client: ChatClient
        ) -> UnifiedSearchRepository = { $0.unifiedSearchRepository }
    }
}

private extension UnifiedSearchResults {
    static func empty(for entity: UnifiedSearchEntity) -> UnifiedSearchResults {
        UnifiedSearchResults(
            messages: entity == .messages ? UnifiedSearchSection() : nil,
            users: entity == .users ? UnifiedSearchSection() : nil,
            channels: entity == .channels ? UnifiedSearchSection() : nil
        )
    }

    func markingCursorRejected(for entity: UnifiedSearchEntity) -> UnifiedSearchResults {
        UnifiedSearchResults(
            messages: entity == .messages ? (messages ?? UnifiedSearchSection()).markingCursorRejected() : messages,
            users: entity == .users ? (users ?? UnifiedSearchSection()).markingCursorRejected() : users,
            channels: entity == .channels ? (channels ?? UnifiedSearchSection()).markingCursorRejected() : channels,
            messagesWarning: messagesWarning
        )
    }

    func error(for entity: UnifiedSearchEntity) -> UnifiedSearchSectionError? {
        switch entity {
        case .messages: messages?.error
        case .users: users?.error
        case .channels: channels?.error
        default: nil
        }
    }
}

private extension UnifiedSearchSection {
    func markingCursorRejected() -> UnifiedSearchSection<Item> {
        UnifiedSearchSection(items: items, next: next, error: error, isCursorRejected: true)
    }
}
