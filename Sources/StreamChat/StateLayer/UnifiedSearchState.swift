//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Combine
import Foundation

/// Represents the results of a unified search of messages, users and channels.
///
/// The results are not observed: they reflect the server state at the time they were loaded.
@MainActor public final class UnifiedSearchState: ObservableObject {
    /// The last initiated search query.
    ///
    /// While its search is in flight, the sections still hold the results of the previous query.
    /// If the search is cancelled, the query for the visible results is restored.
    /// If the search fails, this property points to the failing query and all sections are `nil`.
    @Published public internal(set) var query: UnifiedSearchQuery?

    /// The messages matching the query, or `nil` if messages were not searched.
    ///
    /// A section which failed to load has no items and an ``UnifiedSearchSection/error``.
    @Published public internal(set) var messages: UnifiedSearchSection<UnifiedSearchMessageResult>?

    /// The users matching the query, or `nil` if users were not searched.
    ///
    /// A section which failed to load has no items and an ``UnifiedSearchSection/error``.
    @Published public internal(set) var users: UnifiedSearchSection<ChatUser>?

    /// The channels matching the query, or `nil` if channels were not searched.
    ///
    /// A section which failed to load has no items and an ``UnifiedSearchSection/error``.
    @Published public internal(set) var channels: UnifiedSearchSection<ChatChannel>?

    /// A warning about how the messages were searched, such as a limit on the searched channels.
    @Published public internal(set) var messagesWarning: UnifiedSearchMessagesWarning?

    var resultsQuery: UnifiedSearchQuery?
    private(set) var searchGeneration = UUID()
    private var resultsGeneration: UUID?
    // A token per page request. New results for the entity remove it, so a request still in
    // flight for the previous results neither blocks nor changes the new ones.
    private var loadingMoreTokens = [UnifiedSearchEntity: UUID]()
    private var reloadTokens = [UnifiedSearchEntity: UUID]()
}

extension UnifiedSearchState {
    var results: UnifiedSearchResults {
        UnifiedSearchResults(
            messages: messages,
            users: users,
            channels: channels,
            messagesWarning: messagesWarning
        )
    }

    // The cancellation check runs in the same main actor turn as the write: a search which was
    // superseded or cleared while hopping here must not publish its query.
    func beginSearch(_ query: UnifiedSearchQuery) throws -> UUID {
        try Task.checkCancellation()
        let generation = UUID()
        searchGeneration = generation
        self.query = query
        reloadTokens.removeAll()
        return generation
    }

    func clear() {
        searchGeneration = UUID()
        query = nil
        clearResults()
    }

    func nextCursor(for entity: UnifiedSearchEntity) -> String? {
        switch entity {
        case .messages: messages?.next
        case .users: users?.next
        case .channels: channels?.next
        default: nil
        }
    }

    func handleDidFetchQuery(_ generation: UUID, results: UnifiedSearchResults) throws {
        try checkCancellation(generation)
        guard searchGeneration == generation else { return }
        messages = results.messages
        users = results.users
        channels = results.channels
        messagesWarning = results.messagesWarning
        resultsGeneration = generation
        resultsQuery = query
        loadingMoreTokens.removeAll()
        reloadTokens.removeAll()
    }

    func handleDidFailQuery(_ generation: UUID) throws {
        try checkCancellation(generation)
        guard searchGeneration == generation else { return }
        clearResults()
        // A failed query remains available for reload if its replacement is cancelled.
        resultsGeneration = generation
        resultsQuery = query
    }

    func handleDidCancelQuery(_ generation: UUID) {
        guard searchGeneration == generation, resultsGeneration != generation, query != nil else { return }
        searchGeneration = resultsGeneration ?? UUID()
        query = resultsQuery
        reloadTokens.removeAll()
    }

    private func checkCancellation(_ generation: UUID) throws {
        guard Task.isCancelled else { return }
        handleDidCancelQuery(generation)
        throw CancellationError()
    }

    // Returns `nil` when the entity has no page to load or is already loading one.
    func beginLoadingMore(
        _ entity: UnifiedSearchEntity
    ) -> (query: UnifiedSearchQuery, generation: UUID, cursor: String, token: UUID)? {
        guard let query,
              resultsGeneration == searchGeneration,
              let cursor = nextCursor(for: entity),
              loadingMoreTokens[entity] == nil else {
            return nil
        }
        let token = UUID()
        loadingMoreTokens[entity] = token
        return (query, searchGeneration, cursor, token)
    }

    func endLoadingMore(_ entity: UnifiedSearchEntity, token: UUID) {
        guard loadingMoreTokens[entity] == token else { return }
        loadingMoreTokens[entity] = nil
    }

    // Ends the page request and merges its page in one step, so no other page request for the
    // entity can start in between with the same cursor.
    // Returns `false` when the page is outdated: the query changed, or the section was replaced.
    func handleDidLoadMore(
        _ entity: UnifiedSearchEntity,
        token: UUID,
        generation: UUID,
        cursor: String,
        page: UnifiedSearchResults
    ) -> Bool {
        guard loadingMoreTokens[entity] == token else { return false }
        loadingMoreTokens[entity] = nil
        guard searchGeneration == generation,
              resultsGeneration == generation,
              nextCursor(for: entity) == cursor else {
            return false
        }
        switch entity {
        case .messages:
            messages = messages?.appending(page.messages)
            if page.messagesWarning != nil || page.messages?.isCursorRejected == true {
                messagesWarning = page.messagesWarning
            }
        case .users:
            users = users?.appending(page.users)
        case .channels:
            channels = channels?.appending(page.channels)
        default:
            return false
        }
        return true
    }

    func beginReload(
        _ entity: UnifiedSearchEntity
    ) -> (query: UnifiedSearchQuery, generation: UUID, token: UUID)? {
        guard let query else { return nil }
        let token = UUID()
        reloadTokens[entity] = token
        return (query, searchGeneration, token)
    }

    func handleDidReload(
        _ entity: UnifiedSearchEntity,
        generation: UUID,
        token: UUID,
        results: UnifiedSearchResults
    ) {
        guard searchGeneration == generation, reloadTokens[entity] == token else { return }
        reloadTokens[entity] = nil
        if resultsGeneration != generation {
            // Reloads of the other entities are still in flight for the same search, so their tokens are kept.
            let pendingReloadTokens = reloadTokens
            clearResults()
            reloadTokens = pendingReloadTokens
            resultsGeneration = generation
            resultsQuery = query
        }
        loadingMoreTokens[entity] = nil
        switch entity {
        case .messages:
            messages = results.messages ?? UnifiedSearchSection()
            messagesWarning = results.messagesWarning
        case .users:
            users = results.users ?? UnifiedSearchSection()
        case .channels:
            channels = results.channels ?? UnifiedSearchSection()
        default:
            break
        }
    }

    private func clearResults() {
        messages = nil
        users = nil
        channels = nil
        messagesWarning = nil
        resultsGeneration = nil
        resultsQuery = nil
        loadingMoreTokens.removeAll()
        reloadTokens.removeAll()
    }
}

extension UnifiedSearchSection where Item: Identifiable {
    // A page loaded after its cursor was rejected is the first page, which replaces the loaded items.
    func appending(_ page: UnifiedSearchSection<Item>?) -> UnifiedSearchSection<Item> {
        guard let page else { return UnifiedSearchSection(items: items) }
        guard !page.isCursorRejected else { return page }
        let loadedIds = Set(items.map(\.id))
        var pageIds = Set<Item.ID>()
        let newItems = page.items.filter { !loadedIds.contains($0.id) && pageIds.insert($0.id).inserted }
        return UnifiedSearchSection(items: items + newItems, next: page.next, error: error)
    }
}
