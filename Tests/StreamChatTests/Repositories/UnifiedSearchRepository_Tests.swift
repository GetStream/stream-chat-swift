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
        let message = "SearchAll failed with error: \"all sections failed: messages=backend_timeout, users=unsupported\""
        mockFailure(code: 132, message: message, statusCode: 503)

        let results = try await repository.search(
            query: UnifiedSearchQuery(text: "han", entities: [.messages, .users]),
            cursors: [:],
            currentUserId: nil
        )

        XCTAssertEqual(UnifiedSearchSectionError(code: .backendTimeout, message: message), results.messages?.error)
        XCTAssertEqual(true, results.messages?.items.isEmpty)
        XCTAssertEqual(UnifiedSearchSectionError(code: .unsupported, message: message), results.users?.error)
        XCTAssertNil(results.channels)
    }

    func test_search_whenAllSectionsFailAndAnEntityIsNotListed_thenItsSectionHasTheFallbackError() async throws {
        let message = "all sections failed: channels=unsupported, users=backend_timeout"
        mockFailure(code: -1, message: message, statusCode: 500)

        let results = try await repository.search(
            query: UnifiedSearchQuery(text: "han", entities: [.messages, .users, .channels]),
            cursors: [:],
            currentUserId: nil
        )

        XCTAssertEqual(.internalError, results.messages?.error?.code)
        XCTAssertEqual(.backendTimeout, results.users?.error?.code)
        XCTAssertEqual(.unsupported, results.channels?.error?.code)
    }

    func test_search_whenTheOnlyEntityFails_thenItsSectionHasTheError() async throws {
        let cases: [(code: Int, statusCode: Int, message: String, expected: UnifiedSearchSectionError.Code)] = [
            (132, 503, "all sections failed: users=backend_timeout", .backendTimeout),
            (132, 503, "all sections failed: users=backend_unavailable", .backendUnavailable),
            (132, 503, "search is unavailable", .backendUnavailable),
            (17, 403, "all sections failed: users=unsupported", .unsupported),
            (17, 403, "all sections failed", .unsupported),
            (-1, 500, "all sections failed: users=internal_error", .internalError),
            (-1, 500, "all sections failed: users=new_code", .init(rawValue: "new_code"))
        ]
        for testCase in cases {
            mockFailure(code: testCase.code, message: testCase.message, statusCode: testCase.statusCode)

            let results = try await repository.search(
                query: UnifiedSearchQuery(text: "han", entities: [.users]),
                cursors: [.users: "cursor"],
                currentUserId: nil
            )

            XCTAssertEqual(testCase.expected, results.users?.error?.code, testCase.message)
            XCTAssertNil(results.messages)
            XCTAssertNil(results.channels)
        }
    }

    func test_search_whenRequestFailsForAnotherReason_thenErrorIsThrown() async throws {
        let failures: [(code: Int, statusCode: Int, message: String)] = [
            (4, 400, "SearchAll failed with error: \"no valid pagination cursors\""),
            (17, 403, "User is not allowed to search"),
            (-1, 500, "internal server error"),
            (9, 429, "Too many requests")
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
        let error = ClientError(
            with: APIError(code: 132, message: "all sections failed: channels=backend_timeout", statusCode: 503)
        )
        apiClient.test_simulateResponse(Result<SearchAllResponse, Error>.failure(error))
        wait(for: [exp], timeout: defaultTimeout)

        let results = try XCTUnwrap(result).get()
        XCTAssertEqual(.backendTimeout, results.channels?.error?.code)
        XCTAssertEqual(true, results.channels?.error?.isRetryable)
    }

    // MARK: - Helpers

    private func mockFailure(code: Int, message: String, statusCode: Int) {
        let error = ClientError(with: APIError(code: code, message: message, statusCode: statusCode))
        apiClient.test_mockResponseResult(Result<SearchAllResponse, Error>.failure(error))
    }
}
