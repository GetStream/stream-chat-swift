//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

// The results are not persisted locally, so they are only returned to the caller.
class UnifiedSearchRepository: @unchecked Sendable {
    private let apiClient: APIClient

    init(apiClient: APIClient) {
        self.apiClient = apiClient
    }

    func search(
        query: UnifiedSearchQuery,
        cursors: [UnifiedSearchEntity: String],
        currentUserId: UserId?,
        completion: @escaping @Sendable (Result<UnifiedSearchResults, Error>) -> Void
    ) {
        apiClient.request(endpoint: .unifiedSearch(query: query, cursors: cursors)) { result in
            completion(result.map { $0.asModel(currentUserId: currentUserId) })
        }
    }

    // Cancelling the calling task aborts the request and throws `CancellationError`.
    func search(
        query: UnifiedSearchQuery,
        cursors: [UnifiedSearchEntity: String],
        currentUserId: UserId?
    ) async throws -> UnifiedSearchResults {
        try await apiClient
            .cancellableRequest(endpoint: .unifiedSearch(query: query, cursors: cursors))
            .asModel(currentUserId: currentUserId)
    }
}
