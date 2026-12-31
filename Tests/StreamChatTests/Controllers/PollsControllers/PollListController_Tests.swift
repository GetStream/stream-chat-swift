//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class PollListController_Tests: XCTestCase {
    private var client: ChatClient_Mock!
    private var apiClient: APIClient_Spy!

    override func setUp() {
        super.setUp()
        client = ChatClient.mock
        apiClient = client.mockAPIClient
    }

    override func tearDown() {
        apiClient.cleanUp()
        apiClient = nil
        client = nil
        super.tearDown()
    }

    // MARK: - Local Data

    func test_polls_onlyIncludesThePollsOfTheQuery() throws {
        let query = PollListQuery(filter: .equal(.isClosed, to: true))
        try client.databaseContainer.writeSynchronously { session in
            session.savePolls(payload: QueryPollsResponse(polls: [self.dummyPollPayload(id: "closed")]), query: query)
            session.savePolls(payload: QueryPollsResponse(polls: [self.dummyPollPayload(id: "other")]), query: PollListQuery())
        }
        let controller = client.pollListController(query: query)
        XCTAssertEqual(controller.state, .initialized)

        XCTAssertEqual(controller.polls.map(\.id), ["closed"])
        XCTAssertEqual(controller.state, .localDataFetched)
        XCTAssertFalse(controller.hasLoadedAllPolls)
    }

    // MARK: - Synchronize

    func test_synchronize_whenThereIsANextPage_loadsTheFirstPage() throws {
        var query = PollListQuery(pageSize: 1)
        query.pagination = Pagination(pageSize: 1, cursor: "ignored")
        let controller = client.pollListController(query: query)
        mockResponse(ids: ["first"], next: "cursor")

        let error = try waitFor { controller.synchronize($0) }

        XCTAssertNil(error)
        XCTAssertEqual(try requestBody(), ["limit": 1])
        XCTAssertEqual(controller.state, .remoteDataFetched)
        XCTAssertEqual(controller.polls.map(\.id), ["first"])
        XCTAssertFalse(controller.hasLoadedAllPolls)
    }

    func test_synchronize_whenMorePollsWereLoaded_startsFromTheFirstPage() throws {
        let controller = client.pollListController()
        mockResponse(ids: ["first"], next: "cursor")
        _ = try waitFor { controller.synchronize($0) }
        mockResponse(ids: ["second"], next: nil)
        _ = try waitFor { controller.loadMorePolls(completion: $0) }.get()
        mockResponse(ids: ["first"], next: "cursor")

        let error = try waitFor { controller.synchronize($0) }

        XCTAssertNil(error)
        XCTAssertEqual(try requestBody(), ["limit": 25])
        XCTAssertEqual(controller.polls.map(\.id), ["first"])
        XCTAssertFalse(controller.hasLoadedAllPolls)
    }

    func test_synchronize_whenTheRequestFails_reportsTheError() throws {
        let controller = client.pollListController()
        let expectedError = TestError()
        apiClient.test_mockResponseResult(Result<QueryPollsResponse, Error>.failure(expectedError))

        let error = try waitFor { controller.synchronize($0) }

        XCTAssertEqual(error as? TestError, expectedError)
        XCTAssertEqual(controller.state, .remoteDataFetchFailed(ClientError(with: expectedError)))
        XCTAssertFalse(controller.hasLoadedAllPolls)
    }

    func test_synchronize_whenTheControllerIsNotKept_callsTheCompletion() throws {
        mockResponse(ids: [], next: nil)

        let error = try waitFor { client.pollListController().synchronize($0) }

        XCTAssertNil(error)
    }

    // MARK: - Pagination

    func test_loadMorePolls_requestsTheNextPage() throws {
        let controller = client.pollListController(query: PollListQuery(sort: [.init(key: .id, isAscending: true)], pageSize: 1))
        mockResponse(ids: ["1"], next: "cursor")
        _ = try waitFor { controller.synchronize($0) }
        mockResponse(ids: ["2", "3"], next: nil)

        let loadedPolls = try waitFor { controller.loadMorePolls(limit: 2, completion: $0) }.get()

        XCTAssertEqual(try requestBody(), ["limit": 2, "next": "cursor", "sort": [["direction": 1, "field": "id"]]])
        XCTAssertEqual(loadedPolls.map(\.id), ["2", "3"])
        XCTAssertEqual(controller.polls.map(\.id), ["1", "2", "3"])
        XCTAssertTrue(controller.hasLoadedAllPolls)
    }

    func test_loadMorePolls_whenAllAreLoaded_requestsNothing() throws {
        let controller = client.pollListController()
        mockResponse(ids: ["first"], next: nil)
        _ = try waitFor { controller.synchronize($0) }

        let loadedPolls = try waitFor { controller.loadMorePolls(completion: $0) }.get()

        XCTAssertEqual(loadedPolls, [])
        XCTAssertEqual(apiClient.request_allRecordedCalls.count, 1)
        XCTAssertEqual(controller.polls.map(\.id), ["first"])
    }

    func test_loadMorePolls_whenTheRequestFails_keepsTheCursor() throws {
        let controller = client.pollListController(query: PollListQuery(pageSize: 1))
        mockResponse(ids: ["first"], next: "cursor")
        _ = try waitFor { controller.synchronize($0) }
        let expectedError = TestError()
        apiClient.test_mockResponseResult(Result<QueryPollsResponse, Error>.failure(expectedError))

        let result = try waitFor { controller.loadMorePolls(completion: $0) }

        XCTAssertEqual(result.error as? TestError, expectedError)
        XCTAssertFalse(controller.hasLoadedAllPolls)
        mockResponse(ids: ["second"], next: nil)
        _ = try waitFor { controller.loadMorePolls(completion: $0) }.get()
        XCTAssertEqual(try requestBody(), ["limit": 1, "next": "cursor"])
    }

    // MARK: - Delegate

    @MainActor func test_delegate_whenVoteIsCasted_isNotifiedOfTheUpdatedPoll() throws {
        let option = dummyPollOptionPayload(id: "option")
        try client.databaseContainer.writeSynchronously { session in
            session.savePolls(payload: QueryPollsResponse(polls: [self.dummyPollPayload(id: "poll", options: [option])]), query: PollListQuery())
        }
        let controller = client.pollListController()
        let inserted = expectation(description: "delegate receives the stored poll")
        let updated = expectation(description: "delegate receives the updated poll")
        let delegate = DelegateSpy { changes in
            switch changes.first {
            case let .insert(poll, _):
                XCTAssertEqual(poll.voteCount, 0)
                inserted.fulfill()
            case let .update(poll, _):
                XCTAssertEqual(poll.voteCount, 1)
                XCTAssertEqual(poll.latestVotes.map(\.id), ["vote"])
                updated.fulfill()
            default:
                XCTFail("Unexpected changes: \(changes)")
            }
        }
        controller.delegate = delegate
        wait(for: [inserted], timeout: defaultTimeout)

        let vote = dummyPollVotePayload(id: "vote", optionId: "option", pollId: "poll")
        let poll = dummyPollPayload(
            id: "poll",
            voteCount: 1,
            options: [option],
            latestVotesByOption: ["option": [vote]],
            voteCountsByOption: ["option": 1]
        )
        try client.databaseContainer.writeSynchronously { session in
            try session.saveEvent(event: .typePollVoteCastedEvent(PollVoteCastedEventDTO(createdAt: .unique, poll: poll, pollVote: vote)))
        }

        wait(for: [updated], timeout: defaultTimeout)
        XCTAssertEqual(controller.polls.map(\.voteCount), [1])
    }

    // MARK: - Helpers

    private func mockResponse(ids: [String], next: String?) {
        apiClient.test_mockResponseResult(.success(QueryPollsResponse(next: next, polls: ids.map { dummyPollPayload(id: $0) })))
    }

    private func requestBody() throws -> NSDictionary? {
        try apiClient.request_endpoint?.bodyAsDictionary() as? NSDictionary
    }
}

private final class DelegateSpy: PollListControllerDelegate {
    private let onChange: ([ListChange<Poll>]) -> Void

    init(onChange: @escaping ([ListChange<Poll>]) -> Void) {
        self.onChange = onChange
    }

    func controller(_ controller: PollListController, didChangePolls changes: [ListChange<Poll>]) {
        onChange(changes)
    }
}
