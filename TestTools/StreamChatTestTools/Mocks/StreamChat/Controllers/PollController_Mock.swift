//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

import Foundation
@testable import StreamChat

final class PollController_Mock: PollController, @unchecked Sendable {
    @Atomic var synchronize_called = false
    @Atomic var synchronize_completion_result: Result<Void, Error>?
    @Atomic var castPollVote_called = false
    @Atomic var castPollVote_completion_result: Result<Void, Error>?
    @Atomic var removePollVote_called = false
    @Atomic var removePollVote_completion_result: Result<Void, Error>?
    @Atomic var closePoll_called = false
    @Atomic var closePollVote_completion_result: Result<Void, Error>?
    @Atomic var suggestPollOption_called = false
    @Atomic var suggestPollOption_completion_result: Result<Void, Error>?
    @Atomic var updatePoll_called = false
    @Atomic var updatePoll_completion_result: Result<Void, Error>?
    @Atomic var partialUpdatePoll_called = false
    @Atomic var partialUpdatePoll_completion_result: Result<Void, Error>?
    @Atomic var updatePollOption_called = false
    @Atomic var updatePollOption_completion_result: Result<Void, Error>?
    @Atomic var deletePollOption_called = false
    @Atomic var deletePollOption_completion_result: Result<Void, Error>?

    var poll_simulated: Poll?
    override var poll: Poll? {
        poll_simulated
    }
    
    var ownVotes_simulated: [PollVote] = .init([])
    override var ownVotes: [PollVote] {
        ownVotes_simulated
    }

    var state_simulated: DataController.State?
    override var state: DataController.State {
        get { state_simulated ?? super.state }
        set { super.state = newValue }
    }

    var synchronize_callCount = 0
    var synchronize_completion: (@MainActor (Error?) -> Void)?
    override func synchronize(_ completion: (@MainActor (Error?) -> Void)? = nil) {
        synchronize_callCount += 1
        synchronize_called = true
        synchronize_completion = completion
    }
    
    override func castPollVote(
        answerText: String?,
        optionId: String?,
        completion: (@MainActor (Error?) -> Void)? = nil
    ) {
        castPollVote_called = true
        castPollVote_completion_result?.invoke(with: completion)
    }
    
    override func removePollVote(
        voteId: String,
        completion: (@MainActor (Error?) -> Void)? = nil
    ) {
        removePollVote_called = true
        removePollVote_completion_result?.invoke(with: completion)
    }
    
    var closePoll_callCount = 0
    var closePoll_completion: (@MainActor (Error?) -> Void)?
    override func closePoll(completion: (@MainActor (Error?) -> Void)? = nil) {
        closePoll_callCount += 1
        closePoll_called = true
        closePoll_completion = completion
    }
    
    override func suggestPollOption(
        text: String,
        position: Int? = nil,
        extraData: [String: RawJSON]? = nil,
        completion: (@MainActor (Error?) -> Void)? = nil
    ) {
        suggestPollOption_called = true
        suggestPollOption_completion_result?.invoke(with: completion)
    }

    override func updatePoll(
        name: String,
        allowAnswers: Bool? = nil,
        allowUserSuggestedOptions: Bool? = nil,
        description: String? = nil,
        enforceUniqueVote: Bool? = nil,
        isClosed: Bool? = nil,
        maxVotesAllowed: Int? = nil,
        votingVisibility: VotingVisibility? = nil,
        options: [PollOption],
        extraData: [String: RawJSON]? = nil,
        completion: (@MainActor (Error?) -> Void)? = nil
    ) {
        updatePoll_called = true
        updatePoll_completion_result?.invoke(with: completion)
    }

    override func partialUpdatePoll(
        name: String? = nil,
        allowAnswers: Bool? = nil,
        allowUserSuggestedOptions: Bool? = nil,
        description: String? = nil,
        enforceUniqueVote: Bool? = nil,
        isClosed: Bool? = nil,
        maxVotesAllowed: Int? = nil,
        votingVisibility: VotingVisibility? = nil,
        extraData: [String: RawJSON]? = nil,
        unsetProperties: [String]? = nil,
        completion: (@MainActor (Error?) -> Void)? = nil
    ) {
        partialUpdatePoll_called = true
        partialUpdatePoll_completion_result?.invoke(with: completion)
    }

    override func updatePollOption(
        optionId: String,
        text: String,
        extraData: [String: RawJSON]? = nil,
        completion: (@MainActor (Error?) -> Void)? = nil
    ) {
        updatePollOption_called = true
        updatePollOption_completion_result?.invoke(with: completion)
    }

    override func deletePollOption(
        optionId: String,
        completion: (@MainActor (Error?) -> Void)? = nil
    ) {
        deletePollOption_called = true
        deletePollOption_completion_result?.invoke(with: completion)
    }
}
