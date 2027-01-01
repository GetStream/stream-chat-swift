//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

import Foundation

final class UpdatePollRequest: Sendable, Encodable, JSONEncodable {
    /// Allow answers
    let allowAnswers: Bool?
    /// Allow user suggested options
    let allowUserSuggestedOptions: Bool?
    /// Custom data for this object
    let custom: [String: RawJSON]?
    /// Poll description
    let description: String?
    /// Enforce unique vote
    let enforceUniqueVote: Bool?
    /// Poll ID
    let id: String
    /// Is closed
    let isClosed: Bool?
    /// Max votes allowed
    let maxVotesAllowed: Int?
    /// Poll name
    let name: String
    /// Poll options
    let options: [PollOptionRequest]?
    /// Voting visibility
    let votingVisibility: VotingVisibility?

    init(
        allowAnswers: Bool? = nil,
        allowUserSuggestedOptions: Bool? = nil,
        custom: [String: RawJSON]? = nil,
        description: String? = nil,
        enforceUniqueVote: Bool? = nil,
        id: String,
        isClosed: Bool? = nil,
        maxVotesAllowed: Int? = nil,
        name: String,
        options: [PollOptionRequest]? = nil,
        votingVisibility: VotingVisibility? = nil
    ) {
        self.allowAnswers = allowAnswers
        self.allowUserSuggestedOptions = allowUserSuggestedOptions
        self.custom = custom
        self.description = description
        self.enforceUniqueVote = enforceUniqueVote
        self.id = id
        self.isClosed = isClosed
        self.maxVotesAllowed = maxVotesAllowed
        self.name = name
        self.options = options
        self.votingVisibility = votingVisibility
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encodeIfPresent(allowAnswers, forKey: .allowAnswers)
        try container.encodeIfPresent(allowUserSuggestedOptions, forKey: .allowUserSuggestedOptions)
        try container.encodeIfPresent(custom, forKey: .custom)
        try container.encodeIfPresent(description, forKey: .description)
        try container.encodeIfPresent(enforceUniqueVote, forKey: .enforceUniqueVote)
        try container.encode(id, forKey: .id)
        try container.encodeIfPresent(isClosed, forKey: .isClosed)
        try container.encodeIfPresent(maxVotesAllowed, forKey: .maxVotesAllowed)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(options, forKey: .options)
        try container.encodeIfPresent(votingVisibility, forKey: .votingVisibility)
    }
}
