//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import StreamCore
import XCTest

final class UnifiedSearchRepository_Tests: XCTestCase {
    var apiClient: APIClient_Spy!
    var repository: UnifiedSearchRepository!

    override func setUp() {
        super.setUp()
        apiClient = APIClient_Spy()
        repository = UnifiedSearchRepository(apiClient: apiClient)
    }

    override func tearDown() {
        apiClient.cleanUp()
        apiClient = nil
        repository = nil
        super.tearDown()
    }

    func test_search_makesCorrectAPICall() async throws {
        let query = UnifiedSearchQuery(text: "han", entities: [.users], limit: 5)
        apiClient.test_mockResponseResult(.success(SearchAllResponse()))

        _ = try await repository.search(query: query, cursors: [.users: "cursor"], currentUserId: nil)

        let expectedEndpoint: Endpoint<SearchAllResponse> = .unifiedSearch(query: query, cursors: [.users: "cursor"])
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(expectedEndpoint))
        XCTAssertEqual(1, apiClient.cancellableRequest_callCount)
    }

    func test_search_mapsThePayload() async throws {
        let payload = try JSONDecoder.stream.decode(
            SearchAllResponse.self,
            from: XCTestCase.mockData(fromJSONFile: "UnifiedSearch")
        )
        apiClient.test_mockResponseResult(.success(payload))

        let results = try await repository.search(
            query: UnifiedSearchQuery(text: "han"),
            cursors: [:],
            currentUserId: "luke_skywalker"
        )

        XCTAssertEqual(2, results.messages?.items.count)
        XCTAssertEqual(true, results.messages?.items.first?.message.isSentByCurrentUser)
        XCTAssertEqual(.backendTimeout, results.users?.error?.code)
        XCTAssertEqual(2, results.channels?.items.count)
        XCTAssertNotNil(results.messagesWarning)
    }

    func test_search_whenRequestFails_thenErrorIsThrown() async throws {
        let error = TestError()
        apiClient.test_mockResponseResult(Result<SearchAllResponse, Error>.failure(error))

        await XCTAssertAsyncFailure(
            try await repository.search(query: UnifiedSearchQuery(text: "han"), cursors: [:], currentUserId: nil),
            error
        )
    }

    func test_search_whenAllSectionsFail_thenEachSectionHasItsError() async throws {
        let payload = SearchAllResponse(
            messages: SearchAllMessagesSection(
                error: SearchAllSectionError(code: .backendTimeout, message: "messages search timed out")
            ),
            users: SearchAllUsersSection(
                error: SearchAllSectionError(code: .unsupported, message: "users search is unsupported")
            )
        )
        apiClient.test_mockResponseResult(.success(payload))

        let results = try await repository.search(
            query: UnifiedSearchQuery(text: "han", entities: [.messages, .users]),
            cursors: [:],
            currentUserId: nil
        )

        XCTAssertEqual(
            UnifiedSearchSectionError(code: .backendTimeout, message: "messages search timed out"),
            results.messages?.error
        )
        XCTAssertEqual(true, results.messages?.items.isEmpty)
        XCTAssertEqual(
            UnifiedSearchSectionError(code: .unsupported, message: "users search is unsupported"),
            results.users?.error
        )
        XCTAssertEqual(true, results.users?.items.isEmpty)
        XCTAssertNil(results.channels)
    }

    func test_search_whenTheOnlyEntityFails_thenItsSectionHasTheError() async throws {
        let cases: [(code: SearchAllSectionErrorCode, expected: UnifiedSearchSectionError.Code)] = [
            (.backendTimeout, .backendTimeout),
            (.backendUnavailable, .backendUnavailable),
            (.unsupported, .unsupported),
            (.internalError, .internalError),
            (.init(rawValue: "new_code"), .init(rawValue: "new_code"))
        ]
        for testCase in cases {
            let message = "users search failed: \(testCase.code.rawValue)"
            let payload = SearchAllResponse(
                users: SearchAllUsersSection(error: SearchAllSectionError(code: testCase.code, message: message))
            )
            apiClient.test_mockResponseResult(.success(payload))

            let results = try await repository.search(
                query: UnifiedSearchQuery(text: "han", entities: [.users]),
                cursors: [.users: "cursor"],
                currentUserId: nil
            )

            XCTAssertEqual(UnifiedSearchSectionError(code: testCase.expected, message: message), results.users?.error)
            XCTAssertEqual(true, results.users?.items.isEmpty)
            XCTAssertNil(results.messages)
            XCTAssertNil(results.channels)
        }
    }

    func test_search_whenAPIRequestFails_thenErrorIsThrown() async throws {
        let failures: [(code: Int, statusCode: Int, message: String)] = [
            (4, 400, "SearchAll failed with error: \"no valid pagination cursors\""),
            (5, 401, "Unauthenticated"),
            (17, 403, "User is not allowed to search"),
            (9, 429, "Too many requests"),
            (-1, 500, "internal server error"),
            (132, 503, "all sections failed: users=backend_timeout")
        ]
        for failure in failures {
            mockFailure(code: failure.code, message: failure.message, statusCode: failure.statusCode)

            await XCTAssertAsyncFailure(
                try await repository.search(query: UnifiedSearchQuery(text: "han"), cursors: [:], currentUserId: nil)
            ) { ($0 as? ClientError)?.apiError?.statusCode == failure.statusCode }
        }
    }

    func test_search_whenTaskIsCancelled_thenRequestIsCancelled() async throws {
        let task = Task { [repository] in
            try await repository!.search(query: UnifiedSearchQuery(text: "han"), cursors: [:], currentUserId: nil)
        }
        apiClient.waitForRequest()

        task.cancel()

        await XCTAssertAsyncFailure(try await task.value) { $0 is CancellationError }
        XCTAssertEqual(1, apiClient.cancellableRequest_cancelCount)
    }

    func test_searchWithCompletion_makesCorrectAPICallAndMapsThePayload() throws {
        let query = UnifiedSearchQuery(text: "han", entities: [.channels])

        nonisolated(unsafe) var result: Result<UnifiedSearchResults, Error>?
        let exp = expectation(description: "completion is called")
        repository.search(query: query, cursors: [:], currentUserId: nil) {
            result = $0
            exp.fulfill()
        }
        apiClient.test_simulateResponse(
            .success(SearchAllResponse(channels: SearchAllChannelsSection(next: "cursor")))
        )
        wait(for: [exp], timeout: defaultTimeout)

        let expectedEndpoint: Endpoint<SearchAllResponse> = .unifiedSearch(query: query)
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(expectedEndpoint))
        XCTAssertEqual(0, apiClient.cancellableRequest_callCount)
        let results = try XCTUnwrap(result).get()
        XCTAssertEqual(true, results.channels?.hasMoreItems)
        XCTAssertNil(results.messages)
    }

    func test_searchWithCompletion_whenTheOnlyEntityFails_thenItsSectionHasTheError() throws {
        nonisolated(unsafe) var result: Result<UnifiedSearchResults, Error>?
        let exp = expectation(description: "completion is called")
        repository.search(query: UnifiedSearchQuery(text: "han", entities: [.channels]), cursors: [:], currentUserId: nil) {
            result = $0
            exp.fulfill()
        }
        let payload = SearchAllResponse(
            channels: SearchAllChannelsSection(
                error: SearchAllSectionError(code: .backendTimeout, message: "channels search timed out")
            )
        )
        apiClient.test_simulateResponse(.success(payload))
        wait(for: [exp], timeout: defaultTimeout)

        let results = try XCTUnwrap(result).get()
        XCTAssertEqual(.backendTimeout, results.channels?.error?.code)
        XCTAssertEqual(true, results.channels?.error?.isRetryable)
    }

    func test_searchWithCompletion_whenRequestFails_thenErrorIsForwarded() {
        nonisolated(unsafe) var result: Result<UnifiedSearchResults, Error>?
        let exp = expectation(description: "completion is called")
        repository.search(query: UnifiedSearchQuery(text: "han", entities: [.channels]), cursors: [:], currentUserId: nil) {
            result = $0
            exp.fulfill()
        }
        let error = ClientError(with: APIError(code: 9, message: "Too many requests", statusCode: 429))
        apiClient.test_simulateResponse(Result<SearchAllResponse, Error>.failure(error))
        wait(for: [exp], timeout: defaultTimeout)

        XCTAssertEqual(429, (result?.error as? ClientError)?.apiError?.statusCode)
    }

    // MARK: - Helpers

    private func mockFailure(code: Int, message: String, statusCode: Int) {
        let error = ClientError(with: APIError(code: code, message: message, statusCode: statusCode))
        apiClient.test_mockResponseResult(Result<SearchAllResponse, Error>.failure(error))
    }
}
