//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class PollListQuery_Tests: XCTestCase {
    func test_toRequest_withDefaults_sendsOnlyLimit() throws {
        let query = PollListQuery()

        XCTAssertEqual(try body(of: query), ["limit": 25])
    }

    func test_toRequest_withAllFields() throws {
        var query = PollListQuery(
            filter: .and([.equal(.isClosed, to: true), .in(.createdById, values: ["user"])]),
            sort: [.init(key: .createdAt, isAscending: false), .init(key: .name, isAscending: true)],
            pageSize: 10
        )
        query.pagination = Pagination(pageSize: 10, cursor: "cursor")

        let expectedBody: NSDictionary = [
            "filter": ["$and": [["is_closed": ["$eq": true]], ["created_by_id": ["$in": ["user"]]]]],
            "limit": 10,
            "next": "cursor",
            "sort": [["direction": -1, "field": "created_at"], ["direction": 1, "field": "name"]]
        ]
        XCTAssertEqual(try body(of: query), expectedBody)
    }

    func test_toRequest_withVotingVisibilityFilter_sendsRawValue() throws {
        let query = PollListQuery(filter: .equal(.votingVisibility, to: .anonymous))

        XCTAssertEqual(try body(of: query), ["filter": ["voting_visibility": ["$eq": "anonymous"]], "limit": 25])
    }

    func test_toRequest_withDateFilter_sendsFormattedDate() throws {
        let query = PollListQuery(filter: .greater(.createdAt, than: Date(timeIntervalSince1970: 1_700_000_000)))

        XCTAssertEqual(try body(of: query), ["filter": ["created_at": ["$gt": "2023-11-14T22:13:20Z"]], "limit": 25])
    }

    func test_queryHash_dependsOnFilterAndSort() {
        let queries = [
            PollListQuery(),
            PollListQuery(filter: .equal(.isClosed, to: true)),
            PollListQuery(filter: .equal(.isClosed, to: false)),
            PollListQuery(filter: .equal(.votingVisibility, to: .anonymous)),
            PollListQuery(filter: .equal(.votingVisibility, to: .public)),
            PollListQuery(sort: [.init(key: .name, isAscending: true)]),
            PollListQuery(sort: [.init(key: .name, isAscending: false)]),
            PollListQuery(sort: [.init(key: .createdAt, isAscending: true)]),
            PollListQuery(filter: .equal(.isClosed, to: true), sort: [.init(key: .name, isAscending: true)])
        ]

        XCTAssertEqual(Set(queries.map(\.queryHash)).count, queries.count)
        XCTAssertFalse(PollListQuery().queryHash.isEmpty)
    }

    func test_queryHash_isTheSameForAllPages() {
        let query = PollListQuery(filter: .equal(.isClosed, to: true), pageSize: 10)
        var nextPageQuery = query
        nextPageQuery.pagination = Pagination(pageSize: 5, cursor: "cursor")

        XCTAssertEqual(query.queryHash, nextPageQuery.queryHash)
    }

    func test_filterKeys() {
        XCTAssertEqual(FilterKey<PollListFilterScope, Bool>.allowAnswers.rawValue, "allow_answers")
        XCTAssertEqual(FilterKey<PollListFilterScope, Bool>.allowUserSuggestedOptions.rawValue, "allow_user_suggested_options")
        XCTAssertEqual(FilterKey<PollListFilterScope, Date>.createdAt.rawValue, "created_at")
        XCTAssertEqual(FilterKey<PollListFilterScope, UserId>.createdById.rawValue, "created_by_id")
        XCTAssertEqual(FilterKey<PollListFilterScope, String>.id.rawValue, "id")
        XCTAssertEqual(FilterKey<PollListFilterScope, Bool>.isClosed.rawValue, "is_closed")
        XCTAssertEqual(FilterKey<PollListFilterScope, Int>.maxVotesAllowed.rawValue, "max_votes_allowed")
        XCTAssertEqual(FilterKey<PollListFilterScope, String>.name.rawValue, "name")
        XCTAssertEqual(FilterKey<PollListFilterScope, Date>.updatedAt.rawValue, "updated_at")
        XCTAssertEqual(FilterKey<PollListFilterScope, VotingVisibility>.votingVisibility.rawValue, "voting_visibility")
    }

    func test_sortingKeys() {
        XCTAssertEqual(PollListSortingKey.createdAt.rawValue, "created_at")
        XCTAssertEqual(PollListSortingKey.id.rawValue, "id")
        XCTAssertEqual(PollListSortingKey.isClosed.rawValue, "is_closed")
        XCTAssertEqual(PollListSortingKey.name.rawValue, "name")
        XCTAssertEqual(PollListSortingKey.updatedAt.rawValue, "updated_at")
    }

    private func body(of query: PollListQuery) throws -> NSDictionary {
        let data = try JSONEncoder.default.encode(query.toRequest())
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }
}
