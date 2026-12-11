//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

public extension ChatClient {
    /// Creates a new `UnifiedSearchController`.
    func unifiedSearchController() -> UnifiedSearchController {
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
public class UnifiedSearchController: DataController, DelegateCallable, DataStoreProvider, @unchecked Sendable {
    /// The `ChatClient` instance this controller belongs to.
    public let client: ChatClient

    /// The last initiated search query.
    ///
    /// If the search fails, this property points to the failing query and all sections of
    /// ``results`` are `nil`.
    public private(set) var query: UnifiedSearchQuery?

    /// The results of the current query, one section per searched entity.
    public private(set) var results = UnifiedSearchResults()

    /// Set the delegate of `UnifiedSearchController` to observe changes.
    public weak var delegate: UnifiedSearchControllerDelegate? {
        get { multicastDelegate.mainDelegate }
        set { multicastDelegate.set(mainDelegate: newValue) }
    }

    var multicastDelegate: MulticastDelegate<UnifiedSearchControllerDelegate> = .init() {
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
        let unifiedSearch = self.unifiedSearch
        Task { @MainActor [weak self] in
            do {
                let results = try await unifiedSearch.search(query: query)
                self?.syncWithSearchState(fetchError: nil)
                self?.callback { completion?(.success(results)) }
            } catch {
                if error is ClientError.InvalidUnifiedSearchQuery {
                    self?.syncWithSearchState()
                } else {
                    self?.syncWithSearchState(fetchError: error)
                }
                self?.callback { completion?(.failure(error)) }
            }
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
        let unifiedSearch = self.unifiedSearch
        Task { @MainActor [weak self] in
            do {
                let page = try await unifiedSearch.loadMore(entity, limit: limit)
                self?.syncWithSearchState()
                self?.callback { completion?(.success(page)) }
            } catch {
                self?.syncWithSearchState()
                self?.callback { completion?(.failure(error)) }
            }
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
        let unifiedSearch = self.unifiedSearch
        Task { @MainActor [weak self] in
            do {
                let results = try await unifiedSearch.reload(entity)
                self?.syncWithSearchState()
                self?.callback { completion?(.success(results)) }
            } catch {
                self?.syncWithSearchState()
                self?.callback { completion?(.failure(error)) }
            }
        }
    }

    /// Cancels any pending or in-flight search and clears the query and the results.
    @MainActor public func clearResults() {
        let previousResults = results
        query = nil
        results = UnifiedSearchResults()
        let unifiedSearch = self.unifiedSearch
        Task { @MainActor [weak self] in
            await unifiedSearch.clearResults()
            self?.syncWithSearchState()
        }
        guard previousResults != results else { return }
        delegateCallback { [weak self] in
            guard let self else { return }
            $0.controller(self, didChangeResults: self.results)
        }
    }

    // MARK: - Private

    // The state of `UnifiedSearch` decides which results are current, so that a superseded or
    // outdated request never replaces newer results.
    @MainActor private func syncWithSearchState(fetchError: Error?) {
        if let fetchError {
            state = .remoteDataFetchFailed(ClientError(with: fetchError))
        } else {
            state = .remoteDataFetched
        }
        syncWithSearchState()
    }

    @MainActor private func syncWithSearchState() {
        let searchState = unifiedSearch.state
        query = searchState.query
        let newResults = searchState.results
        guard newResults != results else { return }
        results = newResults
        delegateCallback { [weak self] in
            guard let self else { return }
            $0.controller(self, didChangeResults: self.results)
        }
    }
}

/// `UnifiedSearchController` uses this protocol to communicate changes to its delegate.
public protocol UnifiedSearchControllerDelegate: DataControllerStateDelegate {
    /// The controller updated its results.
    func controller(
        _ controller: UnifiedSearchController,
        didChangeResults results: UnifiedSearchResults
    )
}

public extension UnifiedSearchControllerDelegate {
    func controller(
        _ controller: UnifiedSearchController,
        didChangeResults results: UnifiedSearchResults
    ) {}
}
