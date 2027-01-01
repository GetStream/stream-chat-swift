//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

import Combine
import CoreData
import Foundation

public extension ChatClient {
    /// Creates and returns a `PollController` for the specified message and poll.
    ///
    /// - Parameters:
    ///   - messageId: The unique identifier of the message associated with the poll.
    ///   - pollId: The unique identifier of the poll.
    /// - Returns: A `PollController` initialized with the provided client, message ID, and poll ID.
    func pollController(messageId: MessageId, pollId: String) -> PollController {
        .init(client: self, messageId: messageId, pollId: pollId)
    }
}

public class PollController: DataController, DelegateCallable, DataStoreProvider, @unchecked Sendable {
    /// The `ChatClient` instance this controller belongs to.
    public let client: ChatClient

    /// The identifier of the message the poll belongs to.
    public let messageId: MessageId

    /// The identifier of the poll this controllers represents.
    public let pollId: String
    
    /// Returns the poll that this controllers represents.
    public var poll: Poll? {
        startObserversIfNeeded()
        return pollObserver?.item
    }
    
    /// Returns the current user's votes.
    public var ownVotes: [PollVote] {
        ownVotesObserver.items
    }
    
    private let pollsRepository: PollsRepository
    
    /// Set the delegate of `PollController` to observe the changes in the system.
    public var delegate: PollControllerDelegate? {
        get { multicastDelegate.mainDelegate }
        set { multicastDelegate.set(mainDelegate: newValue) }
    }

    /// A type-erased delegate.
    internal var multicastDelegate: MulticastDelegate<PollControllerDelegate> = .init() {
        didSet {
            stateMulticastDelegate.set(mainDelegate: multicastDelegate.mainDelegate)
            stateMulticastDelegate.set(additionalDelegates: multicastDelegate.additionalDelegates)
        }
    }
    
    let ownVotesQuery: PollVoteListQuery
    
    private lazy var pollObserver: BackgroundEntityDatabaseObserver<Poll, PollDTO>? = { [weak self] in
        guard let self = self else {
            log.warning("Callback called while self is nil")
            return nil
        }
        
        let observer = environment.pollObserverBuilder(
            self.client.databaseContainer,
            PollDTO.fetchRequest(for: pollId),
            { try $0.asModel() as Poll },
            NSFetchedResultsController<PollDTO>.self
        )
        .onChange { [weak self] change in
            self?.delegateCallback { [weak self] delegate in
                guard let self = self else {
                    log.warning("Callback called while self is nil")
                    return
                }
                delegate.pollController(self, didUpdatePoll: change)
            }
        }

        return observer
    }()
    
    private(set) lazy var ownVotesObserver: BackgroundListDatabaseObserver<PollVote, PollVoteDTO> = {
        let request = PollVoteDTO.pollVoteListFetchRequest(query: self.ownVotesQuery)

        let observer = environment.ownVotesObserverBuilder(
            self.client.databaseContainer,
            request,
            { try $0.asModel() }
        )
        
        observer.onDidChange = { [weak self] changes in
            self?.delegateCallback { [weak self] delegate in
                guard let self = self else {
                    log.warning("Callback called while self is nil")
                    return
                }

                delegate.pollController(self, didUpdateCurrentUserVotes: changes)
            }
        }

        return observer
    }()
    
    var _basePublishers: Any?
    /// An internal backing object for all publicly available Combine publishers. We use it to simplify the way we expose
    /// publishers. Instead of creating custom `Publisher` types, we use `CurrentValueSubject` and `PassthroughSubject` internally,
    /// and expose the published values by mapping them to a read-only `AnyPublisher` type.
    var basePublishers: BasePublishers {
        if let value = _basePublishers as? BasePublishers {
            return value
        }
        _basePublishers = BasePublishers(controller: self)
        return _basePublishers as? BasePublishers ?? .init(controller: self)
    }
    
    private let environment: Environment
    private var eventsObserver: AnyCancellable?
        
    init(client: ChatClient, messageId: MessageId, pollId: String, environment: Environment = .init()) {
        self.client = client
        self.messageId = messageId
        self.pollId = pollId
        self.environment = environment
        ownVotesQuery = PollVoteListQuery(
            pollId: pollId,
            filter: .and(
                [.equal(.userId, to: client.currentUserId ?? ""), .equal(.pollId, to: pollId)]
            ),
            pagination: .init(pageSize: 25, cursor: nil)
        )
        pollsRepository = client.pollsRepository
        super.init()
        eventsObserver = client.subscribe(toEvent: PollVoteChangedEvent.self, handler: { [weak self] event in
            guard let self else { return }
            let vote = event.vote
            if vote.user?.id == self.client.currentUserId {
                self.pollsRepository.link(pollVote: vote, to: ownVotesQuery)
            }
        })
    }
    
    override public func synchronize(_ completion: (@MainActor (_ error: Error?) -> Void)? = nil) {
        startObserversIfNeeded()

        pollsRepository.queryPollVotes(query: ownVotesQuery) { [weak self] result in
            guard let self else { return }
            if let error = result.error {
                self.state = .remoteDataFetchFailed(ClientError(with: error))
            } else {
                self.state = .remoteDataFetched
            }
            self.callback { completion?(result.error) }
        }
    }
    
    /// Casts a vote for a poll.
    ///
    /// - Parameters:
    ///   - answerText: An optional text answer for the poll.
    ///   - optionId: An optional identifier for the poll option.
    ///   - completion: A closure to be called upon completion, with an optional `Error` if something went wrong.
    public func castPollVote(
        answerText: String?,
        optionId: String?,
        completion: (@MainActor (Error?) -> Void)? = nil
    ) {
        if answerText == nil && optionId == nil {
            callback {
                completion?(ClientError.InvalidInput())
            }
            return
        }
        
        var deleteExistingVotes = [PollVote]()
        if poll?.enforceUniqueVote == true && !ownVotes.isEmpty {
            if optionId != nil {
                deleteExistingVotes = Array(ownVotes.filter { !$0.isAnswer })
            } else {
                deleteExistingVotes = Array(ownVotes.filter { $0.isAnswer })
            }
        }
        
        pollsRepository.castPollVote(
            messageId: messageId,
            pollId: pollId,
            answerText: answerText,
            optionId: optionId,
            currentUserId: client.currentUserId,
            query: ownVotesQuery,
            deleteExistingVotes: deleteExistingVotes,
            completion: { [weak self] result in
                self?.callback {
                    completion?(result)
                }
            }
        )
    }

    /// Removes a vote from a poll.
    ///
    /// - Parameters:
    ///   - voteId: The identifier of the vote to be removed.
    ///   - completion: A closure to be called upon completion, with an optional `Error` if something went wrong.
    public func removePollVote(
        voteId: String,
        completion: (@MainActor (Error?) -> Void)? = nil
    ) {
        pollsRepository.removePollVote(
            messageId: messageId,
            pollId: pollId,
            voteId: voteId,
            completion: { [weak self] result in
                self?.callback {
                    completion?(result)
                }
            }
        )
    }

    /// Closes the poll.
    ///
    /// - Parameters:
    ///   - completion: A closure to be called upon completion, with an optional `Error` if something went wrong.
    public func closePoll(completion: (@MainActor (Error?) -> Void)? = nil) {
        pollsRepository.closePoll(pollId: pollId, completion: { [weak self] result in
            self?.callback {
                completion?(result)
            }
        })
    }

    /// Suggests a new option for the poll.
    ///
    /// - Parameters:
    ///   - text: The text of the suggested poll option.
    ///   - position: An optional position for the suggested option.
    ///   - custom: An optional dictionary of custom data for the suggested option.
    ///   - completion: A closure to be called upon completion, with an optional `Error` if something went wrong.
    public func suggestPollOption(
        text: String,
        position: Int? = nil,
        extraData: [String: RawJSON]? = nil,
        completion: (@MainActor (Error?) -> Void)? = nil
    ) {
        pollsRepository.suggestPollOption(
            pollId: pollId,
            text: text,
            position: position,
            custom: extraData,
            completion: { [weak self] result in
                self?.callback {
                    completion?(result)
                }
            }
        )
    }
    
    /// Updates the whole poll.
    ///
    /// Properties you leave out are reset to their defaults, except `enforceUniqueVote`, which keeps its value,
    /// and `votingVisibility`, which stays anonymous when an anonymous poll already has votes or answers.
    /// Use ``partialUpdatePoll(name:allowAnswers:allowUserSuggestedOptions:description:enforceUniqueVote:isClosed:maxVotesAllowed:votingVisibility:extraData:unsetProperties:completion:)``
    /// to change only some of the properties.
    ///
    /// - Parameters:
    ///   - name: The name of the poll.
    ///   - allowAnswers: Whether users can add their own answers.
    ///   - allowUserSuggestedOptions: Whether users can suggest options.
    ///   - description: The description of the poll.
    ///   - enforceUniqueVote: Whether a user can vote for one option only. The current value is kept if `nil` is passed.
    ///   - isClosed: Whether the poll is closed for voting.
    ///   - maxVotesAllowed: The maximum number of votes per user.
    ///   - votingVisibility: The visibility of the votes.
    ///   - options: The existing options to keep, with their current or changed text and custom data. Options you leave out
    ///   are removed. Use ``suggestPollOption(text:position:extraData:completion:)`` to add an option.
    ///   - extraData: The custom data of the poll.
    ///   - completion: A closure to be called upon completion, with an optional `Error` if something went wrong.
    public func updatePoll(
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
        pollsRepository.updatePoll(
            pollId: pollId,
            name: name,
            allowAnswers: allowAnswers,
            allowUserSuggestedOptions: allowUserSuggestedOptions,
            description: description,
            enforceUniqueVote: enforceUniqueVote,
            isClosed: isClosed,
            maxVotesAllowed: maxVotesAllowed,
            votingVisibility: votingVisibility,
            options: options,
            custom: extraData
        ) { error in
            self.callback {
                completion?(error)
            }
        }
    }

    /// Updates only the given properties of the poll.
    ///
    /// Properties you leave out keep their values. The options of the poll can't be changed with this method.
    /// Use ``updatePollOption(optionId:text:extraData:completion:)``, ``deletePollOption(optionId:completion:)`` or
    /// ``suggestPollOption(text:position:extraData:completion:)`` instead.
    ///
    /// - Parameters:
    ///   - name: The name of the poll.
    ///   - allowAnswers: Whether users can add their own answers.
    ///   - allowUserSuggestedOptions: Whether users can suggest options.
    ///   - description: The description of the poll. An empty string clears it.
    ///   - enforceUniqueVote: Whether a user can vote for one option only.
    ///   - isClosed: Whether the poll is closed for voting.
    ///   - maxVotesAllowed: The maximum number of votes per user. To clear the limit, leave this out and pass
    ///   `["max_votes_allowed": .nil]` as `extraData`. Clearing the limit fails if the poll has no limit.
    ///   - votingVisibility: The visibility of the votes.
    ///   - extraData: The custom fields to set. Other custom fields keep their values.
    ///   - unsetProperties: The names of the custom fields to remove. Only custom fields can be removed.
    ///   - completion: A closure to be called upon completion, with an optional `Error` if something went wrong.
    public func partialUpdatePoll(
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
        pollsRepository.partialUpdatePoll(
            pollId: pollId,
            name: name,
            allowAnswers: allowAnswers,
            allowUserSuggestedOptions: allowUserSuggestedOptions,
            description: description,
            enforceUniqueVote: enforceUniqueVote,
            isClosed: isClosed,
            maxVotesAllowed: maxVotesAllowed,
            votingVisibility: votingVisibility,
            custom: extraData,
            unset: unsetProperties
        ) { error in
            self.callback {
                completion?(error)
            }
        }
    }

    /// Updates the text and custom data of a poll option.
    ///
    /// - Parameters:
    ///   - optionId: The identifier of the option to update.
    ///   - text: The new text. It must differ from the current text of every option in the poll, including this one.
    ///   - extraData: The custom data of the option. The current custom data is cleared if `nil` is passed.
    ///   - completion: A closure to be called upon completion, with an optional `Error` if something went wrong.
    public func updatePollOption(
        optionId: String,
        text: String,
        extraData: [String: RawJSON]? = nil,
        completion: (@MainActor (Error?) -> Void)? = nil
    ) {
        pollsRepository.updatePollOption(
            pollId: pollId,
            optionId: optionId,
            text: text,
            custom: extraData
        ) { error in
            self.callback {
                completion?(error)
            }
        }
    }

    /// Deletes an option of the poll together with its votes.
    ///
    /// - Parameters:
    ///   - optionId: The identifier of the option to delete.
    ///   - completion: A closure to be called upon completion, with an optional `Error` if something went wrong.
    public func deletePollOption(
        optionId: String,
        completion: (@MainActor (Error?) -> Void)? = nil
    ) {
        pollsRepository.deletePollOption(pollId: pollId, optionId: optionId) { error in
            self.callback {
                completion?(error)
            }
        }
    }

    // MARK: - private
    
    private func startObserversIfNeeded() {
        guard state == .initialized else { return }
        do {
            try pollObserver?.startObserving()
            try ownVotesObserver.startObserving()
            state = .localDataFetched
        } catch {
            state = .localDataFetchFailed(ClientError(with: error))
            log.error("Failed to perform fetch request with error: \(error). This is an internal error.")
        }
    }
}

extension PollController {
    struct Environment {
        var pollObserverBuilder: (
            _ database: DatabaseContainer,
            _ fetchRequest: NSFetchRequest<PollDTO>,
            _ itemCreator: @escaping (PollDTO) throws -> Poll,
            _ fetchedResultsControllerType: NSFetchedResultsController<PollDTO>.Type
        ) -> BackgroundEntityDatabaseObserver<Poll, PollDTO> = {
            BackgroundEntityDatabaseObserver(
                database: $0,
                fetchRequest: $1,
                itemCreator: $2,
                itemReuseKeyPaths: (\Poll.id, \PollDTO.id),
                fetchedResultsControllerType: $3
            )
        }
        
        var ownVotesObserverBuilder: (
            _ database: DatabaseContainer,
            _ fetchRequest: NSFetchRequest<PollVoteDTO>,
            _ itemCreator: @escaping (PollVoteDTO) throws -> PollVote
        ) -> BackgroundListDatabaseObserver<PollVote, PollVoteDTO> = {
            BackgroundListDatabaseObserver(
                database: $0,
                fetchRequest: $1,
                itemCreator: $2,
                itemReuseKeyPaths: (\PollVote.id, \PollVoteDTO.id)
            )
        }
    }
}
