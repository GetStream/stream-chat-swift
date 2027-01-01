//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class PollsRepository_Tests: XCTestCase {
    var apiClient: APIClient_Spy!
    var database: DatabaseContainer!
    var repository: PollsRepository!

    override func setUp() {
        super.setUp()

        apiClient = APIClient_Spy()
        database = DatabaseContainer_Spy()
        repository = PollsRepository(database: database, apiClient: apiClient)
    }

    override func tearDown() {
        apiClient.cleanUp()

        apiClient = nil
        repository = nil
        database = nil

        super.tearDown()
    }

    // MARK: - Poll creation
    
    func test_createPoll_whenSuccessfull() {
        let completionCalled = expectation(description: "completion called")
        let pollName = "Test Poll"
        
        repository.createPoll(
            name: pollName,
            allowAnswers: nil,
            allowUserSuggestedOptions: nil,
            description: nil,
            enforceUniqueVote: nil,
            maxVotesAllowed: nil,
            votingVisibility: nil,
            options: nil,
            custom: nil
        ) { result in
            XCTAssertNil(result.error)
            completionCalled.fulfill()
        }
        
        let payload = XCTestCase().dummyPollPayload()
        let response = PollPayloadResponse(poll: payload)
        apiClient.test_simulateResponse(.success(response))
        
        wait(for: [completionCalled], timeout: defaultTimeout)
        let referenceEndpoint: Endpoint<PollPayloadResponse> = .createPoll(
            createPollRequest: .init(name: pollName)
        )
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(referenceEndpoint))
        XCTAssertEqual(payload.name, pollName)
    }
    
    func test_createPoll_whenFailure() {
        let completionCalled = expectation(description: "completion called")
        let pollName = "Test Poll"
        
        repository.createPoll(
            name: pollName,
            allowAnswers: nil,
            allowUserSuggestedOptions: nil,
            description: nil,
            enforceUniqueVote: nil,
            maxVotesAllowed: nil,
            votingVisibility: nil,
            options: nil,
            custom: nil
        ) { result in
            XCTAssertNotNil(result.error)
            completionCalled.fulfill()
        }
        
        let error = TestError()
        apiClient.test_simulateResponse(Result<PollPayloadResponse, Error>.failure(error))
        
        wait(for: [completionCalled], timeout: defaultTimeout)
        let referenceEndpoint: Endpoint<PollPayloadResponse> = .createPoll(
            createPollRequest: .init(name: pollName)
        )
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(referenceEndpoint))
    }
    
    // MARK: - Closing poll
    
    func test_closePoll_whenSuccessfull() {
        let completionCalled = expectation(description: "completion called")
        let pollName = "Test Poll"
        let payload = XCTestCase().dummyPollPayload()
                
        repository.closePoll(pollId: payload.id) { error in
            XCTAssertNil(error)
            completionCalled.fulfill()
        }
        
        let response = PollPayloadResponse(poll: payload)
        apiClient.test_simulateResponse(.success(response))
        
        wait(for: [completionCalled], timeout: defaultTimeout)
        let referenceEndpoint: Endpoint<PollPayloadResponse> = .updatePollPartial(
            pollId: payload.id,
            updatePollPartialRequest: .init(set: ["is_closed": .bool(true)], unset: nil)
        )
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(referenceEndpoint))
        XCTAssertEqual(payload.name, pollName)
    }
    
    func test_closePoll_whenFailure() {
        let completionCalled = expectation(description: "completion called")
        let pollId = "123"
        
        repository.closePoll(pollId: pollId) { error in
            XCTAssertNotNil(error)
            completionCalled.fulfill()
        }
        
        let error = TestError()
        apiClient.test_simulateResponse(Result<PollPayloadResponse, Error>.failure(error))
        
        wait(for: [completionCalled], timeout: defaultTimeout)
        let referenceEndpoint: Endpoint<PollPayloadResponse> = .updatePollPartial(
            pollId: pollId,
            updatePollPartialRequest: .init(set: ["is_closed": .bool(true)], unset: nil)
        )
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(referenceEndpoint))
    }
    
    // MARK: - Suggest options
    
    func test_suggestPollOption_whenSuccess() {
        let completionCalled = expectation(description: "completion called")
        let pollOption = "Test option"
        let pollId = "123"
        let payload = XCTestCase().dummyPollOptionPayload(text: pollOption)
                
        repository.suggestPollOption(pollId: pollId, text: pollOption) { error in
            XCTAssertNil(error)
            completionCalled.fulfill()
        }
        
        let response = PollOptionResponse(pollOption: payload)
        apiClient.test_simulateResponse(.success(response))
        
        wait(for: [completionCalled], timeout: defaultTimeout)
        let referenceEndpoint: Endpoint<PollOptionResponse> = .createPollOption(
            pollId: pollId,
            createPollOptionRequest: .init(text: pollOption)
        )
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(referenceEndpoint))
        XCTAssertEqual(payload.text, pollOption)
    }
    
    func test_suggestPollOption_whenFailure() {
        let completionCalled = expectation(description: "completion called")
        let pollOption = "Test option"
        let pollId = "123"
                
        repository.suggestPollOption(pollId: pollId, text: pollOption) { error in
            XCTAssertNotNil(error)
            completionCalled.fulfill()
        }
        
        let error = TestError()
        apiClient.test_simulateResponse(Result<PollOptionResponse, Error>.failure(error))
        
        wait(for: [completionCalled], timeout: defaultTimeout)
        let referenceEndpoint: Endpoint<PollOptionResponse> = .createPollOption(
            pollId: pollId,
            createPollOptionRequest: .init(text: pollOption)
        )
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(referenceEndpoint))
    }
    
    // MARK: - Casting votes
    
    func test_castPollVote_whenSuccess() throws {
        let completionCalled = expectation(description: "completion called")
        let pollOptionId = "345"
        let pollId = "123"
        let messageId: String = .unique
        
        try database.writeSynchronously { session in
            try session.savePoll(
                payload: self.dummyPollPayload(
                    id: pollId,
                    options: [self.dummyPollOptionPayload(id: pollOptionId)]
                ),
                cache: nil
            )
        }
                
        repository.castPollVote(
            messageId: messageId,
            pollId: pollId,
            answerText: nil,
            optionId: pollOptionId,
            currentUserId: .unique,
            query: nil,
            deleteExistingVotes: []
        ) { error in
            XCTAssertNil(error)
            completionCalled.fulfill()
        }
        
        wait(for: [apiClient.request_expectation], timeout: defaultTimeout)
        
        let payload = XCTestCase().dummyPollVotePayload(optionId: pollOptionId, pollId: pollId)
        let response = PollVotePayloadResponse.dummy(vote: payload)
        apiClient.test_simulateResponse(.success(response))
        
        wait(for: [completionCalled], timeout: defaultTimeout)
        let referenceEndpoint: Endpoint<PollVotePayloadResponse> = .castPollVote(
            messageId: messageId,
            pollId: pollId,
            castPollVoteRequest: .init(vote: .init(optionId: pollOptionId))
        )
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(referenceEndpoint))
        XCTAssertEqual(payload.optionId, pollOptionId)
    }
    
    func test_castPollVote_whenFailure() throws {
        let completionCalled = expectation(description: "completion called")
        let pollId = "123"
        let messageId: String = .unique
        let pollOptionId = "345"
        
        try database.writeSynchronously { session in
            try session.savePoll(
                payload: self.dummyPollPayload(
                    id: pollId,
                    options: [self.dummyPollOptionPayload(id: pollOptionId)]
                ),
                cache: nil
            )
        }

        repository.castPollVote(
            messageId: messageId,
            pollId: pollId,
            answerText: nil,
            optionId: pollOptionId,
            currentUserId: .unique,
            query: nil,
            deleteExistingVotes: []
        ) { error in
            XCTAssertNotNil(error)
            completionCalled.fulfill()
        }
        
        wait(for: [apiClient.request_expectation], timeout: defaultTimeout)
        
        let error = TestError()
        apiClient.test_simulateResponse(Result<PollVotePayloadResponse, Error>.failure(error))
        
        wait(for: [completionCalled], timeout: defaultTimeout)
        let referenceEndpoint: Endpoint<PollVotePayloadResponse> = .castPollVote(
            messageId: messageId,
            pollId: pollId,
            castPollVoteRequest: .init(vote: .init(optionId: pollOptionId))
        )
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(referenceEndpoint))
    }
    
    func test_castPollAnswer_whenSuccess() {
        let completionCalled = expectation(description: "completion called")
        let pollId = "123"
        let messageId: String = .unique
        let answer = "Answer"
        
        repository.castPollVote(
            messageId: messageId,
            pollId: pollId,
            answerText: answer,
            optionId: nil,
            currentUserId: .unique,
            query: nil,
            deleteExistingVotes: []
        ) { error in
            XCTAssertNil(error)
            completionCalled.fulfill()
        }
        
        wait(for: [apiClient.request_expectation], timeout: defaultTimeout)
        
        let payload = XCTestCase().dummyPollVotePayload(pollId: pollId, answerText: answer)
        let response = PollVotePayloadResponse.dummy(vote: payload)
        apiClient.test_simulateResponse(.success(response))
        
        wait(for: [completionCalled], timeout: defaultTimeout)
        let referenceEndpoint: Endpoint<PollVotePayloadResponse> = .castPollVote(
            messageId: messageId,
            pollId: pollId,
            castPollVoteRequest: .init(vote: .init(answerText: answer))
        )
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(referenceEndpoint))
        XCTAssertEqual(payload.optionId, "")
        XCTAssertEqual(payload.answerText, answer)
    }
    
    func test_castPollAnswer_whenFailure() {
        let completionCalled = expectation(description: "completion called")
        let pollId = "123"
        let messageId: String = .unique
        let answer = "Answer"

        repository.castPollVote(
            messageId: messageId,
            pollId: pollId,
            answerText: answer,
            optionId: nil,
            currentUserId: .unique,
            query: nil,
            deleteExistingVotes: []
        ) { error in
            XCTAssertNotNil(error)
            completionCalled.fulfill()
        }
        
        wait(for: [apiClient.request_expectation], timeout: defaultTimeout)
        
        let error = TestError()
        apiClient.test_simulateResponse(Result<PollVotePayloadResponse, Error>.failure(error))
        
        wait(for: [completionCalled], timeout: defaultTimeout)
        let referenceEndpoint: Endpoint<PollVotePayloadResponse> = .castPollVote(
            messageId: messageId,
            pollId: pollId,
            castPollVoteRequest: .init(vote: .init(answerText: answer))
        )
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(referenceEndpoint))
    }
    
    // MARK: - Removing votes
    
    func test_removePollVote_whenSuccess() throws {
        let completionCalled = expectation(description: "completion called")
        let pollOptionId = "345"
        let pollId = "123"
        let messageId: String = .unique
        nonisolated(unsafe) var voteId: String!
        let currentUserId = String.unique
        
        let payload = XCTestCase().dummyPollVotePayload(optionId: pollOptionId, pollId: pollId)
        
        try database.createCurrentUser(id: currentUserId)
        
        try database.writeSynchronously { session in
            let poll = XCTestCase().dummyPollPayload(id: pollId, user: .dummy(userId: currentUserId))
            try session.savePoll(payload: poll, cache: nil)
        }
        
        try database.writeSynchronously { session in
            let dto = try session.savePollVote(payload: payload, query: nil, cache: nil)
            voteId = dto.id
        }
        
        repository.removePollVote(messageId: messageId, pollId: pollId, voteId: voteId) { error in
            XCTAssertNil(error)
            completionCalled.fulfill()
        }
        
        wait(for: [apiClient.request_expectation], timeout: defaultTimeout)
        
        let response = PollVotePayloadResponse.dummy()
        apiClient.test_simulateResponse(.success(response))
        
        wait(for: [completionCalled], timeout: defaultTimeout)
        let referenceEndpoint: Endpoint<PollVotePayloadResponse> = .deletePollVote(
            messageId: messageId,
            pollId: pollId,
            voteId: voteId
        )
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(referenceEndpoint))
        XCTAssertEqual(payload.optionId, pollOptionId)
    }
    
    func test_removePollVote_whenFailure() throws {
        let completionCalled = expectation(description: "completion called")
        let pollOptionId = "345"
        let pollId = "123"
        let messageId: String = .unique
        nonisolated(unsafe) var voteId: String!
        let currentUserId = String.unique
        
        let payload = XCTestCase().dummyPollVotePayload(optionId: pollOptionId, pollId: pollId)
        
        try database.createCurrentUser(id: currentUserId)
        
        try database.writeSynchronously { session in
            let poll = XCTestCase().dummyPollPayload(id: pollId, user: .dummy(userId: currentUserId))
            try session.savePoll(payload: poll, cache: nil)
        }
        
        try database.writeSynchronously { session in
            let dto = try session.savePollVote(payload: payload, query: nil, cache: nil)
            voteId = dto.id
        }
        
        repository.removePollVote(messageId: messageId, pollId: pollId, voteId: voteId) { error in
            XCTAssertNotNil(error)
            completionCalled.fulfill()
        }
        
        wait(for: [apiClient.request_expectation], timeout: defaultTimeout)
        
        let error = TestError()
        apiClient.test_simulateResponse(Result<PollVotePayloadResponse, Error>.failure(error))
        
        wait(for: [completionCalled], timeout: defaultTimeout)
        let referenceEndpoint: Endpoint<PollVotePayloadResponse> = .deletePollVote(
            messageId: messageId,
            pollId: pollId,
            voteId: voteId
        )
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(referenceEndpoint))
    }
    
    // MARK: - Querying votes
    
    func test_queryPollVotes_whenSuccess() {
        let completionCalled = expectation(description: "completion called")
        let pollId = String.unique
        let optionId = String.unique
        let query = PollVoteListQuery(pollId: pollId, optionId: optionId)
        
        repository.queryPollVotes(query: query) { result in
            XCTAssertNil(result.error)
            completionCalled.fulfill()
        }
        
        let vote = XCTestCase().dummyPollVotePayload()
        let response = PollVoteListResponse.dummy(votes: [vote])
        apiClient.test_simulateResponse(.success(response))
        
        wait(for: [completionCalled], timeout: defaultTimeout)
        let referenceEndpoint: Endpoint<PollVoteListResponse> = .queryPollVotes(
            pollId: pollId,
            queryPollVotesRequest: query.toRequest()
        )
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(referenceEndpoint))
        XCTAssertEqual(response.votes.count, 1)
    }
    
    func test_queryPollVotes_whenFailure() {
        let completionCalled = expectation(description: "completion called")
        let pollId = String.unique
        let optionId = String.unique
        let query = PollVoteListQuery(pollId: pollId, optionId: optionId)
        
        repository.queryPollVotes(query: query) { result in
            XCTAssertNotNil(result.error)
            completionCalled.fulfill()
        }
        
        let error = TestError()
        apiClient.test_simulateResponse(Result<PollVoteListResponse, Error>.failure(error))
        
        wait(for: [completionCalled], timeout: defaultTimeout)
        let referenceEndpoint: Endpoint<PollVoteListResponse> = .queryPollVotes(
            pollId: pollId,
            queryPollVotesRequest: query.toRequest()
        )
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(referenceEndpoint))
    }
    
    func test_queryPollVotesById_whenSuccess() {
        let completionCalled = expectation(description: "completion called")
        let pollId = String.unique
        
        repository.queryPollVotes(
            pollId: pollId,
            limit: nil,
            next: nil,
            prev: nil,
            sort: [nil],
            filter: nil
        ) { result in
            XCTAssertNil(result.error)
            completionCalled.fulfill()
        }
        
        let vote = XCTestCase().dummyPollVotePayload()
        let response = PollVoteListResponse.dummy(votes: [vote])
        apiClient.test_simulateResponse(.success(response))
        
        wait(for: [completionCalled], timeout: defaultTimeout)
        let referenceEndpoint: Endpoint<PollVoteListResponse> = .queryPollVotes(
            pollId: pollId, queryPollVotesRequest: .init()
        )
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(referenceEndpoint))
        XCTAssertEqual(response.votes.count, 1)
    }
    
    func test_queryPollVotesById_whenFailure() {
        let completionCalled = expectation(description: "completion called")
        let pollId = String.unique
        
        repository.queryPollVotes(
            pollId: pollId,
            limit: nil,
            next: nil,
            prev: nil,
            sort: [nil],
            filter: nil
        ) { result in
            XCTAssertNotNil(result.error)
            completionCalled.fulfill()
        }
        
        let error = TestError()
        apiClient.test_simulateResponse(Result<PollVoteListResponse, Error>.failure(error))
        
        wait(for: [completionCalled], timeout: defaultTimeout)
        let referenceEndpoint: Endpoint<PollVoteListResponse> = .queryPollVotes(
            pollId: pollId, queryPollVotesRequest: .init()
        )
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(referenceEndpoint))
    }
    
    // MARK: - Deleting polls
    
    func test_deletePoll_whenSuccessful() {
        let completionCalled = expectation(description: "completion called")
        let pollId = String.unique
        
        repository.deletePoll(pollId: pollId) { error in
            XCTAssertNil(error)
            completionCalled.fulfill()
        }
        
        wait(for: [apiClient.request_expectation], timeout: defaultTimeout)
        
        let emptyResponse = EmptyResponse()
        apiClient.test_simulateResponse(.success(emptyResponse))
        
        wait(for: [completionCalled], timeout: defaultTimeout)
        let referenceEndpoint: Endpoint<EmptyResponse> = .deletePoll(pollId: pollId)
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(referenceEndpoint))
    }
    
    func test_deletePoll_whenFailure() {
        let completionCalled = expectation(description: "completion called")
        let pollId = String.unique
        
        repository.deletePoll(pollId: pollId) { error in
            XCTAssertNotNil(error)
            completionCalled.fulfill()
        }
        
        wait(for: [apiClient.request_expectation], timeout: defaultTimeout)
        
        let error = TestError()
        apiClient.test_simulateResponse(Result<EmptyResponse, Error>.failure(error))
        
        wait(for: [completionCalled], timeout: defaultTimeout)
        let referenceEndpoint: Endpoint<EmptyResponse> = .deletePoll(pollId: pollId)
        XCTAssertEqual(apiClient.request_endpoint, AnyEndpoint(referenceEndpoint))
    }

    // MARK: - Updating polls

    func test_updatePoll_whenSuccessful_sendsRequestAndSavesPoll() throws {
        let pollId = String.unique
        try savePoll(id: pollId, options: ["kept", "removed"])
        let completionCalled = expectation(description: "completion called")

        repository.updatePoll(
            pollId: pollId,
            name: "Updated",
            allowAnswers: true,
            allowUserSuggestedOptions: false,
            description: "Description",
            enforceUniqueVote: true,
            isClosed: false,
            maxVotesAllowed: 2,
            votingVisibility: .anonymous,
            options: [PollOption(id: "kept", text: "Kept", extraData: ["rank": .number(1)])],
            custom: ["color": .string("red")]
        ) { error in
            XCTAssertNil(error)
            completionCalled.fulfill()
        }
        let updatedPoll = dummyPollPayload(id: pollId, name: "Updated", options: [dummyPollOptionPayload(id: "kept")])
        apiClient.test_simulateResponse(.success(PollPayloadResponse(poll: updatedPoll)))
        wait(for: [completionCalled], timeout: defaultTimeout)

        let expectedBody: [String: Any] = [
            "allow_answers": true,
            "allow_user_suggested_options": false,
            "custom": ["color": "red"],
            "description": "Description",
            "enforce_unique_vote": true,
            "id": pollId,
            "is_closed": false,
            "max_votes_allowed": 2,
            "name": "Updated",
            "options": [["custom": ["rank": 1], "id": "kept", "text": "Kept"]],
            "voting_visibility": "anonymous"
        ]
        try assertRequest(method: .put, path: "/api/v2/polls", body: expectedBody)
        let poll = try XCTUnwrap(loadPoll(id: pollId))
        XCTAssertEqual(poll.name, "Updated")
        XCTAssertEqual(poll.options.map(\.id), ["kept"])
    }

    func test_updatePoll_whenFailure_forwardsErrorAndKeepsPoll() throws {
        let pollId = String.unique
        try savePoll(id: pollId, options: ["option"])
        let error = TestError()
        let completionCalled = expectation(description: "completion called")

        repository.updatePoll(
            pollId: pollId,
            name: "Updated",
            allowAnswers: nil,
            allowUserSuggestedOptions: nil,
            description: nil,
            enforceUniqueVote: nil,
            isClosed: nil,
            maxVotesAllowed: nil,
            votingVisibility: nil,
            options: [],
            custom: nil
        ) {
            XCTAssertEqual($0 as? TestError, error)
            completionCalled.fulfill()
        }
        apiClient.test_simulateResponse(Result<PollPayloadResponse, Error>.failure(error))
        wait(for: [completionCalled], timeout: defaultTimeout)

        try assertRequest(method: .put, path: "/api/v2/polls", body: ["id": pollId, "name": "Updated", "options": [Any]()])
        XCTAssertEqual(try loadPoll(id: pollId)?.name, "Test Poll")
    }

    func test_partialUpdatePoll_whenSuccessful_sendsRequestAndSavesPoll() throws {
        let pollId = String.unique
        try savePoll(id: pollId, options: ["option"])
        let completionCalled = expectation(description: "completion called")

        partialUpdatePoll(
            pollId: pollId,
            name: "Updated",
            description: "",
            maxVotesAllowed: 3,
            votingVisibility: .public,
            custom: ["color": .string("red"), "name": .string("Ignored")],
            unset: ["size"]
        ) { error in
            XCTAssertNil(error)
            completionCalled.fulfill()
        }
        let updatedPoll = dummyPollPayload(id: pollId, name: "Updated", options: [dummyPollOptionPayload(id: "option")])
        apiClient.test_simulateResponse(.success(PollPayloadResponse(poll: updatedPoll)))
        wait(for: [completionCalled], timeout: defaultTimeout)

        let expectedBody: [String: Any] = [
            "set": [
                "color": "red",
                "description": "",
                "max_votes_allowed": 3,
                "name": "Updated",
                "voting_visibility": "public"
            ],
            "unset": ["size"]
        ]
        try assertRequest(method: .patch, path: "/api/v2/polls/\(pollId)", body: expectedBody)
        XCTAssertEqual(try loadPoll(id: pollId)?.name, "Updated")
    }

    func test_partialUpdatePoll_whenMaxVotesAllowedIsNilInExtraData_sendsNull() throws {
        partialUpdatePoll(pollId: "poll", custom: ["max_votes_allowed": .nil])

        try assertRequest(method: .patch, path: "/api/v2/polls/poll", body: ["set": ["max_votes_allowed": NSNull()]])
    }

    func test_partialUpdatePoll_whenOnlyUnsetting_omitsSet() throws {
        partialUpdatePoll(pollId: "poll", unset: ["size"])

        try assertRequest(method: .patch, path: "/api/v2/polls/poll", body: ["unset": ["size"]])
    }

    func test_partialUpdatePoll_whenFailure_forwardsErrorAndKeepsPoll() throws {
        let pollId = String.unique
        try savePoll(id: pollId, options: ["option"])
        let error = TestError()
        let completionCalled = expectation(description: "completion called")

        partialUpdatePoll(pollId: pollId, name: "Updated") {
            XCTAssertEqual($0 as? TestError, error)
            completionCalled.fulfill()
        }
        apiClient.test_simulateResponse(Result<PollPayloadResponse, Error>.failure(error))
        wait(for: [completionCalled], timeout: defaultTimeout)

        XCTAssertEqual(try loadPoll(id: pollId)?.name, "Test Poll")
    }

    func test_partialUpdatePoll_whenChangingFlags_sendsThem() throws {
        repository.partialUpdatePoll(
            pollId: "poll",
            name: nil,
            allowAnswers: true,
            allowUserSuggestedOptions: false,
            description: nil,
            enforceUniqueVote: true,
            isClosed: false,
            maxVotesAllowed: nil,
            votingVisibility: nil,
            custom: nil,
            unset: nil
        )

        let expectedBody: [String: Any] = [
            "set": [
                "allow_answers": true,
                "allow_user_suggested_options": false,
                "enforce_unique_vote": true,
                "is_closed": false
            ]
        ]
        try assertRequest(method: .patch, path: "/api/v2/polls/poll", body: expectedBody)
    }

    func test_updatePoll_whenResponseHasNoOwnVotes_keepsOwnVotes() throws {
        let pollId = String.unique
        try savePollWithOwnVotes(id: pollId, options: ["option"])
        let completionCalled = expectation(description: "completion called")

        repository.updatePoll(
            pollId: pollId,
            name: "Updated",
            allowAnswers: nil,
            allowUserSuggestedOptions: nil,
            description: nil,
            enforceUniqueVote: nil,
            isClosed: nil,
            maxVotesAllowed: nil,
            votingVisibility: nil,
            options: [PollOption(id: "option", text: "Option")],
            custom: nil
        ) { _ in completionCalled.fulfill() }
        let updatedPoll = dummyPollPayload(id: pollId, name: "Updated", options: [dummyPollOptionPayload(id: "option")])
        apiClient.test_simulateResponse(.success(PollPayloadResponse(poll: updatedPoll)))
        wait(for: [completionCalled], timeout: defaultTimeout)

        let poll = try XCTUnwrap(loadPoll(id: pollId))
        XCTAssertEqual(poll.name, "Updated")
        XCTAssertEqual(poll.ownVotes.map(\.optionId), ["option"])
    }

    func test_partialUpdatePoll_whenResponseHasNoOwnVotes_keepsOwnVotes() throws {
        let pollId = String.unique
        try savePollWithOwnVotes(id: pollId, options: ["option"])
        let completionCalled = expectation(description: "completion called")

        partialUpdatePoll(pollId: pollId, name: "Updated") { _ in completionCalled.fulfill() }
        let updatedPoll = dummyPollPayload(id: pollId, name: "Updated", options: [dummyPollOptionPayload(id: "option")])
        apiClient.test_simulateResponse(.success(PollPayloadResponse(poll: updatedPoll)))
        wait(for: [completionCalled], timeout: defaultTimeout)

        let poll = try XCTUnwrap(loadPoll(id: pollId))
        XCTAssertEqual(poll.name, "Updated")
        XCTAssertEqual(poll.ownVotes.map(\.optionId), ["option"])
    }

    // MARK: - Updating options

    func test_updatePollOption_whenSuccessful_sendsRequestAndSavesOption() throws {
        let pollId = String.unique
        try savePoll(id: pollId, options: ["option"])
        let completionCalled = expectation(description: "completion called")

        repository.updatePollOption(
            pollId: pollId,
            optionId: "option",
            text: "Updated",
            custom: ["color": .string("red")]
        ) { error in
            XCTAssertNil(error)
            completionCalled.fulfill()
        }
        let updatedOption = dummyPollOptionPayload(id: "option", text: "Updated", custom: ["color": .string("red")])
        apiClient.test_simulateResponse(.success(PollOptionResponse(pollOption: updatedOption)))
        wait(for: [completionCalled], timeout: defaultTimeout)

        try assertRequest(
            method: .put,
            path: "/api/v2/polls/\(pollId)/options",
            body: ["custom": ["color": "red"], "id": "option", "text": "Updated"]
        )
        let option = try XCTUnwrap(loadPoll(id: pollId)?.options.first)
        XCTAssertEqual(option.text, "Updated")
        XCTAssertEqual(option.extraData, ["color": .string("red")])
    }

    func test_updatePollOption_whenOptionIsNotStored_doesNotCreateIt() throws {
        let completionCalled = expectation(description: "completion called")

        repository.updatePollOption(pollId: "poll", optionId: "option", text: "Updated", custom: nil) { error in
            XCTAssertNil(error)
            completionCalled.fulfill()
        }
        apiClient.test_simulateResponse(.success(PollOptionResponse(pollOption: dummyPollOptionPayload(id: "option"))))
        wait(for: [completionCalled], timeout: defaultTimeout)

        let isStored = try database.readSynchronously { try $0.option(id: "option", pollId: "poll") != nil }
        XCTAssertFalse(isStored)
    }

    func test_updatePollOption_whenFailure_forwardsErrorAndKeepsOption() throws {
        let pollId = String.unique
        try savePoll(id: pollId, options: ["option"])
        let error = TestError()
        let completionCalled = expectation(description: "completion called")

        repository.updatePollOption(pollId: pollId, optionId: "option", text: "Updated", custom: nil) {
            XCTAssertEqual($0 as? TestError, error)
            completionCalled.fulfill()
        }
        apiClient.test_simulateResponse(Result<PollOptionResponse, Error>.failure(error))
        wait(for: [completionCalled], timeout: defaultTimeout)

        XCTAssertEqual(try loadPoll(id: pollId)?.options.map(\.text), ["Test Option"])
    }

    func test_updatePollOption_whenOptionBelongsToAnotherPoll_doesNotChangeIt() throws {
        try savePoll(id: "poll", options: ["shared"])
        try savePoll(id: "other_poll", options: ["shared"])
        let completionCalled = expectation(description: "completion called")

        repository.updatePollOption(pollId: "poll", optionId: "shared", text: "Updated", custom: nil) { error in
            XCTAssertNil(error)
            completionCalled.fulfill()
        }
        let updatedOption = dummyPollOptionPayload(id: "shared", text: "Updated")
        apiClient.test_simulateResponse(.success(PollOptionResponse(pollOption: updatedOption)))
        wait(for: [completionCalled], timeout: defaultTimeout)

        XCTAssertEqual(try loadPoll(id: "other_poll")?.options.map(\.text), ["Test Option"])
    }

    func test_updatePollOption_notifiesMessageObserver() throws {
        let messageId = try savePollMessage(pollId: "poll", options: ["option"])
        let messageUpdated = expectation(description: "message observer is notified")
        let observer = try observeMessage(id: messageId) { message in
            guard message.poll?.options.map(\.text) == ["Updated"] else { return }
            messageUpdated.fulfill()
        }

        repository.updatePollOption(pollId: "poll", optionId: "option", text: "Updated", custom: nil)
        let updatedOption = dummyPollOptionPayload(id: "option", text: "Updated")
        apiClient.test_simulateResponse(.success(PollOptionResponse(pollOption: updatedOption)))

        wait(for: [messageUpdated], timeout: defaultTimeout)
        XCTAssertEqual(observer.item?.poll?.options.map(\.text), ["Updated"])
    }

    // MARK: - Deleting options

    func test_deletePollOption_whenSuccessful_sendsRequestAndDeletesOption() throws {
        let pollId = String.unique
        try savePoll(id: pollId, options: ["kept", "removed"])
        let completionCalled = expectation(description: "completion called")

        repository.deletePollOption(pollId: pollId, optionId: "removed") { error in
            XCTAssertNil(error)
            completionCalled.fulfill()
        }
        apiClient.test_simulateResponse(.success(EmptyResponse()))
        wait(for: [completionCalled], timeout: defaultTimeout)

        XCTAssertEqual(apiClient.request_endpoint?.method, .delete)
        XCTAssertEqual(apiClient.request_endpoint?.path.value, "/api/v2/polls/\(pollId)/options/removed")
        let poll = try XCTUnwrap(loadPoll(id: pollId))
        XCTAssertEqual(poll.options.map(\.id), ["kept"])
        XCTAssertEqual(poll.latestVotes.map(\.optionId), ["kept"])
        XCTAssertEqual(poll.voteCountsByOption, ["kept": 1])
    }

    func test_deletePollOption_whenFailure_forwardsErrorAndKeepsOption() throws {
        let pollId = String.unique
        try savePoll(id: pollId, options: ["option"])
        let error = TestError()
        let completionCalled = expectation(description: "completion called")

        repository.deletePollOption(pollId: pollId, optionId: "option") {
            XCTAssertEqual($0 as? TestError, error)
            completionCalled.fulfill()
        }
        apiClient.test_simulateResponse(Result<EmptyResponse, Error>.failure(error))
        wait(for: [completionCalled], timeout: defaultTimeout)

        XCTAssertEqual(try loadPoll(id: pollId)?.options.map(\.id), ["option"])
    }

    func test_deletePollOption_subtractsVotesOfOptionAndDeletesOwnVotes() throws {
        let pollId = String.unique
        try savePollWithOwnVotes(id: pollId, options: ["kept", "removed"], voteCount: 5, voteCountsByOption: ["kept": 3, "removed": 2])
        XCTAssertEqual(try loadPoll(id: pollId)?.ownVotes.count, 2)

        try deletePollOption(pollId: pollId, optionId: "removed")

        let poll = try XCTUnwrap(loadPoll(id: pollId))
        XCTAssertEqual(poll.voteCount, 3)
        XCTAssertEqual(poll.voteCountsByOption, ["kept": 3])
        XCTAssertEqual(poll.ownVotes.map(\.optionId), ["kept"])
    }

    func test_deletePollOption_whenVoteCountMissesLocalVote_countsVotesOfRemainingOptions() throws {
        let pollId = String.unique
        try savePollWithOwnVotes(id: pollId, options: ["kept", "removed"], voteCount: 4, voteCountsByOption: ["kept": 1, "removed": 4])

        try deletePollOption(pollId: pollId, optionId: "removed")

        XCTAssertEqual(try loadPoll(id: pollId)?.voteCount, 1)
    }

    func test_deletePollOption_whenOptionBelongsToAnotherPoll_doesNotDeleteIt() throws {
        try savePoll(id: "poll", options: ["shared"])
        try savePoll(id: "other_poll", options: ["shared"])

        try deletePollOption(pollId: "poll", optionId: "shared")

        let otherPoll = try XCTUnwrap(loadPoll(id: "other_poll"))
        XCTAssertEqual(otherPoll.options.map(\.id), ["shared"])
        XCTAssertEqual(otherPoll.latestVotes.map(\.pollId), ["other_poll"])
        XCTAssertEqual(otherPoll.voteCountsByOption, ["shared": 1])
    }

    func test_deletePollOption_notifiesMessageObserver() throws {
        let messageId = try savePollMessage(pollId: "poll", options: ["kept", "removed"])
        let messageUpdated = expectation(description: "message observer is notified")
        let observer = try observeMessage(id: messageId) { message in
            guard message.poll?.options.map(\.id) == ["kept"] else { return }
            messageUpdated.fulfill()
        }

        try deletePollOption(pollId: "poll", optionId: "removed")

        wait(for: [messageUpdated], timeout: defaultTimeout)
        XCTAssertEqual(observer.item?.poll?.options.map(\.id), ["kept"])
    }

    // MARK: - Querying polls

    func test_queryPolls_whenSuccessful_storesAndReturnsPolls() async throws {
        let older = Date(timeIntervalSince1970: 100)
        let newer = Date(timeIntervalSince1970: 200)
        let payload = dummyPollPayload(
            answersCount: 1,
            createdAt: older,
            description: "Pick one",
            id: "poll",
            name: "Lunch",
            updatedAt: newer,
            voteCount: 5,
            latestAnswers: [dummyPollVotePayload(id: "answer", pollId: "poll", answerText: "Fish", isAnswer: true)],
            options: [
                dummyPollOptionPayload(id: "soup", text: "Soup", custom: ["hot": .bool(true)], textI18n: ["language": "en", "es_text": "Sopa"]),
                dummyPollOptionPayload(id: "salad", text: "Salad")
            ],
            custom: ["color": .string("red")],
            latestVotesByOption: [
                "soup": [
                    dummyPollVotePayload(createdAt: older, id: "older_vote", optionId: "soup", pollId: "poll"),
                    dummyPollVotePayload(createdAt: newer, id: "newer_vote", optionId: "soup", pollId: "poll")
                ],
                "unknown": [dummyPollVotePayload(id: "unknown_vote", optionId: "unknown", pollId: "poll")]
            ],
            voteCountsByOption: ["soup": 2, "unknown": 3],
            isClosed: true,
            maxVotesAllowed: 3,
            votingVisibility: .anonymous,
            user: .dummy(userId: "creator"),
            nameI18n: ["language": "en", "es_text": "Almuerzo"]
        )
        apiClient.test_mockResponseResult(.success(QueryPollsResponse(next: "next_page", polls: [payload])))

        let response = try await repository.queryPolls(PollListQuery(filter: .equal(.isClosed, to: true), pageSize: 10))

        try assertRequest(
            method: .post,
            path: "/api/v2/polls/query",
            body: ["filter": ["is_closed": ["$eq": true]], "limit": 10]
        )
        XCTAssertEqual(response.next, "next_page")
        XCTAssertEqual(response.polls.count, 1)
        let poll = try XCTUnwrap(response.polls.first)
        XCTAssertEqual(poll.id, "poll")
        XCTAssertEqual(poll.name, "Lunch")
        XCTAssertEqual(poll.pollDescription, "Pick one")
        XCTAssertNearlySameDate(poll.createdAt, older)
        XCTAssertNearlySameDate(poll.updatedAt, newer)
        XCTAssertEqual(poll.createdBy?.id, "creator")
        XCTAssertEqual(poll.extraData, ["color": .string("red")])
        XCTAssertEqual(poll.isClosed, true)
        XCTAssertEqual(poll.maxVotesAllowed, 3)
        XCTAssertEqual(poll.votingVisibility, .anonymous)
        XCTAssertEqual(poll.voteCount, 2)
        XCTAssertEqual(poll.voteCountsByOption, ["soup": 2])
        XCTAssertEqual(poll.answersCount, 1)
        XCTAssertEqual(poll.latestAnswers.map(\.answerText), ["Fish"])
        XCTAssertEqual(poll.options.map(\.id), ["soup", "salad"])
        XCTAssertEqual(poll.options.first?.extraData, ["hot": .bool(true)])
        XCTAssertEqual(poll.options.first?.translatedText(for: .spanish), "Sopa")
        XCTAssertEqual(poll.latestVotesByOption.map(\.id), ["soup"])
        XCTAssertEqual(poll.latestVotes.map(\.id), ["newer_vote", "older_vote"])
        XCTAssertEqual(poll.ownVotes, [])
        XCTAssertEqual(poll.translatedName(for: .spanish), "Almuerzo")
        XCTAssertEqual(try loadPoll(id: "poll"), poll)
    }

    func test_queryPolls_whenNextIsEmpty_returnsNoCursor() async throws {
        apiClient.test_mockResponseResult(.success(QueryPollsResponse(next: "", polls: [])))

        let response = try await repository.queryPolls(PollListQuery())

        XCTAssertNil(response.next)
    }

    func test_queryPolls_whenFailure_throws() async throws {
        let error = TestError()
        apiClient.test_mockResponseResult(Result<QueryPollsResponse, Error>.failure(error))

        do {
            _ = try await repository.queryPolls(PollListQuery())
            XCTFail("Expected an error")
        } catch let receivedError {
            XCTAssertEqual(receivedError as? TestError, error)
        }
    }

    // MARK: - Helpers

    private func savePoll(id: String, options: [String]) throws {
        let payload = dummyPollPayload(
            id: id,
            options: options.map { dummyPollOptionPayload(id: $0) },
            latestVotesByOption: options.reduce(into: [:]) { $0[$1] = [dummyPollVotePayload(optionId: $1, pollId: id)] },
            voteCountsByOption: options.reduce(into: [:]) { $0[$1] = 1 }
        )
        try database.writeSynchronously { session in
            try session.savePoll(payload: payload, cache: nil)
        }
    }

    private func savePollWithOwnVotes(
        id: String,
        options: [String],
        voteCount: Int = 0,
        voteCountsByOption: [String: Int] = [:]
    ) throws {
        let currentUserId = UserId.unique
        try database.createCurrentUser(id: currentUserId)
        let payload = dummyPollPayload(
            id: id,
            voteCount: voteCount,
            options: options.map { dummyPollOptionPayload(id: $0) },
            ownVotes: options.map { dummyPollVotePayload(optionId: $0, pollId: id, user: .dummy(userId: currentUserId)) },
            voteCountsByOption: voteCountsByOption
        )
        try database.writeSynchronously { session in
            try session.savePoll(payload: payload, cache: nil)
        }
    }

    private func savePollMessage(pollId: String, options: [String]) throws -> MessageId {
        let cid = ChannelId.unique
        let poll = dummyPollPayload(id: pollId, options: options.map { dummyPollOptionPayload(id: $0) })
        let message = MessagePayload.dummy(cid: cid, poll: poll)
        try database.createCurrentUser(id: .unique)
        try database.createChannel(cid: cid, withMessages: false)
        try database.writeSynchronously { session in
            try session.saveMessage(payload: message, syncOwnReactions: false, skipDraftUpdate: false, cache: nil)
        }
        return message.id
    }

    private func observeMessage(
        id: MessageId,
        onUpdate: @escaping (ChatMessage) -> Void
    ) throws -> BackgroundEntityDatabaseObserver<ChatMessage, MessageDTO> {
        let observer = BackgroundEntityDatabaseObserver<ChatMessage, MessageDTO>(
            database: database,
            fetchRequest: MessageDTO.message(withID: id),
            itemCreator: { try $0.asModel() }
        )
        try observer.startObserving()
        observer.onChange { change in
            guard case let .update(message) = change else { return }
            onUpdate(message)
        }
        return observer
    }

    private func deletePollOption(pollId: String, optionId: String) throws {
        let completionCalled = expectation(description: "completion called")
        repository.deletePollOption(pollId: pollId, optionId: optionId) { error in
            XCTAssertNil(error)
            completionCalled.fulfill()
        }
        apiClient.test_simulateResponse(.success(EmptyResponse()))
        wait(for: [completionCalled], timeout: defaultTimeout)
    }

    private func loadPoll(id: String) throws -> Poll? {
        try database.readSynchronously { try $0.poll(id: id)?.asModel() }
    }

    private func partialUpdatePoll(
        pollId: String,
        name: String? = nil,
        description: String? = nil,
        maxVotesAllowed: Int? = nil,
        votingVisibility: VotingVisibility? = nil,
        custom: [String: RawJSON]? = nil,
        unset: [String]? = nil,
        completion: (@Sendable (Error?) -> Void)? = nil
    ) {
        repository.partialUpdatePoll(
            pollId: pollId,
            name: name,
            allowAnswers: nil,
            allowUserSuggestedOptions: nil,
            description: description,
            enforceUniqueVote: nil,
            isClosed: nil,
            maxVotesAllowed: maxVotesAllowed,
            votingVisibility: votingVisibility,
            custom: custom,
            unset: unset,
            completion: completion
        )
    }

    private func assertRequest(
        method: EndpointMethod,
        path: String,
        body: [String: Any],
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let endpoint = try XCTUnwrap(apiClient.request_endpoint, file: file, line: line)
        XCTAssertEqual(endpoint.method, method, file: file, line: line)
        XCTAssertEqual(endpoint.path.value, path, file: file, line: line)
        XCTAssertEqual(try endpoint.bodyAsDictionary() as NSDictionary, body as NSDictionary, file: file, line: line)
    }
}
