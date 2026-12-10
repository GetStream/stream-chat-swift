//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation
@testable import StreamChat

/// A `UnifiedSearch` which makes no requests: it records the calls and answers with the mocked results.
///
/// A call is answered by its handler when one is set, otherwise by its mocked result. The state is
/// then updated the way the real object does: a search replaces the sections (and clears them when
/// it fails), a loaded page is appended to the section of its entity, and a reload replaces it.
/// Without a handler or a mocked result, a call changes nothing and returns what the state holds.
///
/// A handler can suspend, which keeps the call in flight for as long as a test needs.
public class UnifiedSearch_Mock: UnifiedSearch, @unchecked Sendable {
    public static func mock(client: ChatClient? = nil) -> UnifiedSearch_Mock {
        .init(client: client ?? .mock(bundle: Bundle(for: Self.self)))
    }

    @Atomic public var searchQueries: [UnifiedSearchQuery] = []
    @Atomic public var loadMoreCalls: [(entity: UnifiedSearchEntity, limit: Int?)] = []
    @Atomic public var reloadEntities: [UnifiedSearchEntity] = []
    @Atomic public var clearResultsCallCount = 0

    @Atomic public var searchResult: Result<UnifiedSearchResults, Error>?
    @Atomic public var loadMoreResult: Result<UnifiedSearchResults, Error>?
    @Atomic public var reloadResult: Result<UnifiedSearchResults, Error>?

    @Atomic public var searchHandler: (@Sendable (UnifiedSearchQuery) async throws -> UnifiedSearchResults)?
    @Atomic public var loadMoreHandler: (@Sendable (UnifiedSearchEntity, Int?) async throws -> UnifiedSearchResults)?
    @Atomic public var reloadHandler: (@Sendable (UnifiedSearchEntity) async throws -> UnifiedSearchResults)?

    public var searchCallCount: Int { searchQueries.count }
    public var loadMoreEntities: [UnifiedSearchEntity] { loadMoreCalls.map(\.entity) }

    @MainActor public func setQuery(_ query: UnifiedSearchQuery?) {
        state.query = query
    }

    @MainActor public func setMessages(_ messages: UnifiedSearchSection<UnifiedSearchMessageResult>?) {
        state.messages = messages
    }

    @MainActor public func setUsers(_ users: UnifiedSearchSection<ChatUser>?) {
        state.users = users
    }

    @MainActor public func setChannels(_ channels: UnifiedSearchSection<ChatChannel>?) {
        state.channels = channels
    }

    @MainActor public func setMessagesWarning(_ warning: UnifiedSearchMessagesWarning?) {
        state.messagesWarning = warning
    }

    @MainActor public func setResults(_ results: UnifiedSearchResults) {
        state.messages = results.messages
        state.users = results.users
        state.channels = results.channels
        state.messagesWarning = results.messagesWarning
    }

    @discardableResult override public func search(query: UnifiedSearchQuery) async throws -> UnifiedSearchResults {
        _searchQueries.mutate { $0.append(query) }
        await setQuery(query)
        let results: UnifiedSearchResults
        do {
            if let searchHandler {
                results = try await searchHandler(query)
            } else if let searchResult {
                results = try searchResult.get()
            } else {
                return await state.results
            }
        } catch {
            await setResults(.mock())
            throw error
        }
        await setResults(results)
        return results
    }

    @discardableResult override public func loadMore(
        _ entity: UnifiedSearchEntity,
        limit: Int? = nil
    ) async throws -> UnifiedSearchResults {
        _loadMoreCalls.mutate { $0.append((entity, limit)) }
        let page: UnifiedSearchResults
        if let loadMoreHandler {
            page = try await loadMoreHandler(entity, limit)
        } else if let loadMoreResult {
            page = try loadMoreResult.get()
        } else {
            return await section(of: entity)
        }
        await append(page, to: entity)
        return page
    }

    @discardableResult override public func reload(_ entity: UnifiedSearchEntity) async throws -> UnifiedSearchResults {
        _reloadEntities.mutate { $0.append(entity) }
        let results: UnifiedSearchResults
        if let reloadHandler {
            results = try await reloadHandler(entity)
        } else if let reloadResult {
            results = try reloadResult.get()
        } else {
            return await section(of: entity)
        }
        await replace(entity, with: results)
        return results
    }

    override public func clearResults() async {
        _clearResultsCallCount.mutate { $0 += 1 }
        await setQuery(nil)
        await setResults(.mock())
    }

    @MainActor private func section(of entity: UnifiedSearchEntity) -> UnifiedSearchResults {
        .mock(
            messages: entity == .messages ? state.messages : nil,
            users: entity == .users ? state.users : nil,
            channels: entity == .channels ? state.channels : nil,
            messagesWarning: entity == .messages ? state.messagesWarning : nil
        )
    }

    @MainActor private func append(_ page: UnifiedSearchResults, to entity: UnifiedSearchEntity) {
        switch entity {
        case .messages:
            state.messages = state.messages?.appending(page.messages) ?? page.messages
            if let warning = page.messagesWarning {
                state.messagesWarning = warning
            }
        case .users:
            state.users = state.users?.appending(page.users) ?? page.users
        case .channels:
            state.channels = state.channels?.appending(page.channels) ?? page.channels
        default:
            break
        }
    }

    @MainActor private func replace(_ entity: UnifiedSearchEntity, with results: UnifiedSearchResults) {
        switch entity {
        case .messages:
            state.messages = results.messages
            state.messagesWarning = results.messagesWarning
        case .users:
            state.users = results.users
        case .channels:
            state.channels = results.channels
        default:
            break
        }
    }
}
