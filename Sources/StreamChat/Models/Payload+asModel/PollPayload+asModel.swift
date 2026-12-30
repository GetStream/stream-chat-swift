//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

extension PollPayload {
    // The vote counts of the payload can include votes of options that were removed from the poll.
    var voteCountsByCurrentOption: [String: Int] {
        let optionIds = Set(options.map(\.id))
        return voteCountsByOption.filter { optionIds.contains($0.key) }
    }

    var voteCountOfCurrentOptions: Int {
        let removedVoteCount = voteCountsByOption.values.reduce(0, +) - voteCountsByCurrentOption.values.reduce(0, +)
        return voteCount - removedVoteCount
    }

    func asModel() -> Poll {
        let optionModels = options.map { $0.asModel(latestVotes: latestVotesByOption[$0.id] ?? []) }
        let optionsWithVotes = optionModels.filter { latestVotesByOption[$0.id] != nil }
        return Poll(
            allowAnswers: allowAnswers,
            allowUserSuggestedOptions: allowUserSuggestedOptions,
            answersCount: answersCount,
            createdAt: createdAt,
            pollDescription: description,
            enforceUniqueVote: enforceUniqueVote,
            id: id,
            name: name,
            updatedAt: updatedAt,
            voteCount: voteCountOfCurrentOptions,
            extraData: custom,
            voteCountsByOption: voteCountsByCurrentOption,
            isClosed: isClosed ?? false,
            maxVotesAllowed: maxVotesAllowed,
            votingVisibility: votingVisibility,
            createdBy: createdBy?.asModel(),
            latestAnswers: latestAnswers
                .map { $0.asModel() }
                .sorted(by: { $0.createdAt > $1.createdAt }),
            options: optionModels,
            latestVotesByOption: optionsWithVotes,
            latestVotes: optionsWithVotes
                .flatMap(\.latestVotes)
                .sorted(by: { $0.createdAt > $1.createdAt }),
            ownVotes: ownVotes
                .map { $0.asModel() }
                .filter { !$0.isAnswer },
            nameTranslations: I18n.translations(from: nameI18n)?.mapKeys { TranslationLanguage(languageCode: $0) },
            descriptionTranslations: I18n.translations(from: descriptionI18n)?.mapKeys { TranslationLanguage(languageCode: $0) },
            originalLanguage: I18n.originalLanguage(from: nameI18n).map { TranslationLanguage(languageCode: $0) },
            descriptionOriginalLanguage: I18n.originalLanguage(from: descriptionI18n).map { TranslationLanguage(languageCode: $0) }
        )
    }
}

extension PollOptionPayload {
    func asModel(latestVotes: [PollVotePayload]) -> PollOption {
        PollOption(
            id: id,
            text: text,
            latestVotes: latestVotes
                .map { $0.asModel() }
                .sorted(by: { $0.createdAt > $1.createdAt }),
            extraData: custom,
            translations: I18n.translations(from: textI18n)?.mapKeys { TranslationLanguage(languageCode: $0) },
            originalLanguage: I18n.originalLanguage(from: textI18n).map { TranslationLanguage(languageCode: $0) }
        )
    }
}

extension PollVotePayload {
    func asModel() -> PollVote {
        PollVote(
            id: id,
            createdAt: createdAt,
            updatedAt: updatedAt,
            pollId: pollId,
            optionId: optionId.isEmpty ? nil : optionId,
            isAnswer: isAnswer ?? false,
            answerText: answerText,
            user: user?.asModel(),
            answerTextTranslations: I18n.translations(from: answerTextI18n)?.mapKeys { TranslationLanguage(languageCode: $0) },
            originalLanguage: I18n.originalLanguage(from: answerTextI18n).map { TranslationLanguage(languageCode: $0) }
        )
    }
}
