//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import CoreData
import Foundation

extension ChatClient {
    /// Creates and returns a `PollListController` for the specified query.
    ///
    /// - Parameter query: The query defining which polls to list and how they are sorted.
    public func pollListController(query: PollListQuery = .init()) -> PollListController {
        .init(query: query, client: self)
    }
}

/// `PollListController` uses this protocol to communicate changes to its delegate.
public protocol PollListControllerDelegate: DataControllerStateDelegate {
    /// The controller changed the list of observed polls.
    ///
    /// - Parameters:
    ///   - controller: The controller emitting the change callback.
    ///   - changes: The change to the list of polls.
    func controller(
        _ controller: PollListController,
        didChangePolls changes: [ListChange<Poll>]
    )
}

/// A controller which allows querying and filtering polls.
///
/// Loaded polls update with local changes and with the events that the client receives for the channel of the poll. A poll
/// that starts or stops matching the filter is added or removed the next time ``synchronize(_:)`` is called.
///
/// - Note: The server does not return the votes of the current user separately for a list of polls, so ``Poll/ownVotes``
/// can be incomplete.
public class PollListController: DataController, DelegateCallable, DataStoreProvider, @unchecked Sendable {
    /// The query specifying and filtering the list of polls.
    public let query: PollListQuery

    /// The `ChatClient` instance this controller belongs to.
    public let client: ChatClient

    /// The polls the controller represents.
    ///
    /// To observe changes of the polls, set your class as a delegate of this controller or use the provided
    /// `Combine` publishers.
    public var polls: [Poll] {
        startPollsObserverIfNeeded()
        return pollsObserver.items
    }

    /// A Boolean value that returns whether pagination is finished.
    public var hasLoadedAllPolls: Bool { paginationState.hasLoadedAllPolls }

    /// Set the delegate of `PollListController` to observe the changes in the system.
    public weak var delegate: PollListControllerDelegate? {
        get { multicastDelegate.mainDelegate }
        set { multicastDelegate.set(mainDelegate: newValue) }
    }

    var multicastDelegate: MulticastDelegate<PollListControllerDelegate> = .init() {
        didSet {
            stateMulticastDelegate.set(mainDelegate: multicastDelegate.mainDelegate)
            stateMulticastDelegate.set(additionalDelegates: multicastDelegate.additionalDelegates)
            startPollsObserverIfNeeded()
        }
    }

    var _basePublishers: Any?
    var basePublishers: BasePublishers {
        if let value = _basePublishers as? BasePublishers {
            return value
        }
        _basePublishers = BasePublishers(controller: self)
        return _basePublishers as? BasePublishers ?? .init(controller: self)
    }

    private let pollsObserver: BackgroundListDatabaseObserver<Poll, PollDTO>
    private let pollsRepository: PollsRepository
    // The values are read and written together, because a missing cursor means the first page until all the polls are loaded.
    @Atomic private var paginationState: (nextCursor: String?, hasLoadedAllPolls: Bool) = (nil, false)

    init(query: PollListQuery, client: ChatClient, environment: Environment = .init()) {
        self.client = client
        self.query = query
        pollsRepository = client.pollsRepository
        pollsObserver = environment.createPollListDatabaseObserver(
            client.databaseContainer,
            PollDTO.pollListFetchRequest(query: query),
            { try $0.asModel() }
        )
        super.init()
        pollsObserver.onDidChange = { [weak self] changes in
            self?.delegateCallback { [weak self] in
                guard let self else { return }
                $0.controller(self, didChangePolls: changes)
            }
        }
    }

    /// Fetches the first page of polls from the server and replaces the polls in ``polls``.
    ///
    /// - Parameter completion: Called when the polls are loaded, with an error if loading them failed.
    override public func synchronize(_ completion: (@MainActor (_ error: Error?) -> Void)? = nil) {
        startPollsObserverIfNeeded()

        Task {
            do {
                try await loadPolls(cursor: nil, limit: query.pagination.pageSize)
                state = .remoteDataFetched
                callback { completion?(nil) }
            } catch {
                state = .remoteDataFetchFailed(ClientError(with: error))
                callback { completion?(error) }
            }
        }
    }

    private func startPollsObserverIfNeeded() {
        guard state == .initialized else { return }
        do {
            try pollsObserver.startObserving()
            state = .localDataFetched
        } catch {
            state = .localDataFetchFailed(ClientError(with: error))
            log.error("Failed to perform fetch request with error: \(error). This is an internal error.")
        }
    }

    // MARK: - Actions

    /// Loads more polls.
    ///
    /// - Parameters:
    ///   - limit: The limit for the page size. The default limit is the page size of the query.
    ///   - completion: Called with the loaded polls, which are empty when all the polls are already loaded, or with an error.
    public func loadMorePolls(
        limit: Int? = nil,
        completion: (@MainActor (Result<[Poll], Error>) -> Void)? = nil
    ) {
        let (cursor, hasLoadedAllPolls) = paginationState
        guard !hasLoadedAllPolls else {
            callback { completion?(.success([])) }
            return
        }
        Task {
            do {
                let polls = try await loadPolls(cursor: cursor, limit: limit ?? query.pagination.pageSize)
                callback { completion?(.success(polls)) }
            } catch {
                callback { completion?(.failure(error)) }
            }
        }
    }

    @discardableResult private func loadPolls(cursor: String?, limit: Int) async throws -> [Poll] {
        var query = query
        query.pagination = Pagination(pageSize: limit, cursor: cursor)
        let response = try await pollsRepository.queryPolls(query)
        paginationState = (response.next, response.next == nil)
        return response.polls
    }
}

extension PollListController {
    struct Environment {
        var createPollListDatabaseObserver: (
            _ database: DatabaseContainer,
            _ fetchRequest: NSFetchRequest<PollDTO>,
            _ itemCreator: @escaping (PollDTO) throws -> Poll
        )
            -> BackgroundListDatabaseObserver<Poll, PollDTO> = {
                BackgroundListDatabaseObserver(
                    database: $0,
                    fetchRequest: $1,
                    itemCreator: $2,
                    itemReuseKeyPaths: (\Poll.id, \PollDTO.id)
                )
            }
    }
}
