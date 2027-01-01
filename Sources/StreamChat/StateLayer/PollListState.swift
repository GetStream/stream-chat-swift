//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

import Combine
import Foundation

/// Represents a list of polls matching to the specified query.
@MainActor public final class PollListState: ObservableObject {
    private let observer: Observer
    private(set) var nextCursor: String?

    init(query: PollListQuery, database: DatabaseContainer) {
        self.query = query
        observer = Observer(query: query, database: database)
        polls = observer.start(
            with: .init(pollsDidChange: { [weak self] in self?.polls = $0 })
        )
    }

    /// The query specifying and filtering the list of polls.
    public let query: PollListQuery

    /// An array of polls for the specified ``PollListQuery``.
    @Published public private(set) var polls: [Poll] = []

    /// A Boolean value that returns whether all the polls are loaded.
    @Published public private(set) var hasLoadedAllPolls = false

    func setNextCursor(_ cursor: String?) {
        nextCursor = cursor
        hasLoadedAllPolls = cursor == nil
    }
}
