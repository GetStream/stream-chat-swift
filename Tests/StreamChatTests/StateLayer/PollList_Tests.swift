//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Combine
@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class PollList_Tests: XCTestCase {
    private var client: ChatClient_Mock!
    private var apiClient: APIClient_Spy!

    override func setUp() {
        super.setUp()
        client = ChatClient_Mock(config: ChatClient_Mock.defaultMockedConfig)
        apiClient = client.mockAPIClient
    }

    override func tearDown() {
        client.cleanUp()
        apiClient = nil
        client = nil
        super.tearDown()
    }

    // MARK: - Restoring State

    @MainActor func test_restoreState_onlyIncludesThePollsOfTheQuery() throws {
        let query = PollListQuery(filter: .equal(.isClosed, to: true))
        try client.databaseContainer.writeSynchronously { session in
            session.savePolls(payload: QueryPollsResponse(polls: [self.dummyPollPayload(id: "closed")]), query: query)
            session.savePolls(payload: QueryPollsResponse(polls: [self.dummyPollPayload(id: "other")]), query: PollListQuery())
        }

        let pollList = client.makePollList(with: query)

        XCTAssertEqual(pollList.state.polls.map(\.id), ["closed"])
        XCTAssertFalse(pollList.state.hasLoadedAllPolls)
    }

    // MARK: - Get

    @MainActor func test_get_whenThereIsANextPage_loadsTheFirstPage() async throws {
        var query = PollListQuery(pageSize: 1)
        query.pagination = Pagination(pageSize: 1, cursor: "ignored")
        let pollList = client.makePollList(with: query)
        _ = pollList.state
        mockResponse(ids: ["first"], next: "cursor")

        try await pollList.get()

        XCTAssertEqual(try requestBody(), ["limit": 1])
        XCTAssertEqual(pollList.state.polls.map(\.id), ["first"])
        XCTAssertFalse(pollList.state.hasLoadedAllPolls)
    }

    @MainActor func test_get_whenMorePollsWereLoaded_startsFromTheFirstPage() async throws {
        let pollList = client.makePollList()
        _ = pollList.state
        mockResponse(ids: ["first"], next: "cursor")
        try await pollList.get()
        mockResponse(ids: ["second"], next: nil)
        try await pollList.loadMorePolls()
        mockResponse(ids: ["first"], next: "cursor")

        try await pollList.get()

        XCTAssertEqual(try requestBody(), ["limit": 25])
        XCTAssertEqual(pollList.state.polls.map(\.id), ["first"])
        XCTAssertFalse(pollList.state.hasLoadedAllPolls)
    }

    @MainActor func test_get_whenTheRequestFails_throws() async throws {
        let pollList = client.makePollList()
        apiClient.test_mockResponseResult(Result<QueryPollsResponse, Error>.failure(TestError()))

        await XCTAssertAsyncFailure(try await pollList.get(), expectedErrorHandler: { $0 is TestError })
        XCTAssertFalse(pollList.state.hasLoadedAllPolls)
    }

    // MARK: - Pagination

    @MainActor func test_loadMorePolls_requestsTheNextPageAndAddsItToTheState() async throws {
        let pollList = client.makePollList(with: PollListQuery(sort: [.init(key: .id, isAscending: true)], pageSize: 1))
        _ = pollList.state
        mockResponse(ids: ["1"], next: "cursor")
        try await pollList.get()
        mockResponse(ids: ["2", "3"], next: nil)

        let loadedPolls = try await pollList.loadMorePolls(limit: 2)

        XCTAssertEqual(try requestBody(), ["limit": 2, "next": "cursor", "sort": [["direction": 1, "field": "id"]]])
        XCTAssertEqual(loadedPolls.map(\.id), ["2", "3"])
        XCTAssertEqual(pollList.state.polls.map(\.id), ["1", "2", "3"])
        XCTAssertTrue(pollList.state.hasLoadedAllPolls)
    }

    @MainActor func test_loadMorePolls_whenAllAreLoaded_requestsNothing() async throws {
        let pollList = client.makePollList()
        mockResponse(ids: ["first"], next: nil)
        try await pollList.get()

        let loadedPolls = try await pollList.loadMorePolls()

        XCTAssertEqual(loadedPolls, [])
        XCTAssertEqual(apiClient.request_allRecordedCalls.count, 1)
        XCTAssertEqual(pollList.state.polls.map(\.id), ["first"])
    }

    // MARK: - Live Updates

    @MainActor func test_polls_whenVoteIsCasted_updatesTheListedPoll() async throws {
        let option = dummyPollOptionPayload(id: "option")
        try await client.databaseContainer.write { session in
            session.savePolls(payload: QueryPollsResponse(polls: [self.dummyPollPayload(id: "poll", options: [option])]), query: PollListQuery())
        }
        let pollList = client.makePollList()
        XCTAssertEqual(pollList.state.polls.map(\.voteCount), [0])
        let updated = expectation(description: "poll is updated")
        let cancellable = pollList.state.$polls.dropFirst().sink { polls in
            XCTAssertEqual(polls.map(\.voteCount), [1])
            XCTAssertEqual(polls.first?.latestVotes.map(\.id), ["vote"])
            updated.fulfill()
        }

        let vote = dummyPollVotePayload(id: "vote", optionId: "option", pollId: "poll")
        let poll = dummyPollPayload(
            id: "poll",
            voteCount: 1,
            options: [option],
            latestVotesByOption: ["option": [vote]],
            voteCountsByOption: ["option": 1]
        )
        try await client.databaseContainer.write { session in
            try session.saveEvent(event: .typePollVoteCastedEvent(PollVoteCastedEventDTO(createdAt: .unique, poll: poll, pollVote: vote)))
        }

        await fulfillment(of: [updated], timeout: defaultTimeout)
        cancellable.cancel()
    }

    // MARK: - Helpers

    private func mockResponse(ids: [String], next: String?) {
        apiClient.test_mockResponseResult(.success(QueryPollsResponse(next: next, polls: ids.map { dummyPollPayload(id: $0) })))
    }

    private func requestBody() throws -> NSDictionary? {
        try apiClient.request_endpoint?.bodyAsDictionary() as? NSDictionary
    }
}
