//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

import Foundation
@testable import StreamChat

final class PollsRepository_Mock: PollsRepository, Spy, @unchecked Sendable {
    @Atomic var getQueryPollVotes_completion: ((Result<VotePaginationResponse, Error>) -> Void)?
    @Atomic var castPollVote_completion: ((Error?) -> Void)?
    @Atomic var removePollVote_completion: ((Error?) -> Void)?
    @Atomic var closePoll_completion: ((Error?) -> Void)?
    @Atomic var suggestPollOption_completion: ((Error?) -> Void)?
    @Atomic var deletePoll_completion: ((Error?) -> Void)?
    @Atomic var castPollVote_optionId: String?
    @Atomic var removePollVote_voteId: String?
    @Atomic var closePoll_pollId: String?
    @Atomic var updatePoll_request: UpdatePollRequest?
    @Atomic var updatePoll_completion: ((Error?) -> Void)?
    @Atomic var partialUpdatePoll_pollId: String?
    @Atomic var partialUpdatePoll_properties: [String: AnyHashable]?
    @Atomic var partialUpdatePoll_completion: ((Error?) -> Void)?
    @Atomic var updatePollOption_request: UpdatePollOptionRequest?
    @Atomic var updatePollOption_completion: ((Error?) -> Void)?
    @Atomic var deletePollOption_optionId: String?
    @Atomic var deletePollOption_completion: ((Error?) -> Void)?
    
    var recordedFunctions: [String] = []
    let spyState: SpyState = .init()
    
    // Mock for link method
    var link: ((PollVote, PollVoteListQuery) -> Void)?

    override func queryPollVotes(
        query: PollVoteListQuery,
        completion: ((Result<VotePaginationResponse, Error>) -> Void)? = nil
    ) {
        getQueryPollVotes_completion = completion
    }
    
    override func castPollVote(
        messageId: MessageId,
        pollId: String,
        answerText: String?,
        optionId: String?,
        currentUserId: String?,
        query: PollVoteListQuery?,
        deleteExistingVotes: [PollVote] = [],
        completion: ((Error?) -> Void)? = nil
    ) {
        castPollVote_optionId = optionId
        castPollVote_completion = completion
    }
    
    override func removePollVote(
        messageId: MessageId,
        pollId: String,
        voteId: String,
        completion: ((Error?) -> Void)? = nil
    ) {
        removePollVote_voteId = voteId
        removePollVote_completion = completion
    }
    
    override func closePoll(pollId: String, completion: ((Error?) -> Void)? = nil) {
        closePoll_pollId = pollId
        closePoll_completion = completion
    }
    
    override func updatePoll(
        pollId: String,
        name: String,
        allowAnswers: Bool?,
        allowUserSuggestedOptions: Bool?,
        description: String?,
        enforceUniqueVote: Bool?,
        isClosed: Bool?,
        maxVotesAllowed: Int?,
        votingVisibility: VotingVisibility?,
        options: [PollOption],
        custom: [String: RawJSON]?,
        completion: ((Error?) -> Void)? = nil
    ) {
        updatePoll_request = UpdatePollRequest(
            allowAnswers: allowAnswers,
            allowUserSuggestedOptions: allowUserSuggestedOptions,
            custom: custom,
            description: description,
            enforceUniqueVote: enforceUniqueVote,
            id: pollId,
            isClosed: isClosed,
            maxVotesAllowed: maxVotesAllowed,
            name: name,
            options: options.map { PollOptionRequest(custom: $0.extraData, id: $0.id, text: $0.text) },
            votingVisibility: votingVisibility
        )
        updatePoll_completion = completion
    }

    override func partialUpdatePoll(
        pollId: String,
        name: String?,
        allowAnswers: Bool?,
        allowUserSuggestedOptions: Bool?,
        description: String?,
        enforceUniqueVote: Bool?,
        isClosed: Bool?,
        maxVotesAllowed: Int?,
        votingVisibility: VotingVisibility?,
        custom: [String: RawJSON]?,
        unset: [String]?,
        completion: ((Error?) -> Void)? = nil
    ) {
        partialUpdatePoll_pollId = pollId
        let properties: [String: Any?] = [
            "allowAnswers": allowAnswers,
            "allowUserSuggestedOptions": allowUserSuggestedOptions,
            "custom": custom,
            "description": description,
            "enforceUniqueVote": enforceUniqueVote,
            "isClosed": isClosed,
            "maxVotesAllowed": maxVotesAllowed,
            "name": name,
            "unset": unset,
            "votingVisibility": votingVisibility
        ]
        partialUpdatePoll_properties = properties.compactMapValues { $0 as? AnyHashable }
        partialUpdatePoll_completion = completion
    }

    override func updatePollOption(
        pollId: String,
        optionId: String,
        text: String,
        custom: [String: RawJSON]?,
        completion: ((Error?) -> Void)? = nil
    ) {
        updatePollOption_request = UpdatePollOptionRequest(custom: custom, id: optionId, text: text)
        updatePollOption_completion = completion
    }

    override func deletePollOption(
        pollId: String,
        optionId: String,
        completion: ((Error?) -> Void)? = nil
    ) {
        deletePollOption_optionId = optionId
        deletePollOption_completion = completion
    }

    override func suggestPollOption(
        pollId: String,
        text: String,
        position: Int? = nil,
        custom: [String: RawJSON]? = nil,
        completion: ((Error?) -> Void)? = nil
    ) {
        suggestPollOption_completion = completion
    }
    
    override func deletePoll(
        pollId: String,
        completion: ((Error?) -> Void)? = nil
    ) {
        deletePoll_completion = completion
    }
    
    override func link(pollVote: PollVote, to query: PollVoteListQuery) {
        link?(pollVote, query)
    }
}
