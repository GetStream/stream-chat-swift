//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import StreamCore
import XCTest

final class UnifiedSearch_Tests: XCTestCase {
    var client: ChatClient_Mock!
    var repository: UnifiedSearchRepository_Mock!
    var search: UnifiedSearch!

    override func setUp() {
        super.setUp()
        client = ChatClient.mock
        client.currentUserId_mock = "luke"
        repository = client.mockUnifiedSearchRepository
        search = UnifiedSearch(
            client: client,
            // Keep search synchronous in unit tests unless a test opts into debouncing.
            debouncePolicy: .constant(0)
        )
    }

    override func tearDown() {
        search = nil
        repository = nil
        client?.cleanUp()
        client = nil
        super.tearDown()
    }

    // MARK: - search(text:)

    func test_searchText_whenRequestSucceeds_thenResultsAreReturnedAndStateUpdates() async throws {
        let warning = UnifiedSearchMessagesWarning.mock()
        repository.search_result = .success(
            .mock(
                messages: messages(["m1"], next: "m-cursor"),
                users: users(["u1", "u2"]),
                channels: channels(["c1"], next: "c-cursor"),
                messagesWarning: warning
            )
        )

        let results = try await search.search(text: "han")

        XCTAssertEqual(["m1"], results.messages?.items.map(\.id))
        XCTAssertEqual(["u1", "u2"], results.users?.items.map(\.id))
        XCTAssertEqual(["messaging:c1"], results.channels?.items.map(\.id))
        XCTAssertEqual(warning, results.messagesWarning)

        XCTAssertEqual(1, repository.search_calls.count)
        let call = try XCTUnwrap(repository.search_calls.first)
        XCTAssertEqual(UnifiedSearchQuery(text: "han"), call.query)
        XCTAssertEqual([:], call.cursors)
        XCTAssertEqual("luke", call.currentUserId)

        await MainActor.run {
            XCTAssertEqual(UnifiedSearchQuery(text: "han"), search.state.query)
            XCTAssertEqual(["m1"], search.state.messages?.items.map(\.id))
            XCTAssertEqual(true, search.state.messages?.hasMoreItems)
            XCTAssertEqual(["u1", "u2"], search.state.users?.items.map(\.id))
            XCTAssertEqual(false, search.state.users?.hasMoreItems)
            XCTAssertEqual(["messaging:c1"], search.state.channels?.items.map(\.id))
            XCTAssertEqual(warning, search.state.messagesWarning)
        }
        XCTAssertEqual(0, client.mockDatabaseContainer.writeSessionCounter)
    }

    // MARK: - search(query:)

    func test_searchQuery_whenEntityIsNotRequested_thenItsSectionIsNil() async throws {
        let query = UnifiedSearchQuery(text: "han", entities: [.users], limit: 5, matchesChannelMemberNames: true)
        repository.search_result = .success(.mock(users: users(["u1"])))

        try await search.search(query: query)

        XCTAssertEqual(query, repository.search_calls.first?.query)
        await MainActor.run {
            XCTAssertEqual(query, search.state.query)
            XCTAssertNil(search.state.messages)
            XCTAssertNotNil(search.state.users)
            XCTAssertNil(search.state.channels)
        }
    }

    func test_searchQuery_whenSectionFails_thenItHasErrorAndOthersSucceed() async throws {
        let error = UnifiedSearchSectionError(code: .backendTimeout, message: "users search timed out")
        repository.search_result = .success(
            .mock(messages: messages(["m1"]), users: UnifiedSearchSection(error: error), channels: channels(["c1"]))
        )

        let results = try await search.search(text: "han")

        XCTAssertEqual(error, results.users?.error)
        await MainActor.run {
            XCTAssertEqual(["m1"], search.state.messages?.items.map(\.id))
            XCTAssertEqual(true, search.state.users?.items.isEmpty)
            XCTAssertEqual(error, search.state.users?.error)
            XCTAssertEqual(["messaging:c1"], search.state.channels?.items.map(\.id))
        }
    }

    func test_searchQuery_whenTextIsEmptyOrWhitespace_thenResultsAreClearedWithoutRequest() async throws {
        repository.search_result = .success(.mock(users: users(["u1"])))
        try await search.search(text: "han")

        let results = try await search.search(text: "  \n ")

        XCTAssertNil(results.messages)
        XCTAssertNil(results.users)
        XCTAssertNil(results.channels)
        XCTAssertEqual(1, repository.search_calls.count)
        await MainActor.run {
            XCTAssertNil(search.state.query)
            XCTAssertNil(search.state.messages)
            XCTAssertNil(search.state.users)
            XCTAssertNil(search.state.channels)
            XCTAssertNil(search.state.messagesWarning)
        }
    }

    func test_searchQuery_whenTextIsTooLong_thenItThrowsWithoutRequest() async throws {
        repository.search_result = .success(.mock(users: users(["u1"])))
        try await search.search(text: "han")

        await XCTAssertAsyncFailure(
            try await search.search(text: String(repeating: "a", count: 81))
        ) { $0 is ClientError }

        XCTAssertEqual(1, repository.search_calls.count)
        await MainActor.run {
            XCTAssertEqual(UnifiedSearchQuery(text: "han"), search.state.query)
            XCTAssertEqual(["u1"], search.state.users?.items.map(\.id))
        }
    }

    func test_searchQuery_whenTextIsTooLong_thenThePendingSearchIsCancelled() async throws {
        let gate = Gate()
        repository.search_handler = { call in
            if call.query.text == "han", call.cursors.isEmpty {
                await gate.wait()
                return .mock(users: users(["stale"]))
            }
            return call.cursors.isEmpty
                ? .mock(users: users(["u1"], next: "u-cursor"))
                : .mock(users: users(["u2"]))
        }
        try await search.search(text: "luke")

        let pending = Task { [search] in try await search!.search(text: "han") }
        try await waitForSearchCalls(2)
        await XCTAssertAsyncFailure(
            try await search.search(text: String(repeating: "a", count: 81))
        ) { $0 is ClientError }
        await MainActor.run {
            XCTAssertEqual("luke", search.state.query?.text)
        }
        let page = try await search.loadMore(.users)
        await gate.open()
        let superseded = try await pending.value

        XCTAssertEqual(["u2"], page.users?.items.map(\.id))
        XCTAssertEqual(["u1", "u2"], superseded.users?.items.map(\.id))
        await MainActor.run {
            XCTAssertEqual("luke", search.state.query?.text)
            XCTAssertEqual(["u1", "u2"], search.state.users?.items.map(\.id))
        }
    }

    func test_searchQuery_whenTextHasTooManyUnicodeScalars_thenItThrowsWithoutRequest() async throws {
        let text = String(repeating: "🇵🇹", count: 41)
        XCTAssertEqual(41, text.count)

        await XCTAssertAsyncFailure(try await search.search(text: text)) { $0 is ClientError }

        XCTAssertTrue(repository.search_calls.isEmpty)
    }

    func test_searchQuery_whenTrimmedTextHasMaximumLength_thenRequestIsMade() async throws {
        repository.search_result = .success(.mock())
        let text = " " + String(repeating: "a", count: 80) + " "

        try await search.search(text: text)

        XCTAssertEqual(1, repository.search_calls.count)
    }

    func test_searchQuery_whenEntitiesAreEmpty_thenItThrowsWithoutRequest() async throws {
        await XCTAssertAsyncFailure(
            try await search.search(query: UnifiedSearchQuery(text: "han", entities: []))
        ) { $0 is ClientError }

        XCTAssertTrue(repository.search_calls.isEmpty)
    }

    func test_searchQuery_whenRequestFails_thenErrorIsThrownAndPreviousResultsAreCleared() async throws {
        repository.search_result = .success(
            .mock(messages: messages(["m1"]), users: users(["u1"]), messagesWarning: .mock())
        )
        try await search.search(text: "han")

        let error = TestError()
        repository.search_result = .failure(error)
        await XCTAssertAsyncFailure(try await search.search(text: "leia"), error)

        await MainActor.run {
            XCTAssertEqual(UnifiedSearchQuery(text: "leia"), search.state.query)
            XCTAssertNil(search.state.messages)
            XCTAssertNil(search.state.users)
            XCTAssertNil(search.state.channels)
            XCTAssertNil(search.state.messagesWarning)
        }
        let page = try await search.loadMore(.users)
        XCTAssertEqual(true, page.users?.items.isEmpty)
        XCTAssertEqual(2, repository.search_calls.count)
    }

    func test_searchQuery_whenSuperseded_thenStaleResultsAreDiscarded() async throws {
        let requestIsCancelled = expectation(description: "The superseded request is cancelled")
        repository.search_handler = { call in
            if call.query.text == "han" {
                try await withTaskCancellationHandler {
                    try await Task.sleep(nanoseconds: 30_000_000_000)
                } onCancel: {
                    requestIsCancelled.fulfill()
                }
                return .mock(users: users(["stale"]))
            }
            return .mock(users: users(["fresh"]))
        }

        let first = Task { [search] in try await search!.search(text: "han") }
        try await waitForSearchCalls(1)
        let second = try await search.search(text: "leia")
        let superseded = try await first.value

        await fulfillment(of: [requestIsCancelled], timeout: defaultTimeout)
        XCTAssertEqual(["fresh"], second.users?.items.map(\.id))
        // It returns as soon as it is cancelled, which can be before the newer results are stored.
        XCTAssertNotEqual(["stale"], superseded.users?.items.map(\.id))
        await MainActor.run {
            XCTAssertEqual(UnifiedSearchQuery(text: "leia"), search.state.query)
            XCTAssertEqual(["fresh"], search.state.users?.items.map(\.id))
        }
    }

    func test_searchQuery_whenSupersededRequestStillCompletes_thenItsResultsAreDiscarded() async throws {
        let gate = Gate()
        repository.search_handler = { call in
            if call.query.text == "han" {
                await gate.wait()
                return .mock(users: users(["stale"]))
            }
            return .mock(users: users(["fresh"]))
        }

        let first = Task { [search] in try await search!.search(text: "han") }
        try await waitForSearchCalls(1)
        try await search.search(text: "leia")
        await gate.open()
        let superseded = try await first.value

        XCTAssertEqual(["fresh"], superseded.users?.items.map(\.id))
        await MainActor.run {
            XCTAssertEqual(UnifiedSearchQuery(text: "leia"), search.state.query)
            XCTAssertEqual(["fresh"], search.state.users?.items.map(\.id))
        }
    }

    func test_searchQuery_whenSupersededRequestFails_thenStateIsNotCleared() async throws {
        let gate = Gate()
        repository.search_handler = { call in
            if call.query.text == "han" {
                await gate.wait()
                throw TestError()
            }
            return .mock(users: users(["fresh"]))
        }

        let first = Task { [search] in try await search!.search(text: "han") }
        try await waitForSearchCalls(1)
        try await search.search(text: "leia")
        await gate.open()
        _ = try await first.value

        await MainActor.run {
            XCTAssertEqual(["fresh"], search.state.users?.items.map(\.id))
        }
    }

    func test_searchQuery_whenDebounced_thenOnlyTheLastQueryIsRequested() async throws {
        search = UnifiedSearch(client: client, debouncePolicy: .constant(0.3))
        repository.search_result = .success(.mock(users: users(["u1"])))

        // The tasks reach the debouncer in any order: whichever is last wins.
        let tasks = ["h", "ha", "han"].map { text in
            Task { [search] in try await search!.search(text: text) }
        }
        for task in tasks {
            _ = try await task.value
        }

        XCTAssertEqual(1, repository.search_calls.count)
        let requestedText = repository.search_calls.first?.query.text
        await MainActor.run {
            XCTAssertEqual(requestedText, search.state.query?.text)
            XCTAssertEqual(["u1"], search.state.users?.items.map(\.id))
        }
    }

    func test_searchQuery_whenResultsAreClearedMeanwhile_thenItsResultsAreDiscarded() async throws {
        let gate = Gate()
        repository.search_handler = { _ in
            await gate.wait()
            return .mock(users: users(["stale"]))
        }

        let first = Task { [search] in try await search!.search(text: "han") }
        try await waitForSearchCalls(1)
        await search.clearResults()
        await gate.open()
        let results = try await first.value

        XCTAssertNil(results.users)
        await MainActor.run {
            XCTAssertNil(search.state.query)
            XCTAssertNil(search.state.users)
        }
    }

    func test_searchQuery_whenCallerTaskIsCancelled_thenItThrowsCancellationError() async throws {
        repository.search_handler = { _ in
            try await Task.sleep(nanoseconds: 30_000_000_000)
            return .mock(users: users(["stale"]))
        }

        let task = Task { [search] in try await search!.search(text: "han") }
        try await waitForSearchCalls(1)
        task.cancel()

        await XCTAssertAsyncFailure(try await task.value) { $0 is CancellationError }
        await MainActor.run {
            XCTAssertNil(search.state.query)
            XCTAssertNil(search.state.users)
        }
    }

    func test_searchQuery_whenCallerCancelsReplacement_thenPreviousResultsCanLoadMore() async throws {
        let query = UnifiedSearchQuery(text: "luke", entities: [.users], limit: 1)
        repository.search_result = .success(.mock(users: users(["u1"], next: "u-cursor")))
        try await search.search(query: query)

        let gate = Gate()
        repository.search_handler = { _ in
            await gate.wait()
            return .mock(users: users(["stale"]))
        }
        let task = Task { [search] in try await search!.search(text: "han") }
        try await waitForSearchCalls(2)
        task.cancel()
        await gate.open()
        await XCTAssertAsyncFailure(try await task.value) { $0 is CancellationError }

        repository.search_handler = nil
        repository.search_result = .success(.mock(users: users(["u2"])))
        let page = try await search.loadMore(.users)

        XCTAssertEqual(query, repository.search_calls.last?.query)
        XCTAssertEqual([.users: "u-cursor"], repository.search_calls.last?.cursors)
        XCTAssertEqual(["u2"], page.users?.items.map(\.id))
        await MainActor.run {
            XCTAssertEqual(query, search.state.query)
            XCTAssertEqual(["u1", "u2"], search.state.users?.items.map(\.id))
        }
    }

    func test_searchQuery_whenReplacementIsRejectedAfterFailure_thenFailedQueryCanReload() async throws {
        repository.search_result = .failure(TestError())
        _ = try? await search.search(text: "luke")

        await XCTAssertAsyncFailure(
            try await search.search(query: UnifiedSearchQuery(text: "han", entities: []))
        ) { $0 is ClientError }

        repository.search_result = .success(.mock(users: users(["u1"])))
        try await search.reload(.users)
        XCTAssertEqual("luke", repository.search_calls.last?.query.text)
    }

    // MARK: - loadMore

    func test_loadMore_requestsOnlyTheEntityWithItsCursorAndAppends() async throws {
        let query = UnifiedSearchQuery(text: "han", limit: 2, includesMessageChannelMembers: true)
        repository.search_result = .success(
            .mock(
                messages: messages(["m1", "m2"], next: "m-cursor"),
                users: users(["u1", "u2"], next: "u-cursor"),
                channels: channels(["c1", "c2"], next: "c-cursor")
            )
        )
        try await search.search(query: query)

        repository.search_result = .success(.mock(users: users(["u2", "u3", "u3"], next: "u-cursor-2")))
        let page = try await search.loadMore(.users)

        XCTAssertEqual(["u2", "u3", "u3"], page.users?.items.map(\.id))
        XCTAssertNil(page.messages)
        let call = try XCTUnwrap(repository.search_calls.last)
        var expectedQuery = query
        expectedQuery.entities = [.users]
        XCTAssertEqual(expectedQuery, call.query)
        XCTAssertEqual([.users: "u-cursor"], call.cursors)

        await MainActor.run {
            XCTAssertEqual(query, search.state.query)
            XCTAssertEqual(["u1", "u2", "u3"], search.state.users?.items.map(\.id))
            XCTAssertEqual("u-cursor-2", search.state.users?.next)
            XCTAssertEqual(["m1", "m2"], search.state.messages?.items.map(\.id))
            XCTAssertEqual("m-cursor", search.state.messages?.next)
            XCTAssertEqual(["messaging:c1", "messaging:c2"], search.state.channels?.items.map(\.id))
        }
    }

    func test_loadMore_whenLastPage_thenSectionHasNoMoreItems() async throws {
        repository.search_result = .success(.mock(messages: messages(["m1"], next: "m-cursor")))
        try await search.search(text: "han")

        repository.search_result = .success(.mock(messages: messages(["m2"])))
        try await search.loadMore(.messages, limit: 7)

        XCTAssertEqual(7, repository.search_calls.last?.query.limit)
        await MainActor.run {
            XCTAssertEqual(["m1", "m2"], search.state.messages?.items.map(\.id))
            XCTAssertEqual(false, search.state.messages?.hasMoreItems)
        }
        let page = try await search.loadMore(.messages)
        XCTAssertEqual(true, page.messages?.items.isEmpty)
        XCTAssertEqual(2, repository.search_calls.count)
    }

    func test_loadMore_whenCursorIsRejected_thenFirstPageIsLoadedAndReplacesTheSection() async throws {
        let query = UnifiedSearchQuery(text: "han", limit: 2)
        repository.search_result = .success(
            .mock(
                messages: messages(["m1", "m2"], next: "m-cursor"),
                channels: channels(["c1"]),
                messagesWarning: .mock(searchedChannelCount: 500)
            )
        )
        try await search.search(query: query)

        // The response of the live API to a page request whose cursor it does not accept.
        let rejection = ClientError(
            with: APIError(
                code: 4,
                message: "SearchAll failed with error: \"no valid pagination cursors\"",
                statusCode: 400
            )
        )
        let firstPageWarning = UnifiedSearchMessagesWarning.mock(searchedChannelCount: 20)
        repository.search_handler = { call in
            guard call.cursors.isEmpty else { throw rejection }
            return .mock(messages: messages(["m1", "m3"], next: "m-cursor-new"), messagesWarning: firstPageWarning)
        }

        let page = try await search.loadMore(.messages)

        XCTAssertEqual(["m1", "m3"], page.messages?.items.map(\.id))
        XCTAssertEqual(true, page.messages?.isCursorRejected)
        let calls = repository.search_calls.suffix(2)
        XCTAssertEqual([[.messages: "m-cursor"], [:]], calls.map(\.cursors))
        var expectedQuery = query
        expectedQuery.entities = [.messages]
        XCTAssertEqual([expectedQuery, expectedQuery], calls.map(\.query))
        await MainActor.run {
            XCTAssertEqual(["m1", "m3"], search.state.messages?.items.map(\.id))
            XCTAssertEqual("m-cursor-new", search.state.messages?.next)
            XCTAssertEqual(true, search.state.messages?.isCursorRejected)
            XCTAssertEqual(firstPageWarning, search.state.messagesWarning)
            XCTAssertEqual(["messaging:c1"], search.state.channels?.items.map(\.id))
        }
    }

    func test_loadMore_whenCursorIsRejectedAndFirstPageFails_thenErrorIsThrownAndStateIsKept() async throws {
        repository.search_result = .success(.mock(users: users(["u1"], next: "u-cursor")))
        try await search.search(text: "han")

        let error = TestError()
        repository.search_handler = { call in
            guard call.cursors.isEmpty else {
                throw ClientError(with: APIError(code: 4, message: "no valid pagination cursors", statusCode: 400))
            }
            throw error
        }
        await XCTAssertAsyncFailure(try await search.loadMore(.users), error)

        XCTAssertEqual(3, repository.search_calls.count)
        await MainActor.run {
            XCTAssertEqual(["u1"], search.state.users?.items.map(\.id))
            XCTAssertEqual(true, search.state.users?.hasMoreItems)
        }
    }

    func test_loadMore_whenMessagesPageHasNoWarning_thenWarningIsKept() async throws {
        let warning = UnifiedSearchMessagesWarning.mock()
        repository.search_result = .success(
            .mock(messages: messages(["m1"], next: "m-cursor"), messagesWarning: warning)
        )
        try await search.search(text: "han")

        repository.search_result = .success(.mock(messages: messages(["m2"], next: "m-cursor-2")))
        try await search.loadMore(.messages)
        await MainActor.run {
            XCTAssertEqual(warning, search.state.messagesWarning)
        }

        let newWarning = UnifiedSearchMessagesWarning.mock(searchedChannelCount: 20)
        repository.search_result = .success(.mock(messages: messages(["m3"]), messagesWarning: newWarning))
        try await search.loadMore(.messages)
        await MainActor.run {
            XCTAssertEqual(["m1", "m2", "m3"], search.state.messages?.items.map(\.id))
            XCTAssertEqual(newWarning, search.state.messagesWarning)
        }
    }

    func test_loadMore_whenSectionFails_thenErrorIsThrownAndItemsAndCursorAreKept() async throws {
        repository.search_result = .success(.mock(users: users(["u1"], next: "u-cursor")))
        try await search.search(text: "han")

        let error = UnifiedSearchSectionError(code: .backendUnavailable, message: "users search is temporarily unavailable")
        repository.search_result = .success(.mock(users: UnifiedSearchSection(error: error)))
        await XCTAssertAsyncFailure(try await search.loadMore(.users), error)

        await MainActor.run {
            XCTAssertEqual(["u1"], search.state.users?.items.map(\.id))
            XCTAssertEqual("u-cursor", search.state.users?.next)
            XCTAssertNil(search.state.users?.error)
        }

        repository.search_result = .success(.mock(users: users(["u2"])))
        try await search.loadMore(.users)

        XCTAssertEqual([.users: "u-cursor"], repository.search_calls.last?.cursors)
        await MainActor.run {
            XCTAssertEqual(["u1", "u2"], search.state.users?.items.map(\.id))
        }
    }

    func test_loadMore_whenRequestFails_thenErrorIsThrownAndStateIsKept() async throws {
        repository.search_result = .success(.mock(users: users(["u1"], next: "u-cursor")))
        try await search.search(text: "han")

        let error = TestError()
        repository.search_result = .failure(error)
        await XCTAssertAsyncFailure(try await search.loadMore(.users), error)

        await MainActor.run {
            XCTAssertEqual(["u1"], search.state.users?.items.map(\.id))
            XCTAssertEqual("u-cursor", search.state.users?.next)
        }
    }

    func test_loadMore_whenNoSearchWasMade_thenNoRequestIsMade() async throws {
        let page = try await search.loadMore(.channels)

        XCTAssertEqual(true, page.channels?.items.isEmpty)
        XCTAssertTrue(repository.search_calls.isEmpty)
    }

    func test_loadMore_whenAlreadyLoadingTheEntity_thenNoSecondRequestIsMade() async throws {
        repository.search_result = .success(
            .mock(users: users(["u1"], next: "u-cursor"), channels: channels(["c1"], next: "c-cursor"))
        )
        try await search.search(text: "han")
        let gate = Gate()
        repository.search_handler = { call in
            guard call.query.entities == [.users] else { return .mock(channels: channels(["c2"])) }
            await gate.wait()
            return .mock(users: users(["u2"]))
        }

        let first = Task { [search] in try await search!.loadMore(.users) }
        try await waitForSearchCalls(2)
        let second = try await search.loadMore(.users)
        let other = try await search.loadMore(.channels)
        await gate.open()
        _ = try await first.value

        XCTAssertEqual(true, second.users?.items.isEmpty)
        XCTAssertEqual(["messaging:c2"], other.channels?.items.map(\.id))
        XCTAssertEqual(3, repository.search_calls.count)
        await MainActor.run {
            XCTAssertEqual(["u1", "u2"], search.state.users?.items.map(\.id))
            XCTAssertEqual(["messaging:c1", "messaging:c2"], search.state.channels?.items.map(\.id))
        }
    }

    func test_loadMore_whenQueryChangedMeanwhile_thenPageIsDiscarded() async throws {
        repository.search_result = .success(.mock(users: users(["u1"], next: "u-cursor")))
        try await search.search(text: "han")
        let gate = Gate()
        repository.search_handler = { call in
            guard call.query.text == "han" else {
                return call.cursors.isEmpty
                    ? .mock(users: users(["fresh"], next: "fresh-cursor"))
                    : .mock(users: users(["fresh-2"]))
            }
            await gate.wait()
            return .mock(users: users(["stale"]))
        }

        let loadMore = Task { [search] in try await search!.loadMore(.users) }
        try await waitForSearchCalls(2)
        try await search.search(text: "leia")

        // The page request of the previous query is still in flight and must not block this one.
        let freshPage = try await search.loadMore(.users)
        XCTAssertEqual(["fresh-2"], freshPage.users?.items.map(\.id))
        XCTAssertEqual([.users: "fresh-cursor"], repository.search_calls.last?.cursors)

        await gate.open()
        let page = try await loadMore.value

        XCTAssertEqual(true, page.users?.items.isEmpty)
        await MainActor.run {
            XCTAssertEqual(["fresh", "fresh-2"], search.state.users?.items.map(\.id))
            XCTAssertEqual(false, search.state.users?.hasMoreItems)
        }
        let nextPage = try await search.loadMore(.users)
        XCTAssertEqual(true, nextPage.users?.items.isEmpty)
        XCTAssertEqual(4, repository.search_calls.count)
    }

    func test_loadMore_whenSectionWasReloadedMeanwhile_thenPageIsDiscarded() async throws {
        repository.search_result = .success(.mock(users: users(["u1"], next: "u-cursor")))
        try await search.search(text: "han")
        let gate = Gate()
        repository.search_handler = { call in
            guard !call.cursors.isEmpty else { return .mock(users: users(["reloaded"], next: "u-cursor")) }
            await gate.wait()
            return .mock(users: users(["stale"]))
        }

        let loadMore = Task { [search] in try await search!.loadMore(.users) }
        try await waitForSearchCalls(2)
        try await search.reload(.users)
        await gate.open()
        let page = try await loadMore.value

        XCTAssertEqual(true, page.users?.items.isEmpty)
        await MainActor.run {
            XCTAssertEqual(["reloaded"], search.state.users?.items.map(\.id))
            XCTAssertEqual("u-cursor", search.state.users?.next)
        }
    }

    func test_loadMore_whenCallerTaskIsCancelled_thenTheEntityCanLoadMoreAgain() async throws {
        repository.search_result = .success(.mock(users: users(["u1"], next: "u-cursor")))
        try await search.search(text: "han")
        repository.search_handler = { _ in
            try await Task.sleep(nanoseconds: 30_000_000_000)
            return .mock()
        }

        let task = Task { [search] in try await search!.loadMore(.users) }
        try await waitForSearchCalls(2)
        task.cancel()
        await XCTAssertAsyncFailure(try await task.value) { $0 is CancellationError }

        repository.search_handler = nil
        repository.search_result = .success(.mock(users: users(["u2"])))
        try await search.loadMore(.users)

        await MainActor.run {
            XCTAssertEqual(["u1", "u2"], search.state.users?.items.map(\.id))
        }
    }

    // MARK: - reload

    func test_reload_requestsFirstPageOfTheEntityAndReplacesItsSection() async throws {
        let error = UnifiedSearchSectionError(code: .backendTimeout, message: "users search timed out")
        let query = UnifiedSearchQuery(text: "han", limit: 3)
        repository.search_result = .success(
            .mock(messages: messages(["m1"], next: "m-cursor"), users: UnifiedSearchSection(error: error))
        )
        try await search.search(query: query)

        repository.search_result = .success(.mock(users: users(["u1"], next: "u-cursor")))
        let results = try await search.reload(.users)

        XCTAssertEqual(["u1"], results.users?.items.map(\.id))
        let call = try XCTUnwrap(repository.search_calls.last)
        var expectedQuery = query
        expectedQuery.entities = [.users]
        XCTAssertEqual(expectedQuery, call.query)
        XCTAssertEqual([:], call.cursors)
        await MainActor.run {
            XCTAssertEqual(query, search.state.query)
            XCTAssertEqual(["u1"], search.state.users?.items.map(\.id))
            XCTAssertNil(search.state.users?.error)
            XCTAssertEqual("u-cursor", search.state.users?.next)
            XCTAssertEqual(["m1"], search.state.messages?.items.map(\.id))
            XCTAssertEqual("m-cursor", search.state.messages?.next)
        }
    }

    func test_reload_whenSectionFailsAgain_thenItKeepsTheError() async throws {
        let error = UnifiedSearchSectionError(code: .backendTimeout, message: "users search timed out")
        repository.search_result = .success(.mock(users: UnifiedSearchSection(error: error)))
        try await search.search(text: "han")

        let results = try await search.reload(.users)

        XCTAssertEqual(error, results.users?.error)
        await MainActor.run {
            XCTAssertEqual(error, search.state.users?.error)
        }
    }

    func test_reload_whenQueryChangedMeanwhile_thenResultsAreDiscarded() async throws {
        repository.search_result = .success(.mock(users: users(["u1"])))
        try await search.search(text: "han")
        let gate = Gate()
        repository.search_handler = { call in
            guard call.query.text == "han" else { return .mock(users: users(["fresh"])) }
            await gate.wait()
            return .mock(users: users(["stale"]))
        }

        let reload = Task { [search] in try await search!.reload(.users) }
        try await waitForSearchCalls(2)
        try await search.search(text: "leia")
        await gate.open()
        _ = try await reload.value

        await MainActor.run {
            XCTAssertEqual(UnifiedSearchQuery(text: "leia"), search.state.query)
            XCTAssertEqual(["fresh"], search.state.users?.items.map(\.id))
        }
    }

    func test_reload_whenCalledConcurrently_thenOlderResponseIsDiscarded() async throws {
        repository.search_result = .success(.mock(users: users(["u1"])))
        try await search.search(text: "han")
        let firstGate = Gate()
        let calls = TestCounter()
        repository.search_handler = { _ in
            if await calls.increment() == 1 {
                await firstGate.wait()
                return .mock(users: users(["older"]))
            }
            return .mock(users: users(["newer"]))
        }

        let first = Task { [search] in try await search!.reload(.users) }
        try await waitForSearchCalls(2)
        try await search.reload(.users)
        await firstGate.open()
        _ = try await first.value

        await MainActor.run {
            XCTAssertEqual(["newer"], search.state.users?.items.map(\.id))
        }
    }

    func test_reload_whenQueryChangedAndChangedBack_thenStaleReloadIsDiscarded() async throws {
        repository.search_result = .success(.mock(users: users(["u1"]), channels: channels(["c1"])))
        try await search.search(text: "han")
        let staleReloadGate = Gate()
        let newSearchGate = Gate()
        let calls = TestCounter()
        repository.search_handler = { call in
            let index = await calls.increment()
            if index == 1 {
                await staleReloadGate.wait()
                return .mock(users: users(["stale"]))
            }
            if call.query.text == "leia" {
                return .mock(users: users(["leia-user"]), channels: channels(["leia-channel"]))
            }
            await newSearchGate.wait()
            return .mock(users: users(["fresh"]), channels: channels(["fresh-channel"]))
        }

        let staleReload = Task { [search] in try await search!.reload(.users) }
        try await waitForSearchCalls(2)
        try await search.search(text: "leia")
        let newSearch = Task { [search] in try await search!.search(text: "han") }
        try await waitForSearchCalls(4)

        await staleReloadGate.open()
        _ = try await staleReload.value

        await MainActor.run {
            XCTAssertEqual(["leia-user"], search.state.users?.items.map(\.id))
            XCTAssertEqual(["messaging:leia-channel"], search.state.channels?.items.map(\.id))
        }

        await newSearchGate.open()
        _ = try await newSearch.value

        await MainActor.run {
            XCTAssertEqual(["fresh"], search.state.users?.items.map(\.id))
            XCTAssertEqual(["messaging:fresh-channel"], search.state.channels?.items.map(\.id))
        }
    }

    func test_reload_whenMessagesAreReloaded_thenWarningIsReplaced() async throws {
        repository.search_result = .success(
            .mock(messages: messages(["m1"]), users: users(["u1"]), messagesWarning: .mock())
        )
        try await search.search(text: "han")

        repository.search_result = .success(.mock(messages: messages(["m2"])))
        try await search.reload(.messages)

        await MainActor.run {
            XCTAssertEqual(["m2"], search.state.messages?.items.map(\.id))
            XCTAssertNil(search.state.messagesWarning)
            XCTAssertEqual(["u1"], search.state.users?.items.map(\.id))
        }
    }

    func test_reload_whenRequestFails_thenErrorIsThrownAndSectionIsKept() async throws {
        let sectionError = UnifiedSearchSectionError(code: .backendTimeout, message: "users search timed out")
        repository.search_result = .success(.mock(users: UnifiedSearchSection(error: sectionError)))
        try await search.search(text: "han")

        let error = TestError()
        repository.search_result = .failure(error)
        await XCTAssertAsyncFailure(try await search.reload(.users), error)

        await MainActor.run {
            XCTAssertEqual(sectionError, search.state.users?.error)
        }
    }

    func test_reload_afterFailedSearch_thenOnlyTheEntitySectionIsSet() async throws {
        repository.search_result = .failure(TestError())
        _ = try? await search.search(text: "han")

        repository.search_result = .success(.mock(channels: channels(["c1"], next: "c-cursor")))
        try await search.reload(.channels)

        repository.search_result = .success(.mock(channels: channels(["c2"])))
        try await search.loadMore(.channels)

        await MainActor.run {
            XCTAssertEqual(["messaging:c1", "messaging:c2"], search.state.channels?.items.map(\.id))
            XCTAssertNil(search.state.messages)
            XCTAssertNil(search.state.users)
        }
    }

    func test_reload_whenTwoEntitiesAreReloadedConcurrentlyAfterFailedSearch_thenBothSectionsAreSet() async throws {
        repository.search_result = .failure(TestError())
        _ = try? await search.search(text: "han")
        let channelsGate = Gate()
        repository.search_handler = { call in
            if call.query.entities == [.channels] {
                await channelsGate.wait()
                return .mock(channels: channels(["c1"]))
            }
            return .mock(users: users(["u1"]))
        }

        let channelsReload = Task { [search] in try await search!.reload(.channels) }
        try await waitForSearchCalls(2)
        try await search.reload(.users)
        await channelsGate.open()
        _ = try await channelsReload.value

        await MainActor.run {
            XCTAssertEqual(["u1"], search.state.users?.items.map(\.id))
            XCTAssertEqual(["messaging:c1"], search.state.channels?.items.map(\.id))
        }
    }

    func test_reload_whenNoSearchWasMade_thenItThrows() async throws {
        await XCTAssertAsyncFailure(try await search.reload(.users)) { $0 is ClientError }

        XCTAssertTrue(repository.search_calls.isEmpty)
    }

    // MARK: - clearResults

    func test_clearResults_clearsQueryAndSections() async throws {
        repository.search_result = .success(
            .mock(messages: messages(["m1"]), users: users(["u1"]), channels: channels(["c1"]), messagesWarning: .mock())
        )
        try await search.search(text: "han")

        await search.clearResults()

        await MainActor.run {
            XCTAssertNil(search.state.query)
            XCTAssertNil(search.state.messages)
            XCTAssertNil(search.state.users)
            XCTAssertNil(search.state.channels)
            XCTAssertNil(search.state.messagesWarning)
        }
    }

    // MARK: - Factory

    func test_makeUnifiedSearch_usesTheClientRepository() async throws {
        repository.search_result = .success(.mock(users: users(["u1"])))
        let search = client.makeUnifiedSearch()

        try await search.search(text: "han")

        XCTAssertEqual(1, repository.search_calls.count)
    }

    // MARK: - Mock

    func test_mock_recordsCallsAndPublishesMockedResults() async throws {
        let mock = UnifiedSearch_Mock.mock(client: client)
        mock.searchResult = .success(.mock(users: users(["u1"], next: "u-cursor"), channels: channels(["c1"])))
        mock.loadMoreResult = .success(.mock(users: users(["u1", "u2"])))
        mock.reloadResult = .success(.mock(channels: channels(["c2"])))

        let results = try await mock.search(text: "han")
        try await mock.loadMore(.users, limit: 5)
        try await mock.reload(.channels)
        await mock.setMessages(.mock(items: [], hasMoreItems: true))

        XCTAssertEqual(["u1"], results.users?.items.map(\.id))
        XCTAssertEqual([UnifiedSearchQuery(text: "han")], mock.searchQueries)
        XCTAssertEqual([.users], mock.loadMoreEntities)
        XCTAssertEqual([5], mock.loadMoreCalls.map(\.limit))
        XCTAssertEqual([.channels], mock.reloadEntities)
        XCTAssertTrue(repository.search_calls.isEmpty)
        await MainActor.run {
            XCTAssertEqual(UnifiedSearchQuery(text: "han"), mock.state.query)
            XCTAssertEqual(["u1", "u2"], mock.state.users?.items.map(\.id))
            XCTAssertEqual(false, mock.state.users?.hasMoreItems)
            XCTAssertEqual(["messaging:c2"], mock.state.channels?.items.map(\.id))
            XCTAssertEqual(true, mock.state.messages?.hasMoreItems)
        }
    }

    func test_mock_whenCallsFail_thenStateFollowsTheRealObject() async throws {
        let mock = UnifiedSearch_Mock.mock(client: client)
        mock.searchResult = .success(.mock(users: users(["u1"], next: "u-cursor")))
        try await mock.search(text: "han")

        mock.loadMoreResult = .failure(TestError())
        mock.reloadResult = .failure(TestError())
        await XCTAssertAsyncFailure(try await mock.loadMore(.users)) { $0 is TestError }
        await XCTAssertAsyncFailure(try await mock.reload(.users)) { $0 is TestError }
        await MainActor.run {
            XCTAssertEqual(["u1"], mock.state.users?.items.map(\.id))
        }

        mock.searchResult = .failure(TestError())
        await XCTAssertAsyncFailure(try await mock.search(text: "leia")) { $0 is TestError }
        await MainActor.run {
            XCTAssertEqual(UnifiedSearchQuery(text: "leia"), mock.state.query)
            XCTAssertNil(mock.state.users)
        }
    }

    func test_mock_whenHandlerSuspends_thenTheCallStaysInFlight() async throws {
        let mock = UnifiedSearch_Mock.mock(client: client)
        let gate = Gate()
        mock.searchHandler = { query in
            await gate.wait()
            return .mock(users: users([query.text]))
        }

        let task = Task { try await mock.search(text: "han") }
        for _ in 0..<500 where mock.searchCallCount == 0 {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        await MainActor.run {
            XCTAssertEqual(UnifiedSearchQuery(text: "han"), mock.state.query)
            XCTAssertNil(mock.state.users)
        }
        await gate.open()
        _ = try await task.value

        await MainActor.run {
            XCTAssertEqual(["han"], mock.state.users?.items.map(\.id))
        }
    }

    // MARK: - Helpers

    private func waitForSearchCalls(_ count: Int) async throws {
        for _ in 0..<500 where repository.search_calls.count < count {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(count, repository.search_calls.count)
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

private actor TestCounter {
    private var count = 0

    func increment() -> Int {
        count += 1
        return count
    }
}
