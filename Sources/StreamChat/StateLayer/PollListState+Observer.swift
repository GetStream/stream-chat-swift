//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

extension PollListState {
    struct Observer {
        private let pollListObserver: StateLayerDatabaseObserver<ListResult, Poll, PollDTO>

        init(query: PollListQuery, database: DatabaseContainer) {
            pollListObserver = StateLayerDatabaseObserver(
                database: database,
                fetchRequest: PollDTO.pollListFetchRequest(query: query),
                itemCreator: { try $0.asModel() },
                itemReuseKeyPaths: (\Poll.id, \PollDTO.id)
            )
        }

        struct Handlers {
            let pollsDidChange: @Sendable @MainActor ([Poll]) async -> Void
        }

        func start(with handlers: Handlers) -> [Poll] {
            do {
                return try pollListObserver.startObserving(didChange: handlers.pollsDidChange)
            } catch {
                log.error("Failed to start the poll list observer with error \(error)")
                return []
            }
        }
    }
}
