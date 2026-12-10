//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation
@testable import StreamChat

final class UnifiedSearchRepository_Mock: UnifiedSearchRepository, @unchecked Sendable {
    struct SearchCall {
        let query: UnifiedSearchQuery
        let cursors: [UnifiedSearchEntity: String]
        let currentUserId: UserId?
    }

    @Atomic var search_calls: [SearchCall] = []
    @Atomic var search_result: Result<UnifiedSearchResults, Error>?
    // When set, it answers the async `search` instead of `search_result`.
    @Atomic var search_handler: (@Sendable (SearchCall) async throws -> UnifiedSearchResults)?

    override init(apiClient: APIClient) {
        super.init(apiClient: apiClient)
    }

    init() {
        super.init(apiClient: APIClient_Spy())
    }

    override func search(
        query: UnifiedSearchQuery,
        cursors: [UnifiedSearchEntity: String],
        currentUserId: UserId?,
        completion: @escaping @Sendable (Result<UnifiedSearchResults, Error>) -> Void
    ) {
        _search_calls.mutate { $0.append(SearchCall(query: query, cursors: cursors, currentUserId: currentUserId)) }
        if let result = search_result {
            completion(result)
        }
    }

    override func search(
        query: UnifiedSearchQuery,
        cursors: [UnifiedSearchEntity: String],
        currentUserId: UserId?
    ) async throws -> UnifiedSearchResults {
        let call = SearchCall(query: query, cursors: cursors, currentUserId: currentUserId)
        _search_calls.mutate { $0.append(call) }
        if let search_handler {
            return try await search_handler(call)
        }
        guard let search_result else {
            throw TestError()
        }
        return try search_result.get()
    }
}
