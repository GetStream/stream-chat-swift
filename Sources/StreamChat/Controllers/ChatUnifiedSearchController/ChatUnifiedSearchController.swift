//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

public extension ChatClient {
    /// Creates a new `ChatUnifiedSearchController`.
    func unifiedSearchController() -> ChatUnifiedSearchController {
        .init(client: self)
    }
}

/// A controller which searches messages, users and channels with one request.
///
/// Text searches are debounced: 500ms for 1-2 characters, 300ms for 3 or more.
/// Calling ``search(text:completion:)`` or ``search(query:completion:)`` again cancels the previous
/// search, including its network request. The superseded search completes with the current results
/// rather than an error, so typing does not surface an error per keystroke.
///
/// Results are kept in ``results``, one section per entity. Each section is paginated separately
/// with ``loadMore(_:limit:completion:)``. A section can fail on its own: it then has an
/// ``UnifiedSearchSection/error`` and can be requested again with ``reload(_:completion:)``.
///
/// - Note: The results are not stored in the local database and are not updated by events.
/// - Note: For an async-await alternative, please check ``UnifiedSearch``.
public class ChatUnifiedSearchController: DataController, DelegateCallable, DataStoreProvider, @unchecked Sendable {
    /// The `ChatClient` instance this controller belongs to.
    public let client: ChatClient

    /// The last initiated search query.
    ///
    /// If the search fails, this property points to the failing query and all sections of
    /// ``results`` are `nil`.
    public private(set) var query: UnifiedSearchQuery?

    /// The results of the current query, one section per searched entity.
    public private(set) var results = UnifiedSearchResults()

    /// Set the delegate of `ChatUnifiedSearchController` to observe changes.
    public weak var delegate: ChatUnifiedSearchControllerDelegate? {
        get { multicastDelegate.mainDelegate }
        set { multicastDelegate.set(mainDelegate: newValue) }
    }

    var multicastDelegate: MulticastDelegate<ChatUnifiedSearchControllerDelegate> = .init() {
        didSet {
            stateMulticastDelegate.set(mainDelegate: multicastDelegate.mainDelegate)
            stateMulticastDelegate.set(additionalDelegates: multicastDelegate.additionalDelegates)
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

    private let unifiedSearch: UnifiedSearch
    @Atomic private var latestRequestId = UUID()
    @MainActor private var searchTask: Task<Void, Never>?
    @MainActor private var pendingReset: Task<Void, Never>?

    convenience init(
        client: ChatClient,
        debouncePolicy: SearchDebouncePolicy = .default
    ) {
        self.init(client: client, unifiedSearch: UnifiedSearch(client: client, debouncePolicy: debouncePolicy))
    }

    init(client: ChatClient, unifiedSearch: UnifiedSearch) {
        self.client = client
        self.unifiedSearch = unifiedSearch
        super.init()
    }

    deinit {
        searchTask?.cancel()
        let unifiedSearch = self.unifiedSearch
        Task { await unifiedSearch.clearResults() }
    }

    /// Searches messages, users and channels for the specified text and updates ``results``.
    ///
    /// - Parameters:
    ///   - text: The search text. An empty text clears the results.
    ///   - completion: Called with the results for the text, or an error while communicating with
    ///   the Stream API or if the text is longer than ``UnifiedSearchQuery/maximumTextLength``. When a
    ///   newer search supersedes this one, it is called with the current results.
    public func search(
        text: String,
        completion: (@MainActor (Result<UnifiedSearchResults, Error>) -> Void)? = nil
    ) {
        search(query: UnifiedSearchQuery(text: text), completion: completion)
    }

    /// Searches with the specified query and updates ``results``.
    ///
    /// A section which fails does not fail the search: it is returned, and kept in ``results``,
    /// with no items and an ``UnifiedSearchSection/error``. This is also the case when all sections fail.
    ///
    /// If the request itself fails, the controller's `state` is `remoteDataFetchFailed`, ``query``
    /// points to the failing query and all sections of ``results`` are `nil`.
    ///
    /// - Note: Searches are debounced on the length of the trimmed ``UnifiedSearchQuery/text``.
    /// An empty text clears the query and the results without a request.
    ///
    /// - Parameters:
    ///   - query: The query describing the search text, the entities and the options.
    ///   - completion: Called with the results for the query, or an error while communicating with
    ///   the Stream API. A text longer than ``UnifiedSearchQuery/maximumTextLength`` or a query
    ///   without entities fails without a request and leaves the results unchanged. When a newer
    ///   search supersedes this one, it is called with the current results.
    public func search(
        query: UnifiedSearchQuery,
        completion: (@MainActor (Result<UnifiedSearchResults, Error>) -> Void)? = nil
    ) {
        // Claim the request before hopping to the main actor, even for callers on other queues.
        let requestId = UUID()
        latestRequestId = requestId
        callback { [weak self] in
            guard let self else { return }
            guard latestRequestId == requestId else {
                completion?(.success(results))
                return
            }
            startSearch(query: query, requestId: requestId, completion: completion)
        }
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
    ///   - completion: Called with the loaded page, with a section only for the entity, or an error
    ///   while communicating with the Stream API or the ``UnifiedSearchSectionError`` of the section.
    ///   The section is empty when there is nothing to load: the entity has no more results, is
    ///   already loading more, or the current query has no results yet.
    public func loadMore(
        _ entity: UnifiedSearchEntity,
        limit: Int? = nil,
        completion: (@MainActor (Result<UnifiedSearchResults, Error>) -> Void)? = nil
    ) {
        perform(completion: completion) { unifiedSearch in
            try await unifiedSearch.loadMore(entity, limit: limit)
        }
    }

    /// Requests the first page of one entity again for the current query and replaces its section.
    ///
    /// Use it to retry a section which failed. The other sections are not changed.
    ///
    /// - Parameters:
    ///   - entity: The entity to reload.
    ///   - completion: Called with the loaded page, with a section only for the entity, or an error
    ///   while communicating with the Stream API. A section which fails again does not fail the
    ///   reload: it is returned, and kept in ``results``, with an ``UnifiedSearchSection/error``.
    public func reload(
        _ entity: UnifiedSearchEntity,
        completion: (@MainActor (Result<UnifiedSearchResults, Error>) -> Void)? = nil
    ) {
        perform(completion: completion) { unifiedSearch in
            try await unifiedSearch.reload(entity)
        }
    }

    /// Cancels any pending or in-flight search and clears the query and the results.
    @MainActor public func clearResults() {
        latestRequestId = UUID()
        clearResults(completion: nil)
    }

    // MARK: - Private

    private func perform(
        completion: (@MainActor (Result<UnifiedSearchResults, Error>) -> Void)?,
        operation: @escaping @Sendable (UnifiedSearch) async throws -> UnifiedSearchResults
    ) {
        let unifiedSearch = self.unifiedSearch
        Task { @MainActor [weak self] in
            do {
                let results = try await operation(unifiedSearch)
                self?.syncWithSearchState()
                self?.callback { completion?(.success(results)) }
            } catch {
                self?.syncWithSearchState()
                self?.callback { completion?(.failure(error)) }
            }
        }
    }

    @MainActor private func startSearch(
        query: UnifiedSearchQuery,
        requestId: UUID,
        completion: (@MainActor (Result<UnifiedSearchResults, Error>) -> Void)?
    ) {
        let text = query.trimmedText
        guard !text.isEmpty else {
            clearResults(completion: completion)
            return
        }

        searchTask?.cancel()
        let task = Task { [weak self, unifiedSearch, pendingReset] in
            await pendingReset?.value
            let result: Result<UnifiedSearchResults, Error>
            do {
                try Task.checkCancellation()
                result = .success(try await unifiedSearch.search(query: query))
            } catch {
                result = .failure(error)
            }
            guard let self else { return }
            guard latestRequestId == requestId else {
                completion?(.success(results))
                return
            }
            if let error = result.error {
                if !(error is ClientError.InvalidUnifiedSearchQuery) {
                    syncWithSearchState(fetchState: .remoteDataFetchFailed(ClientError(with: error)))
                }
            } else {
                syncWithSearchState(fetchState: .remoteDataFetched)
            }
            completion?(result)
        }
        searchTask = task
        // Clears and rejected queries cancel the debouncer unconditionally. Only these local
        // operations must finish before the next search starts, never an in-flight request.
        if query.entities.isEmpty || text.unicodeScalars.count > UnifiedSearchQuery.maximumTextLength {
            pendingReset = task
        }
    }

    @MainActor private func clearResults(completion: (@MainActor (Result<UnifiedSearchResults, Error>) -> Void)?) {
        searchTask?.cancel()
        pendingReset = Task { [weak self, unifiedSearch, pendingReset] in
            await pendingReset?.value
            await unifiedSearch.clearResults()
            guard let self else { return }
            completion?(.success(results))
        }
        update(query: nil, results: UnifiedSearchResults())
    }

    @MainActor private func syncWithSearchState(fetchState: State? = nil) {
        // A page or reload can finish between the synchronous clear and the state-layer clear.
        guard fetchState != nil || query != nil else { return }
        let searchState = unifiedSearch.state
        update(query: searchState.query, results: searchState.results, fetchState: fetchState)
    }

    @MainActor private func update(query: UnifiedSearchQuery?, results: UnifiedSearchResults, fetchState: State? = nil) {
        self.query = query
        let resultsChanged = self.results != results
        if resultsChanged { self.results = results }
        if let fetchState { state = fetchState }
        guard resultsChanged, self.query == query else { return }
        delegateCallback { [weak self] in
            guard let self else { return }
            $0.controller(self, didChangeResults: self.results)
        }
    }
}

/// `ChatUnifiedSearchController` uses this protocol to communicate changes to its delegate.
public protocol ChatUnifiedSearchControllerDelegate: DataControllerStateDelegate {
    /// The controller updated its results.
    func controller(
        _ controller: ChatUnifiedSearchController,
        didChangeResults results: UnifiedSearchResults
    )
}

public extension ChatUnifiedSearchControllerDelegate {
    func controller(
        _ controller: ChatUnifiedSearchController,
        didChangeResults results: UnifiedSearchResults
    ) {}
}
