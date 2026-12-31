//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import CoreData
import Foundation

@objc(PollDTO)
class PollDTO: NSManagedObject {
    @NSManaged var allowAnswers: Bool
    @NSManaged var allowUserSuggestedOptions: Bool
    @NSManaged var answersCount: Int
    @NSManaged var createdAt: DBDate
    @NSManaged var pollDescription: String?
    @NSManaged var enforceUniqueVote: Bool
    @NSManaged var id: String
    @NSManaged var name: String
    @NSManaged var updatedAt: DBDate?
    @NSManaged var voteCount: Int
    @NSManaged var custom: Data?
    @NSManaged var voteCountsByOption: [String: Int]?
    @NSManaged var isClosed: Bool
    @NSManaged var maxVotesAllowed: NSNumber?
    @NSManaged var votingVisibility: String?
    @NSManaged var createdBy: UserDTO?
    @NSManaged var latestVotes: Set<PollVoteDTO>
    @NSManaged var message: MessageDTO?
    @NSManaged var options: NSOrderedSet
    @NSManaged var queries: Set<PollListQueryDTO>
    @NSManaged var latestVotesByOption: Set<PollOptionDTO>
    @NSManaged var nameTranslations: [String: String]?
    @NSManaged var descriptionTranslations: [String: String]?
    @NSManaged var originalLanguage: String?
    @NSManaged var descriptionOriginalLanguage: String?

    override func willSave() {
        super.willSave()
        
        guard !isDeleted else {
            return
        }
        
        // When the poll is updated, trigger message FRC update.
        if let message = self.message, hasPersistentChangedValues, !message.hasChanges, !message.isDeleted {
            message.id = message.id
        }
    }

    static func loadOrCreate(
        pollId: String,
        context: NSManagedObjectContext,
        cache: PreWarmedCache?
    ) -> PollDTO {
        if let cachedObject = cache?.model(for: pollId, context: context, type: PollDTO.self) {
            return cachedObject
        }
        
        let request = fetchRequest(for: pollId)
        if let existing = load(by: request, context: context).first {
            return existing
        }

        let new = NSEntityDescription.insertNewObject(into: context, for: request)
        new.id = pollId
        return new
    }
    
    static func load(pollId: String, context: NSManagedObjectContext) -> PollDTO? {
        let request = fetchRequest(for: pollId)
        return load(by: request, context: context).first
    }
    
    static func fetchRequest(for pollId: String) -> NSFetchRequest<PollDTO> {
        let request = NSFetchRequest<PollDTO>(entityName: PollDTO.entityName)
        PollDTO.applyPrefetchingState(to: request)
        request.sortDescriptors = [NSSortDescriptor(keyPath: \PollDTO.updatedAt, ascending: false)]
        request.predicate = NSPredicate(format: "id == %@", pollId)
        return request
    }

    static func pollListFetchRequest(query: PollListQuery) -> NSFetchRequest<PollDTO> {
        let request = NSFetchRequest<PollDTO>(entityName: PollDTO.entityName)
        PollDTO.applyPrefetchingState(to: request)
        request.predicate = NSPredicate(format: "ANY queries.queryHash == %@", query.queryHash)

        var sortDescriptors = query.sort.compactMap { sorting -> NSSortDescriptor? in
            switch sorting.key {
            case .createdAt:
                return NSSortDescriptor(keyPath: \PollDTO.createdAt, ascending: sorting.isAscending)
            case .id:
                return NSSortDescriptor(keyPath: \PollDTO.id, ascending: sorting.isAscending)
            case .isClosed:
                return NSSortDescriptor(keyPath: \PollDTO.isClosed, ascending: sorting.isAscending)
            case .name:
                return NSSortDescriptor(keyPath: \PollDTO.name, ascending: sorting.isAscending)
            case .updatedAt:
                return NSSortDescriptor(keyPath: \PollDTO.updatedAt, ascending: sorting.isAscending)
            default:
                return nil
            }
        }
        // Matches the order of the server, where `id` is descending when the other keys have different directions.
        if sortDescriptors.isEmpty {
            sortDescriptors = [NSSortDescriptor(keyPath: \PollDTO.createdAt, ascending: true)]
        }
        if !query.sort.contains(where: { $0.key == .id }) {
            sortDescriptors.append(NSSortDescriptor(keyPath: \PollDTO.id, ascending: sortDescriptors.allSatisfy(\.ascending)))
        }
        request.sortDescriptors = sortDescriptors
        return request
    }
}

extension PollDTO {
    override class func prefetchedRelationshipKeyPaths() -> [String] {
        [
            KeyPath.string(\PollDTO.createdBy),
            KeyPath.string(\PollDTO.latestVotes),
            KeyPath.string(\PollDTO.latestVotesByOption)
        ]
    }
}

extension PollDTO {
    func asModel() throws -> Poll {
        try isNotDeleted()
        
        let extraData: [String: RawJSON]
        do {
            extraData = try JSONDecoder.stream.decodeRawJSON(from: custom)
        } catch {
            log.error(
                "Failed to decode extra data for poll with id: <\(id)>, using default value instead. Error: \(error)"
            )
            extraData = [:]
        }
        
        let optionsArray = (options.array as? [PollOptionDTO]) ?? []
        let currentUserId = managedObjectContext?.currentUser?.user.id

        return try Poll(
            allowAnswers: allowAnswers,
            allowUserSuggestedOptions: allowUserSuggestedOptions,
            answersCount: answersCount,
            createdAt: createdAt.bridgeDate,
            pollDescription: pollDescription,
            enforceUniqueVote: enforceUniqueVote,
            id: id,
            name: name,
            updatedAt: updatedAt?.bridgeDate,
            voteCount: voteCount,
            extraData: extraData,
            voteCountsByOption: voteCountsByOption,
            isClosed: isClosed,
            maxVotesAllowed: maxVotesAllowed?.intValue,
            votingVisibility: votingVisibility(from: votingVisibility),
            createdBy: createdBy?.asModel(),
            latestAnswers: latestVotes
                .filter { $0.isAnswer }
                .map { try $0.asModel() }
                .sorted(by: { $0.createdAt > $1.createdAt }),
            options: optionsArray.map { try $0.asModel() },
            latestVotesByOption: latestVotesByOption.map { try $0.asModel() },
            latestVotes: latestVotesByOption
                .map(\.latestVotes)
                .joined()
                .map { try $0.asModel() }
                .sorted(by: { $0.createdAt > $1.createdAt }),
            ownVotes: latestVotes
                .filter { !$0.isAnswer && $0.user?.id == currentUserId }
                .map { try $0.asModel() },
            nameTranslations: nameTranslations?.mapKeys { TranslationLanguage(languageCode: $0) },
            descriptionTranslations: descriptionTranslations?.mapKeys { TranslationLanguage(languageCode: $0) },
            originalLanguage: originalLanguage.map { TranslationLanguage(languageCode: $0) },
            descriptionOriginalLanguage: descriptionOriginalLanguage.map { TranslationLanguage(languageCode: $0) }
        )
    }
    
    private func votingVisibility(from string: String?) -> VotingVisibility? {
        guard let string else { return nil }
        return VotingVisibility(rawValue: string)
    }
}

private extension PollPayload {
    // The vote counts of the payload can include votes of options that were removed from the poll.
    var voteCountsByCurrentOption: [String: Int] {
        let optionIds = Set(options.map(\.id))
        return voteCountsByOption.filter { optionIds.contains($0.key) }
    }

    var voteCountOfCurrentOptions: Int {
        let removedVoteCount = voteCountsByOption.values.reduce(0, +) - voteCountsByCurrentOption.values.reduce(0, +)
        return voteCount - removedVoteCount
    }
}

extension NSManagedObjectContext {
    @discardableResult
    func savePoll(payload: PollPayload, cache: PreWarmedCache?, fromEvent: Bool) throws -> PollDTO {
        let pollDto = PollDTO.loadOrCreate(pollId: payload.id, context: self, cache: cache)

        // Deleting an option changes the vote counts, so it happens before they are set from the payload.
        let optionIds = Set(payload.options.map(\.id))
        for option in pollDto.options.array as? [PollOptionDTO] ?? [] where !optionIds.contains(option.id) {
            try deletePollOption(id: option.id, pollId: payload.id)
        }

        pollDto.allowAnswers = payload.allowAnswers
        pollDto.allowUserSuggestedOptions = payload.allowUserSuggestedOptions
        pollDto.answersCount = payload.answersCount
        pollDto.createdAt = payload.createdAt.bridgeDate
        pollDto.pollDescription = payload.description
        pollDto.enforceUniqueVote = payload.enforceUniqueVote
        pollDto.name = payload.name
        pollDto.nameTranslations = I18n.translations(from: payload.nameI18n)
        pollDto.descriptionTranslations = I18n.translations(from: payload.descriptionI18n)
        pollDto.originalLanguage = I18n.originalLanguage(from: payload.nameI18n)
        pollDto.descriptionOriginalLanguage = I18n.originalLanguage(from: payload.descriptionI18n)
        pollDto.updatedAt = payload.updatedAt.bridgeDate
        pollDto.voteCount = payload.voteCountOfCurrentOptions
        pollDto.voteCountsByOption = payload.voteCountsByCurrentOption
        pollDto.isClosed = payload.isClosed ?? false
        pollDto.maxVotesAllowed = payload.maxVotesAllowed.map { NSNumber(value: $0) }
        pollDto.votingVisibility = payload.votingVisibility.rawValue
        
        if !payload.custom.isEmpty {
            pollDto.custom = try JSONEncoder.default.encode(payload.custom)
        } else {
            pollDto.custom = nil
        }
        
        if let userPayload = payload.createdBy {
            pollDto.createdBy = try saveUser(payload: userPayload, query: nil, cache: cache)
        } else {
            pollDto.createdBy = user(id: payload.createdById)
        }
        let optionDtos = try payload.options.map { payload in
            let optionDto = try savePollOption(
                payload: payload,
                pollId: payload.id,
                cache: cache
            )
            optionDto.poll = pollDto
            return optionDto
        }
        let optionDtosById = Dictionary(optionDtos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        pollDto.options = NSOrderedSet(array: optionDtos)
        for optionDto in optionDtos where payload.latestVotesByOption[optionDto.id] == nil {
            optionDto.latestVotes = []
        }
        pollDto.latestVotesByOption = try Set(
            payload.latestVotesByOption.compactMap { optionId, votesByOption in
                guard let optionDto = optionDtosById[optionId] else { return nil }
                optionDto.latestVotes = Set(
                    try votesByOption.compactMap { vote in
                        let voteDto = try savePollVote(payload: vote, query: nil, cache: cache)
                        voteDto.option = optionDto
                        voteDto.poll = pollDto
                        return voteDto
                    }
                )
                
                return optionDto
            }
        )

        pollDto.latestVotes
            .filter { $0.isAnswer }
            .forEach {
                pollDto.latestVotes.remove($0)
            }

        try payload.latestAnswers.forEach { payload in
            let answerDto = try savePollVote(payload: payload, query: nil, cache: cache)
            answerDto.poll = pollDto
        }

        if !fromEvent {
            pollDto.latestVotes
                .filter { !$0.isAnswer }
                .forEach {
                    pollDto.latestVotes.remove($0)
                }

            try payload.ownVotes.forEach { payload in
                let voteDto = try savePollVote(payload: payload, query: nil, cache: cache)
                voteDto.poll = pollDto
            }
        }

        return pollDto
    }
    
    @discardableResult
    func savePolls(payload: QueryPollsResponse, query: PollListQuery) -> [PollDTO] {
        let cache = payload.getPayloadToModelIdMappings(context: self)
        // The payload is saved like an event payload, because own votes are missing from it and the local ones have to be kept.
        let polls = payload.polls.compactMapLoggingError {
            try savePoll(payload: $0, cache: cache, fromEvent: true)
        }
        let queryDTO = PollListQueryDTO.loadOrCreate(queryHash: query.queryHash, context: self)
        if query.pagination.cursor == nil {
            queryDTO.polls = Set(polls)
        } else {
            queryDTO.polls.formUnion(polls)
        }
        return polls
    }

    func poll(id: String) throws -> PollDTO? {
        PollDTO.load(pollId: id, context: self)
    }
    
    func deletePoll(pollId: String) throws -> PollDTO? {
        guard let poll = try poll(id: pollId) else { return nil }
        delete(poll)
        return poll
    }
}
