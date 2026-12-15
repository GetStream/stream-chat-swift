//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Combine
@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class ChatUnifiedSearchController_Tests: XCTestCase {
    var client: ChatClient_Mock!
    var repository: UnifiedSearchRepository_Mock!
    var controller: ChatUnifiedSearchController!

    override func setUp() {
        super.setUp()
        client = ChatClient.mock
        client.currentUserId_mock = "luke"
        repository = client.mockUnifiedSearchRepository
        controller = ChatUnifiedSearchController(
            client: client,
            // Keep search synchronous in unit tests unless a test opts into debouncing.
            debouncePolicy: .constant(0)
        )
    }

    override func tearDown() {
        controller = nil
        repository = nil
        client?.cleanUp()
        client = nil
        super.tearDown()
    }

    // MARK: - search(text:)

    func test_searchText_whenRequestSucceeds_thenResultsQueryAndStateAreUpdated() throws {
        let warning = UnifiedSearchMessagesWarning.mock()
        repository.search_result = .success(
            .mock(
                messages: messages(["m1"], next: "m-cursor"),
                users: users(["u1", "u2"]),
                channels: channels(["c1"]),
                messagesWarning: warning
            )
        )

        let result = search(text: "han")

        let results = try result.get()
        XCTAssertEqual(["m1"], results.messages?.items.map(\.id))
        XCTAssertEqual(["u1", "u2"], results.users?.items.map(\.id))
        XCTAssertEqual(["messaging:c1"], results.channels?.items.map(\.id))
        XCTAssertEqual(results, controller.results)
        XCTAssertEqual(true, controller.results.messages?.hasMoreItems)
        XCTAssertEqual(warning, controller.results.messagesWarning)
        XCTAssertEqual(UnifiedSearchQuery(text: "han"), controller.query)
        XCTAssertEqual(.remoteDataFetched, controller.state)

        let call = try XCTUnwrap(repository.search_calls.first)
        XCTAssertEqual(1, repository.search_calls.count)
        XCTAssertEqual(UnifiedSearchQuery(text: "han"), call.query)
        XCTAssertEqual([:], call.cursors)
        XCTAssertEqual("luke", call.currentUserId)
    }

    func test_searchText_whenTextIsTooLong_thenItFailsWithoutRequest() {
        let text = String(repeating: "a", count: UnifiedSearchQuery.maximumTextLength + 1)

        let result = search(text: text)

        XCTAssertNotNil(result.error)
        XCTAssertEqual(0, repository.search_calls.count)
        XCTAssertNil(controller.query)
    }

    func test_searchText_whenTextIsTooLong_thenStateAndResultsAreUnchanged() {
        repository.search_result = .success(.mock(users: users(["u1"])))
        _ = search(text: "han")

        let result = search(text: String(repeating: "a", count: UnifiedSearchQuery.maximumTextLength + 1))

        XCTAssertNotNil(result.error)
        XCTAssertEqual(.remoteDataFetched, controller.state)
        XCTAssertEqual(UnifiedSearchQuery(text: "han"), controller.query)
        XCTAssertEqual(["u1"], controller.results.users?.items.map(\.id))
    }

    func test_searchQuery_whenEntitiesAreEmpty_thenStateIsUnchanged() {
        let result = search(query: UnifiedSearchQuery(text: "han", entities: []))

        XCTAssertNotNil(result.error)
        XCTAssertEqual(0, repository.search_calls.count)
        XCTAssertEqual(.initialized, controller.state)
    }

    // MARK: - search(query:)

    func test_searchQuery_forwardsTheQueryAndKeepsUnrequestedSectionsNil() {
        let query = UnifiedSearchQuery(text: "han", entities: [.users], limit: 5, matchesChannelMemberNames: true)
        repository.search_result = .success(.mock(users: users(["u1"])))

        _ = search(query: query)

        XCTAssertEqual(query, repository.search_calls.first?.query)
        XCTAssertEqual(query, controller.query)
        XCTAssertNil(controller.results.messages)
        XCTAssertEqual(["u1"], controller.results.users?.items.map(\.id))
        XCTAssertNil(controller.results.channels)
    }

    func test_searchQuery_whenSectionFails_thenItHasErrorAndStateIsFetched() {
        let error = UnifiedSearchSectionError(code: .backendTimeout, message: "users search timed out")
        repository.search_result = .success(
            .mock(messages: messages(["m1"]), users: UnifiedSearchSection(error: error))
        )

        let result = search(text: "han")

        XCTAssertNil(result.error)
        XCTAssertEqual(error, controller.results.users?.error)
        XCTAssertEqual(["m1"], controller.results.messages?.items.map(\.id))
        XCTAssertEqual(.remoteDataFetched, controller.state)
    }

    func test_searchQuery_whenRequestFails_thenErrorIsForwardedAndResultsAreCleared() {
        repository.search_result = .success(.mock(users: users(["u1"])))
        _ = search(text: "han")
        repository.search_result = .failure(TestError())

        let result = search(text: "leia")

        XCTAssertTrue(result.error is TestError)
        XCTAssertEqual(UnifiedSearchQuery(text: "leia"), controller.query)
        XCTAssertNil(controller.results.messages)
        XCTAssertNil(controller.results.users)
        XCTAssertNil(controller.results.channels)
        guard case .remoteDataFetchFailed = controller.state else {
            return XCTFail("Expected remoteDataFetchFailed, got \(controller.state)")
        }
    }

    func test_searchQuery_whenTextIsEmpty_thenResultsAreClearedWithoutRequest() {
        repository.search_result = .success(.mock(users: users(["u1"])))
        _ = search(text: "han")

        let result = search(text: "  ")

        XCTAssertEqual(UnifiedSearchResults(), result.value)
        XCTAssertEqual(1, repository.search_calls.count)
        XCTAssertNil(controller.query)
        XCTAssertEqual(UnifiedSearchResults(), controller.results)
    }

    func test_searchQuery_whenSuperseded_thenItCompletesWithCurrentResultsAndNewerResultsAreKept() {
        let gate = Gate()
        let firstStarted = expectation(description: "first search starts")
        repository.search_handler = { call in
            if call.query.text == "han" {
                firstStarted.fulfill()
                await gate.wait()
                return .mock(users: users(["stale"]))
            }
            return .mock(users: users(["fresh"]))
        }

        let firstCompleted = expectation(description: "first search completes")
        var firstResult: Result<UnifiedSearchResults, Error>?
        controller.search(text: "han") { result in
            firstResult = result
            firstCompleted.fulfill()
        }
        wait(for: [firstStarted], timeout: defaultTimeout)

        let secondResult = search(text: "leia")
        Task { await gate.open() }
        wait(for: [firstCompleted], timeout: defaultTimeout)

        XCTAssertEqual(["fresh"], secondResult.value?.users?.items.map(\.id))
        XCTAssertEqual(["fresh"], firstResult?.value?.users?.items.map(\.id))
        XCTAssertEqual(["fresh"], controller.results.users?.items.map(\.id))
        XCTAssertEqual(UnifiedSearchQuery(text: "leia"), controller.query)
    }

    @MainActor func test_search_whenOlderSearchFinishesAfterNewerFailure_thenFailureIsKept() {
        let delegate = ChatUnifiedSearchControllerDelegate_Mock()
        controller.delegate = delegate
        let gate = Gate()
        let started = expectation(description: "older request starts")
        let completed = expectation(description: "older request completes")
        repository.search_handler = { call in
            if call.query.text == "han" {
                started.fulfill()
                await gate.wait()
                return .mock(users: users(["stale"]))
            }
            throw TestError()
        }

        controller.search(text: "han") { result in
            XCTAssertEqual(UnifiedSearchResults(), result.value)
            completed.fulfill()
        }
        wait(for: [started], timeout: defaultTimeout)
        XCTAssertTrue(search(text: "leia").error is TestError)
        Task { await gate.open() }
        wait(for: [completed], timeout: defaultTimeout)

        XCTAssertEqual(UnifiedSearchQuery(text: "leia"), controller.query)
        XCTAssertEqual(UnifiedSearchResults(), controller.results)
        XCTAssertEqual([controller.state], delegate.states)
        guard case .remoteDataFetchFailed = controller.state else {
            return XCTFail("Expected remoteDataFetchFailed, got \(controller.state)")
        }
    }

    @MainActor func test_search_whenImmediatelyRepeated_thenOnlyLastCallCanPublish() {
        let delegate = ChatUnifiedSearchControllerDelegate_Mock()
        controller.delegate = delegate
        let completed = expectation(description: "superseded search completes")
        repository.search_result = .failure(TestError())

        controller.search(query: UnifiedSearchQuery(text: "han")) { [controller] result in
            XCTAssertEqual(result.value, controller?.results)
            completed.fulfill()
        }
        let result = search(text: "han")
        wait(for: [completed], timeout: defaultTimeout)

        XCTAssertTrue(result.error is TestError)
        XCTAssertEqual(1, repository.search_calls.count)
        XCTAssertEqual([controller.state], delegate.states)
    }

    @MainActor func test_search_whenImmediatelyClearedAndReplaced_thenOnlyLastSearchRuns() {
        let delegate = ChatUnifiedSearchControllerDelegate_Mock()
        controller.delegate = delegate
        let completed = expectation(description: "superseded search completes")
        let latest = UnifiedSearchQuery(text: "leia", entities: [.users])
        let fresh = UnifiedSearchResults.mock(users: users(["fresh"]))
        repository.search_result = .success(fresh)

        controller.search(text: "han") { [controller] result in
            XCTAssertEqual(result.value, controller?.results)
            completed.fulfill()
        }
        controller.clearResults()
        let result = search(query: latest)
        wait(for: [completed], timeout: defaultTimeout)

        XCTAssertEqual([latest], repository.search_calls.map(\.query))
        XCTAssertEqual(fresh, result.value)
        XCTAssertEqual(latest, controller.query)
        XCTAssertEqual(fresh, controller.results)
        XCTAssertEqual([.remoteDataFetched], delegate.states)
    }

    @MainActor func test_search_whenWhitespaceIsImmediatelyReplaced_thenClearPrecedesNewSearch() {
        repository.search_result = .success(.mock(users: users(["old"])))
        _ = search(text: "han")
        let cleared = expectation(description: "empty search completes")
        let fresh = UnifiedSearchResults.mock(users: users(["fresh"]))
        repository.search_result = .success(fresh)

        controller.search(query: UnifiedSearchQuery(text: " \n ")) { result in
            XCTAssertEqual(UnifiedSearchResults(), result.value)
            cleared.fulfill()
        }
        XCTAssertNil(controller.query)
        XCTAssertEqual(UnifiedSearchResults(), controller.results)
        let result = search(text: "leia")
        wait(for: [cleared], timeout: defaultTimeout)

        XCTAssertEqual(["han", "leia"], repository.search_calls.map(\.query.text))
        XCTAssertEqual(fresh, result.value)
        XCTAssertEqual(UnifiedSearchQuery(text: "leia"), controller.query)
        XCTAssertEqual(fresh, controller.results)
    }

    // MARK: - Delegate

    @MainActor func test_search_statePublisherSeesUpdatedQueryAndResultsOnSuccessAndFailure() {
        var queries: [UnifiedSearchQuery?] = []
        var results: [UnifiedSearchResults] = []
        let subscription = controller.statePublisher.dropFirst().sink { [controller] _ in
            guard let controller else { return }
            queries.append(controller.query)
            results.append(controller.results)
        }
        defer { subscription.cancel() }

        let first = UnifiedSearchResults.mock(users: users(["u1"]))
        repository.search_result = .success(first)
        _ = search(text: "han")
        repository.search_result = .failure(TestError())
        _ = search(text: "leia")

        XCTAssertEqual([UnifiedSearchQuery(text: "han"), UnifiedSearchQuery(text: "leia")], queries)
        XCTAssertEqual([first, UnifiedSearchResults()], results)
    }

    @MainActor func test_search_whenResultsChange_thenDelegateIsNotifiedOnce() {
        let delegate = ChatUnifiedSearchControllerDelegate_Mock()
        controller.delegate = delegate
        repository.search_result = .success(.mock(users: users(["u1"])))

        _ = search(text: "han")
        _ = search(text: "han")

        XCTAssertEqual(1, delegate.didChangeResults_calls.count)
        XCTAssertEqual(["u1"], delegate.didChangeResults_calls.last?.users?.items.map(\.id))
        XCTAssertEqual(.remoteDataFetched, delegate.states.last)
    }

    // MARK: - loadMore(_:limit:)

    func test_loadMore_requestsOnlyTheEntityWithItsCursorAndAppends() throws {
        repository.search_result = .success(
            .mock(messages: messages(["m1"]), users: users(["u1"], next: "u-cursor"))
        )
        _ = search(text: "han")
        repository.search_result = .success(.mock(users: users(["u2"])))

        let result = loadMore(.users, limit: 7)

        XCTAssertEqual(["u2"], try result.get().users?.items.map(\.id))
        let call = try XCTUnwrap(repository.search_calls.last)
        XCTAssertEqual([.users], call.query.entities)
        XCTAssertEqual(7, call.query.limit)
        XCTAssertEqual([.users: "u-cursor"], call.cursors)
        XCTAssertEqual(["u1", "u2"], controller.results.users?.items.map(\.id))
        XCTAssertEqual(false, controller.results.users?.hasMoreItems)
        XCTAssertEqual(["m1"], controller.results.messages?.items.map(\.id))
    }

    func test_loadMore_whenThereIsNothingToLoad_thenItCompletesWithAnEmptySectionWithoutRequest() throws {
        repository.search_result = .success(.mock(users: users(["u1"])))
        _ = search(text: "han")

        let result = loadMore(.users)

        let page = try result.get()
        XCTAssertEqual(true, page.users?.items.isEmpty)
        XCTAssertNil(page.messages)
        XCTAssertEqual(1, repository.search_calls.count)
    }

    func test_loadMore_whenRequestFails_thenErrorIsForwardedAndItemsAreKept() {
        repository.search_result = .success(.mock(users: users(["u1"], next: "u-cursor")))
        _ = search(text: "han")
        repository.search_result = .failure(TestError())

        let result = loadMore(.users)

        XCTAssertTrue(result.error is TestError)
        XCTAssertEqual(["u1"], controller.results.users?.items.map(\.id))
        XCTAssertEqual(true, controller.results.users?.hasMoreItems)
        XCTAssertEqual(.remoteDataFetched, controller.state)
    }

    // MARK: - reload(_:)

    func test_reload_whenSectionFailed_thenItIsReplacedAndOthersAreKept() throws {
        let error = UnifiedSearchSectionError(code: .backendTimeout, message: "users search timed out")
        repository.search_result = .success(
            .mock(messages: messages(["m1"]), users: UnifiedSearchSection(error: error))
        )
        _ = search(text: "han")
        repository.search_result = .success(.mock(users: users(["u1"])))

        let result = reload(.users)

        XCTAssertEqual(["u1"], try result.get().users?.items.map(\.id))
        XCTAssertEqual([.users], repository.search_calls.last?.query.entities)
        XCTAssertEqual(["u1"], controller.results.users?.items.map(\.id))
        XCTAssertNil(controller.results.users?.error)
        XCTAssertEqual(["m1"], controller.results.messages?.items.map(\.id))
    }

    func test_reload_whenThereIsNoSearch_thenItFailsWithoutRequest() {
        let result = reload(.users)

        XCTAssertNotNil(result.error)
        XCTAssertEqual(0, repository.search_calls.count)
    }

    // MARK: - clearResults()

    @MainActor func test_clearResults_clearsQueryAndResultsAndNotifiesDelegate() {
        let delegate = ChatUnifiedSearchControllerDelegate_Mock()
        controller.delegate = delegate
        repository.search_result = .success(.mock(users: users(["u1"])))
        _ = search(text: "han")

        controller.clearResults()

        XCTAssertNil(controller.query)
        XCTAssertEqual(UnifiedSearchResults(), controller.results)
        XCTAssertEqual(UnifiedSearchResults(), delegate.didChangeResults_calls.last)
        XCTAssertEqual(2, delegate.didChangeResults_calls.count)
    }

    @MainActor func test_clearResults_whenSearchIsInFlight_thenItsResultsAreDiscarded() {
        let gate = Gate()
        let started = expectation(description: "search starts")
        repository.search_handler = { _ in
            started.fulfill()
            await gate.wait()
            return .mock(users: users(["u1"]))
        }
        let completed = expectation(description: "search completes")
        var result: Result<UnifiedSearchResults, Error>?
        controller.search(text: "han") {
            result = $0
            completed.fulfill()
        }
        wait(for: [started], timeout: defaultTimeout)

        controller.clearResults()
        Task { await gate.open() }
        wait(for: [completed], timeout: defaultTimeout)

        XCTAssertEqual(UnifiedSearchResults(), result?.value)
        XCTAssertNil(controller.query)
        XCTAssertEqual(UnifiedSearchResults(), controller.results)
    }

    // MARK: - Private

    private func search(text: String) -> Result<UnifiedSearchResults, Error> {
        waitForResult { self.controller.search(text: text, completion: $0) }
    }

    private func search(query: UnifiedSearchQuery) -> Result<UnifiedSearchResults, Error> {
        waitForResult { self.controller.search(query: query, completion: $0) }
    }

    private func loadMore(_ entity: UnifiedSearchEntity, limit: Int? = nil) -> Result<UnifiedSearchResults, Error> {
        waitForResult { self.controller.loadMore(entity, limit: limit, completion: $0) }
    }

    private func reload(_ entity: UnifiedSearchEntity) -> Result<UnifiedSearchResults, Error> {
        waitForResult { self.controller.reload(entity, completion: $0) }
    }

    private func waitForResult(
        _ action: (@escaping @MainActor (Result<UnifiedSearchResults, Error>) -> Void) -> Void
    ) -> Result<UnifiedSearchResults, Error> {
        let completed = expectation(description: "completion is called")
        nonisolated(unsafe) var result: Result<UnifiedSearchResults, Error>?
        action {
            result = $0
            completed.fulfill()
        }
        wait(for: [completed], timeout: defaultTimeout)
        return result ?? .failure(TestError())
    }
}

@MainActor private final class ChatUnifiedSearchControllerDelegate_Mock: ChatUnifiedSearchControllerDelegate {
    var didChangeResults_calls: [UnifiedSearchResults] = []
    var states: [DataController.State] = []

    func controller(_ controller: ChatUnifiedSearchController, didChangeResults results: UnifiedSearchResults) {
        didChangeResults_calls.append(results)
    }

    func controller(_ controller: DataController, didChangeState state: DataController.State) {
        states.append(state)
    }
}

private func messages(_ ids: [MessageId], next: String? = nil) -> UnifiedSearchSection<UnifiedSearchMessageResult> {
    UnifiedSearchSection(items: ids.map { .mock(message: .mock(id: $0)) }, next: next)
}

private func users(_ ids: [UserId], next: String? = nil) -> UnifiedSearchSection<ChatUser> {
    UnifiedSearchSection(items: ids.map { .mock(id: $0) }, next: next)
}

private func channels(_ ids: [String], next: String? = nil) -> UnifiedSearchSection<ChatChannel> {
    UnifiedSearchSection(items: ids.map { .mock(cid: ChannelId(type: .messaging, id: $0)) }, next: next)
}
