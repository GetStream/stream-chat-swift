//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

import CoreData
@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class PollController_Tests: XCTestCase {
    fileprivate var env: PollController.Environment!

    var client: ChatClient_Mock!

    var messageId: MessageId!
    var pollId: String!
    
    var currentUserId: UserId!

    var controller: PollController!

    override func setUp() {
        super.setUp()

        env = PollController.Environment()
        client = ChatClient.mock
        messageId = .unique
        pollId = .unique
        currentUserId = .unique
        
        controller = PollController(
            client: client,
            messageId: messageId,
            pollId: pollId,
            environment: env
        )
    }

    override func tearDown() {
        env = nil

        AssertAsync {
            Assert.canBeReleased(&controller)
            Assert.canBeReleased(&client)
        }

        pollId = nil
        messageId = nil

        super.tearDown()
    }
    
    // MARK: - Controller
    
    func test_controllerIsCreatedCorrectly() {
        let controller = client.pollController(messageId: messageId, pollId: pollId)

        // Assert controller has correct `cid`
        XCTAssertEqual(controller.pollId, pollId)
        // Assert controller has correct `messageId`
        XCTAssertEqual(controller.messageId, messageId)
    }

    func test_initialState() {
        // Assert client is assigned correctly
        XCTAssertTrue(controller.client === client)

        // Assert initial state is correct
        XCTAssertEqual(controller.state, .initialized)

        // Assert message is nil
        XCTAssertNil(controller.poll)
    }
    
    // MARK: - Synchronize

    func test_synchronize_forwardsUpdaterError() throws {
        // Simulate `synchronize` call
        nonisolated(unsafe) var completionError: Error?
        controller.synchronize {
            completionError = $0
        }

        // Simulate network response with the error
        let networkError = TestError()
        client.mockPollsRepository.getQueryPollVotes_completion?(.failure(networkError))
        client.mockPollsRepository.getQueryPollVotes_completion = nil

        AssertAsync {
            // Assert network error is propagated
            Assert.willBeEqual(completionError as? TestError, networkError)
            // Assert network error is propagated
            Assert.willBeEqual(self.controller.state, .remoteDataFetchFailed(ClientError(with: networkError)))
        }
    }

    func test_synchronize_changesStateCorrectly_ifNoErrorsHappen() throws {
        // Simulate `synchronize` call
        let expectation = expectation(description: "syncrhonize")
        nonisolated(unsafe) var completionError: Error?
        nonisolated(unsafe) var completionCalled = false
        controller.synchronize {
            completionError = $0
            completionCalled = true
            expectation.fulfill()
        }

        // Assert controller is in `localDataFetched` state
        XCTAssertEqual(controller.state, .localDataFetched)

        // Simulate network response with the error
        client.mockPollsRepository.getQueryPollVotes_completion?(.success(.init(votes: [])))
        // Release reference of completion so we can deallocate stuff
        client.mockPollsRepository.getQueryPollVotes_completion = nil

        wait(for: [expectation], timeout: defaultTimeout)
        
        XCTAssertTrue(completionCalled)
        XCTAssertNil(completionError)
    }

    func test_pollIsUpToDate_withoutSynchronizeCall() throws {
        // Assert message is `nil` initially and start observing DB
        XCTAssertNil(controller.poll)

        // Create current user in the database
        try client.databaseContainer.createCurrentUser(id: currentUserId)

        // Create poll in that matches controller's `pollId`
        let user = UserPayload.dummy(userId: currentUserId)
        try client.databaseContainer.createPoll(id: pollId, createdBy: user)
        
        // Assert message is fetched from the database and has correct field values
        var poll = try XCTUnwrap(controller.poll)
        XCTAssertEqual(poll.id, pollId)

        // Simulate response from the backend with updated `name`, update the local poll in the database
        let updatedName = "Poll Updated"
        let pollPayload: PollPayload = XCTestCase().dummyPollPayload(
            id: pollId,
            name: updatedName,
            user: user
        )
        try client.databaseContainer.writeSynchronously { session in
            try session.savePoll(payload: pollPayload, cache: nil)
        }
        
        // Assert the controller's `poll` is up-to-date
        poll = try XCTUnwrap(controller.poll)
        XCTAssertEqual(poll.id, pollId)
        XCTAssertEqual(poll.name, updatedName)
    }
    
    func test_ownVotesAreFetched_afterCallingSynchronize() throws {
        // Simulate `synchronize` call
        controller.synchronize()
        
        // Create current user in the database
        try client.databaseContainer.createCurrentUser(id: currentUserId)
        
        let user = UserPayload.dummy(userId: currentUserId)
        try client.databaseContainer.createPoll(id: pollId, createdBy: user)
        
        client.mockPollsRepository.getQueryPollVotes_completion?(.success(.init(votes: [])))

        // Create own votes.
        var ownVotes = [PollVotePayload]()
        for _ in 0..<5 {
            ownVotes.append(XCTestCase().dummyPollVotePayload(pollId: pollId, userId: user.id, user: user))
        }
        
        let response = PollVoteListResponse(votes: ownVotes)
        let query = controller.ownVotesQuery
        try client.databaseContainer.writeSynchronously { session in
            try session.savePollVotes(payload: response, query: query, cache: nil)
        }
        
        XCTAssertEqual(controller.poll?.id, pollId)
        XCTAssertEqual(controller.ownVotes.count, ownVotes.count)
    }
    
    // MARK: - Casting votes
    
    func test_addVote_propagatesError() {
        // Simulate `castPollVote` call and catch the completion.
        nonisolated(unsafe) var completionError: Error?
        let expectation = expectation(description: "casting-vote")
        controller.castPollVote(answerText: nil, optionId: "123") {
            completionError = $0
            expectation.fulfill()
        }

        // Simulate network response with the error.
        let networkError = TestError()
        client.mockPollsRepository.castPollVote_completion?(networkError)

        wait(for: [expectation], timeout: defaultTimeout)
        
        // Assert error is propagated.
        XCTAssertEqual(completionError as? TestError, networkError)
    }
    
    func test_addVote_propagatesSuccess() {
        // Simulate `addVote` call and catch the completion.
        nonisolated(unsafe) var completionIsCalled = false
        let expectation = expectation(description: "casting-vote")
        controller.castPollVote(answerText: nil, optionId: "123") { error in
            XCTAssertNil(error)
            completionIsCalled = true
            expectation.fulfill()
        }

        // Simulate successful network response.
        client.mockPollsRepository.castPollVote_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        client.mockPollsRepository.castPollVote_completion = nil
        
        wait(for: [expectation], timeout: defaultTimeout)

        // Assert completion is called.
        XCTAssertTrue(completionIsCalled)
    }
    
    // MARK: - Removing votes
    
    func test_removeVote_propagatesError() {
        // Simulate `removePollVote` call and catch the completion.
        let expectation = expectation(description: "casting-vote")
        nonisolated(unsafe) var completionError: Error?
        controller.removePollVote(voteId: "123") {
            completionError = $0
            expectation.fulfill()
        }

        // Simulate network response with the error.
        let networkError = TestError()
        client.mockPollsRepository.removePollVote_completion?(networkError)

        wait(for: [expectation], timeout: defaultTimeout)
        
        // Assert error is propagated.
        XCTAssertEqual(completionError as? TestError, networkError)
    }
    
    func test_removePollVote_propagatesSuccess() {
        // Simulate `removePollVote` call and catch the completion.
        nonisolated(unsafe) var completionIsCalled = false
        let expectation = expectation(description: "remove-vote")
        controller.removePollVote(voteId: "123") {
            XCTAssertNil($0)
            completionIsCalled = true
            expectation.fulfill()
        }

        // Simulate successful network response.
        client.mockPollsRepository.removePollVote_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        client.mockPollsRepository.removePollVote_completion = nil

        wait(for: [expectation], timeout: defaultTimeout)
        
        // Assert completion is called.
        XCTAssertTrue(completionIsCalled)
    }
    
    // MARK: - Closing poll
    
    func test_closePoll_propagatesError() {
        // Simulate `closePoll` call and catch the completion.
        let expectation = expectation(description: "close-poll")
        nonisolated(unsafe) var completionError: Error?
        controller.closePoll {
            completionError = $0
            expectation.fulfill()
        }

        // Simulate network response with the error.
        let networkError = TestError()
        client.mockPollsRepository.closePoll_completion?(networkError)
        
        wait(for: [expectation], timeout: defaultTimeout)

        // Assert error is propagated.
        XCTAssertEqual(completionError as? TestError, networkError)
    }
    
    func test_closePoll_propagatesSuccess() {
        // Simulate `closePoll` call and catch the completion.
        let expectation = expectation(description: "close-poll")
        nonisolated(unsafe) var completionIsCalled = false
        controller.closePoll {
            XCTAssertNil($0)
            completionIsCalled = true
            expectation.fulfill()
        }

        // Simulate successful network response.
        client.mockPollsRepository.closePoll_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        client.mockPollsRepository.closePoll_completion = nil
        
        wait(for: [expectation], timeout: defaultTimeout)

        // Assert completion is called.
        XCTAssertTrue(completionIsCalled)
    }
    
    // MARK: - Suggest poll options
    
    func test_suggestPollOption_propagatesError() {
        // Simulate `suggestPollOption` call and catch the completion.
        let expectation = expectation(description: "poll-option")
        nonisolated(unsafe) var completionError: Error?
        controller.suggestPollOption(text: "test") {
            completionError = $0
            expectation.fulfill()
        }

        // Simulate network response with the error.
        let networkError = TestError()
        client.mockPollsRepository.suggestPollOption_completion?(networkError)
        
        wait(for: [expectation], timeout: defaultTimeout)

        // Assert error is propagated.
        XCTAssertEqual(completionError as? TestError, networkError)
    }
    
    func test_suggestPollOption_propagatesSuccess() {
        // Simulate `suggestPollOption` call and catch the completion.
        nonisolated(unsafe) var completionIsCalled = false
        let expectation = expectation(description: "poll-option")
        controller.suggestPollOption(text: "test") {
            XCTAssertNil($0)
            completionIsCalled = true
            expectation.fulfill()
        }

        // Simulate successful network response.
        client.mockPollsRepository.suggestPollOption_completion?(nil)
        // Release reference of completion so we can deallocate stuff
        client.mockPollsRepository.suggestPollOption_completion = nil

        wait(for: [expectation], timeout: defaultTimeout)
        
        // Assert completion is called.
        XCTAssertTrue(completionIsCalled)
    }

    // MARK: - Update poll

    func test_updatePoll_forwardsArgumentsAndSuccess() throws {
        let expectation = expectation(description: "update-poll")
        controller.updatePoll(
            name: "Updated",
            allowAnswers: true,
            allowUserSuggestedOptions: false,
            description: "Description",
            enforceUniqueVote: true,
            isClosed: false,
            maxVotesAllowed: 2,
            votingVisibility: .anonymous,
            options: [PollOption(id: "option", text: "Option")],
            extraData: ["color": .string("red")]
        ) {
            XCTAssertNil($0)
            expectation.fulfill()
        }

        client.mockPollsRepository.updatePoll_completion?(nil)
        client.mockPollsRepository.updatePoll_completion = nil
        wait(for: [expectation], timeout: defaultTimeout)

        let request = try XCTUnwrap(client.mockPollsRepository.updatePoll_request)
        XCTAssertEqual(request.id, pollId)
        XCTAssertEqual(request.name, "Updated")
        XCTAssertEqual(request.allowAnswers, true)
        XCTAssertEqual(request.allowUserSuggestedOptions, false)
        XCTAssertEqual(request.description, "Description")
        XCTAssertEqual(request.enforceUniqueVote, true)
        XCTAssertEqual(request.isClosed, false)
        XCTAssertEqual(request.maxVotesAllowed, 2)
        XCTAssertEqual(request.votingVisibility, .anonymous)
        XCTAssertEqual(request.options?.map(\.id), ["option"])
        XCTAssertEqual(request.custom, ["color": .string("red")])
    }

    func test_updatePoll_propagatesError() {
        let error = TestError()
        let expectation = expectation(description: "update-poll")
        controller.updatePoll(name: "Updated", options: []) {
            XCTAssertEqual($0 as? TestError, error)
            expectation.fulfill()
        }

        client.mockPollsRepository.updatePoll_completion?(error)
        client.mockPollsRepository.updatePoll_completion = nil
        wait(for: [expectation], timeout: defaultTimeout)
    }

    func test_updatePoll_whenControllerIsReleased_callsCompletion() {
        let expectation = expectation(description: "update-poll")
        var releasedController: PollController? = client.pollController(messageId: messageId, pollId: pollId)
        releasedController?.updatePoll(name: "Updated", options: []) { _ in
            expectation.fulfill()
        }
        releasedController = nil

        client.mockPollsRepository.updatePoll_completion?(nil)
        client.mockPollsRepository.updatePoll_completion = nil
        wait(for: [expectation], timeout: defaultTimeout)
    }

    // MARK: - Partial update poll

    func test_partialUpdatePoll_forwardsArgumentsAndSuccess() {
        let expectation = expectation(description: "partial-update-poll")
        controller.partialUpdatePoll(
            name: "Updated",
            allowAnswers: true,
            allowUserSuggestedOptions: false,
            description: "",
            enforceUniqueVote: true,
            isClosed: false,
            maxVotesAllowed: 2,
            votingVisibility: .anonymous,
            extraData: ["color": .string("red")],
            unsetProperties: ["size"]
        ) {
            XCTAssertNil($0)
            expectation.fulfill()
        }

        client.mockPollsRepository.partialUpdatePoll_completion?(nil)
        client.mockPollsRepository.partialUpdatePoll_completion = nil
        wait(for: [expectation], timeout: defaultTimeout)

        XCTAssertEqual(client.mockPollsRepository.partialUpdatePoll_pollId, pollId)
        let expectedProperties: [String: AnyHashable] = [
            "allowAnswers": true,
            "allowUserSuggestedOptions": false,
            "custom": ["color": RawJSON.string("red")],
            "description": "",
            "enforceUniqueVote": true,
            "isClosed": false,
            "maxVotesAllowed": 2,
            "name": "Updated",
            "unset": ["size"],
            "votingVisibility": VotingVisibility.anonymous
        ]
        XCTAssertEqual(client.mockPollsRepository.partialUpdatePoll_properties, expectedProperties)
    }

    func test_partialUpdatePoll_propagatesError() {
        let error = TestError()
        let expectation = expectation(description: "partial-update-poll")
        controller.partialUpdatePoll(name: "Updated") {
            XCTAssertEqual($0 as? TestError, error)
            expectation.fulfill()
        }

        client.mockPollsRepository.partialUpdatePoll_completion?(error)
        client.mockPollsRepository.partialUpdatePoll_completion = nil
        wait(for: [expectation], timeout: defaultTimeout)

        XCTAssertEqual(client.mockPollsRepository.partialUpdatePoll_properties, ["name": "Updated"])
    }

    // MARK: - Update poll option

    func test_updatePollOption_forwardsArgumentsAndSuccess() throws {
        let expectation = expectation(description: "update-poll-option")
        controller.updatePollOption(optionId: "option", text: "Updated", extraData: ["color": .string("red")]) {
            XCTAssertNil($0)
            expectation.fulfill()
        }

        client.mockPollsRepository.updatePollOption_completion?(nil)
        client.mockPollsRepository.updatePollOption_completion = nil
        wait(for: [expectation], timeout: defaultTimeout)

        let request = try XCTUnwrap(client.mockPollsRepository.updatePollOption_request)
        XCTAssertEqual(request.id, "option")
        XCTAssertEqual(request.text, "Updated")
        XCTAssertEqual(request.custom, ["color": .string("red")])
    }

    func test_updatePollOption_propagatesError() {
        let error = TestError()
        let expectation = expectation(description: "update-poll-option")
        controller.updatePollOption(optionId: "option", text: "Updated") {
            XCTAssertEqual($0 as? TestError, error)
            expectation.fulfill()
        }

        client.mockPollsRepository.updatePollOption_completion?(error)
        client.mockPollsRepository.updatePollOption_completion = nil
        wait(for: [expectation], timeout: defaultTimeout)
    }

    func test_updatePollOption_whenOnlyTheOptionChanges_notifiesDelegate() throws {
        try client.databaseContainer.createCurrentUser(id: currentUserId)
        let poll = dummyPollPayload(id: pollId, options: [dummyPollOptionPayload(id: "option", text: "Initial")])
        try client.databaseContainer.writeSynchronously { session in
            try session.savePoll(payload: poll, cache: nil)
        }
        XCTAssertEqual(controller.poll?.options.map(\.text), ["Initial"])

        let expectation = expectation(description: "delegate is notified")
        let delegate = PollDelegate { poll in
            guard poll.options.map(\.text) == ["Updated"] else { return }
            expectation.fulfill()
        }
        controller.delegate = delegate

        let repository = PollsRepository(database: client.databaseContainer, apiClient: client.mockAPIClient)
        repository.updatePollOption(pollId: pollId, optionId: "option", text: "Updated", custom: nil)
        let response = PollOptionResponse(pollOption: dummyPollOptionPayload(id: "option", text: "Updated"))
        client.mockAPIClient.test_simulateResponse(.success(response))

        wait(for: [expectation], timeout: defaultTimeout)
        XCTAssertEqual(controller.poll?.options.map(\.text), ["Updated"])
        client.mockAPIClient.cleanUp()
    }

    // MARK: - Delete poll option

    func test_deletePollOption_forwardsArgumentsAndSuccess() {
        let expectation = expectation(description: "delete-poll-option")
        controller.deletePollOption(optionId: "option") {
            XCTAssertNil($0)
            expectation.fulfill()
        }

        client.mockPollsRepository.deletePollOption_completion?(nil)
        client.mockPollsRepository.deletePollOption_completion = nil
        wait(for: [expectation], timeout: defaultTimeout)

        XCTAssertEqual(client.mockPollsRepository.deletePollOption_optionId, "option")
    }

    func test_deletePollOption_propagatesError() {
        let error = TestError()
        let expectation = expectation(description: "delete-poll-option")
        controller.deletePollOption(optionId: "option") {
            XCTAssertEqual($0 as? TestError, error)
            expectation.fulfill()
        }

        client.mockPollsRepository.deletePollOption_completion?(error)
        client.mockPollsRepository.deletePollOption_completion = nil
        wait(for: [expectation], timeout: defaultTimeout)
    }
}

private final class PollDelegate: PollControllerDelegate {
    private let onUpdate: @Sendable (Poll) -> Void

    nonisolated init(onUpdate: @escaping @Sendable (Poll) -> Void) {
        self.onUpdate = onUpdate
    }

    func pollController(_ pollController: PollController, didUpdatePoll poll: EntityChange<Poll>) {
        onUpdate(poll.item)
    }

    func pollController(_ pollController: PollController, didUpdateCurrentUserVotes votes: [ListChange<PollVote>]) {}
}
