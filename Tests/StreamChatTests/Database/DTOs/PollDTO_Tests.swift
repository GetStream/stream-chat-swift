//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import CoreData
@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class PollDTO_Tests: XCTestCase {
    var database: DatabaseContainer_Spy!

    override func setUp() {
        super.setUp()
        database = DatabaseContainer_Spy()
    }

    override func tearDown() {
        AssertAsync.canBeReleased(&database)
        database = nil
        super.tearDown()
    }

    func test_savePoll_storesAndLoadsTranslations() throws {
        let pollId = "poll_lunch"
        let currentUserId = String.unique
        try database.createCurrentUser(id: currentUserId)

        let answer = dummyPollVotePayload(
            id: "answer",
            pollId: pollId,
            answerText: "Fish, please",
            isAnswer: true,
            answerTextI18n: ["language": "en", "en_text": "Fish, please", "es_text": "Pescado, por favor"]
        )
        let payload = dummyPollPayload(
            description: "Pick one",
            id: pollId,
            name: "What's for lunch?",
            latestAnswers: [answer],
            options: [
                dummyPollOptionPayload(
                    id: "opt_soup",
                    text: "Soup",
                    textI18n: ["language": "en", "en_text": "Soup", "es_text": "Sopa"]
                )
            ],
            nameI18n: ["language": "en", "en_text": "What's for lunch?", "es_text": "¿Qué hay de almuerzo?"],
            descriptionI18n: ["language": "fr", "fr_text": "Pick one", "es_text": "Elige uno"]
        )

        try database.writeSynchronously { session in
            try session.savePoll(payload: payload, cache: nil, fromEvent: false)
        }

        let poll = try XCTUnwrap(database.readSynchronously { try $0.poll(id: pollId)?.asModel() })
        XCTAssertEqual(poll.originalLanguage, .english)
        XCTAssertEqual(poll.nameTranslations, [.english: "What's for lunch?", .spanish: "¿Qué hay de almuerzo?"])
        XCTAssertEqual(poll.descriptionOriginalLanguage, .french)
        XCTAssertEqual(poll.descriptionTranslations, [.french: "Pick one", .spanish: "Elige uno"])
        XCTAssertEqual(poll.translatedName(for: .spanish), "¿Qué hay de almuerzo?")
        XCTAssertEqual(poll.translatedDescription(for: .spanish), "Elige uno")

        let option = try XCTUnwrap(poll.options.first)
        XCTAssertEqual(option.originalLanguage, .english)
        XCTAssertEqual(option.translations, [.english: "Soup", .spanish: "Sopa"])
        XCTAssertEqual(option.translatedText(for: .spanish), "Sopa")

        let latestAnswer = try XCTUnwrap(poll.latestAnswers.first)
        XCTAssertEqual(latestAnswer.originalLanguage, .english)
        XCTAssertEqual(latestAnswer.answerTextTranslations, [.english: "Fish, please", .spanish: "Pescado, por favor"])
        XCTAssertEqual(latestAnswer.translatedAnswerText(for: .spanish), "Pescado, por favor")
    }

    func test_savePoll_whenTranslationsAreRemoved_clearsTranslations() throws {
        let pollId = String.unique
        try database.createCurrentUser(id: .unique)

        let translatedPayload = dummyPollPayload(
            id: pollId,
            name: "Lunch",
            options: [dummyPollOptionPayload(id: "option", text: "Soup", textI18n: ["language": "en", "es_text": "Sopa"])],
            nameI18n: ["language": "en", "es_text": "Almuerzo"]
        )
        let untranslatedPayload = dummyPollPayload(
            id: pollId,
            name: "Dinner",
            options: [dummyPollOptionPayload(id: "option", text: "Salad")]
        )

        try database.writeSynchronously { session in
            try session.savePoll(payload: translatedPayload, cache: nil, fromEvent: false)
        }
        try database.writeSynchronously { session in
            try session.savePoll(payload: untranslatedPayload, cache: nil, fromEvent: true)
        }

        let poll = try XCTUnwrap(database.readSynchronously { try $0.poll(id: pollId)?.asModel() })
        XCTAssertNil(poll.nameTranslations)
        XCTAssertNil(poll.originalLanguage)
        XCTAssertNil(poll.translatedName(for: .spanish))
        XCTAssertNil(poll.options.first?.translations)
        XCTAssertNil(poll.options.first?.translatedText(for: .spanish))
    }

    func test_savePoll_whenMaxVotesAllowedIsRemoved_clearsMaxVotesAllowed() throws {
        let pollId = String.unique
        try database.createCurrentUser(id: .unique)

        try database.writeSynchronously { session in
            try session.savePoll(payload: self.dummyPollPayload(id: pollId, maxVotesAllowed: 3), cache: nil, fromEvent: false)
        }
        try database.writeSynchronously { session in
            try session.savePoll(payload: self.dummyPollPayload(id: pollId, maxVotesAllowed: nil), cache: nil, fromEvent: true)
        }

        let poll = try XCTUnwrap(database.readSynchronously { try $0.poll(id: pollId)?.asModel() })
        XCTAssertNil(poll.maxVotesAllowed)
    }

    func test_savePoll_whenOptionIsRemoved_deletesOptionAndItsVotes() throws {
        let pollId = String.unique
        let currentUserId = String.unique
        try database.createCurrentUser(id: currentUserId)
        let keptOption = dummyPollOptionPayload(id: "kept", text: "Kept")
        let removedOption = dummyPollOptionPayload(id: "removed", text: "Removed")
        let keptVote = dummyPollVotePayload(id: "kept_vote", optionId: "kept", pollId: pollId, user: .dummy(userId: currentUserId))
        let removedVote = dummyPollVotePayload(id: "removed_vote", optionId: "removed", pollId: pollId, user: .dummy(userId: currentUserId))

        try database.writeSynchronously { session in
            try session.savePoll(
                payload: self.dummyPollPayload(
                    id: pollId,
                    options: [keptOption, removedOption],
                    ownVotes: [keptVote, removedVote],
                    latestVotesByOption: ["kept": [keptVote], "removed": [removedVote]]
                ),
                cache: nil,
                fromEvent: false
            )
        }
        try database.writeSynchronously { session in
            try session.savePoll(
                payload: self.dummyPollPayload(id: pollId, options: [keptOption], latestVotesByOption: ["kept": [keptVote]]),
                cache: nil,
                fromEvent: true
            )
        }

        try database.readSynchronously { session in
            let poll = try XCTUnwrap(try session.poll(id: pollId)?.asModel())
            XCTAssertEqual(poll.options.map(\.id), ["kept"])
            XCTAssertEqual(poll.ownVotes.map(\.id), ["kept_vote"])
            XCTAssertNil(try session.option(id: "removed", pollId: pollId))
            XCTAssertNil(try session.pollVote(id: "removed_vote", pollId: pollId))
        }
    }

    func test_savePoll_whenLatestVotesContainUnknownOption_ignoresTheOption() throws {
        let pollId = String.unique
        try database.createCurrentUser(id: .unique)
        let option = dummyPollOptionPayload(id: "kept", text: "Kept")
        let vote = dummyPollVotePayload(id: "vote", optionId: "unknown", pollId: pollId)

        try database.writeSynchronously { session in
            try session.savePoll(
                payload: self.dummyPollPayload(id: pollId, options: [option], latestVotesByOption: ["unknown": [vote]]),
                cache: nil,
                fromEvent: true
            )
        }

        try database.readSynchronously { session in
            let poll = try XCTUnwrap(try session.poll(id: pollId)?.asModel())
            XCTAssertEqual(poll.options.map(\.id), ["kept"])
            XCTAssertNil(try session.option(id: "unknown", pollId: pollId))
        }
    }

    func test_savePoll_whenFromEventWithoutOwnVotes_keepsOwnVotesOfRemainingOptions() throws {
        let pollId = String.unique
        let currentUserId = String.unique
        try database.createCurrentUser(id: currentUserId)
        let option = dummyPollOptionPayload(id: "option", text: "Option")
        let ownVote = dummyPollVotePayload(id: "own_vote", optionId: "option", pollId: pollId, user: .dummy(userId: currentUserId))
        let initialPoll = dummyPollPayload(id: pollId, options: [option], ownVotes: [ownVote])
        let updatedPoll = dummyPollPayload(id: pollId, name: "Updated", options: [option])

        try database.writeSynchronously { session in
            try session.savePoll(payload: initialPoll, cache: nil, fromEvent: false)
        }
        try database.writeSynchronously { session in
            try session.savePoll(payload: updatedPoll, cache: nil, fromEvent: true)
        }

        let poll = try XCTUnwrap(database.readSynchronously { try $0.poll(id: pollId)?.asModel() })
        XCTAssertEqual(poll.name, "Updated")
        XCTAssertEqual(poll.ownVotes.map(\.id), ["own_vote"])
    }

    func test_savePoll_whenOwnVoteHasNoUser_keepsOwnVote() throws {
        let pollId = String.unique
        let currentUserId = String.unique
        try database.createCurrentUser(id: currentUserId)
        let option = dummyPollOptionPayload(id: "option")
        let ownVote = dummyPollVotePayload(id: "own_vote", optionId: "option", pollId: pollId, user: .dummy(userId: currentUserId))
        let voteWithoutUser = dummyPollVotePayload(id: "own_vote", optionId: "option", pollId: pollId, user: nil)
        let poll = dummyPollPayload(id: pollId, options: [option], ownVotes: [ownVote], latestVotesByOption: ["option": [ownVote]])
        let anonymousPoll = dummyPollPayload(
            id: pollId,
            options: [option],
            latestVotesByOption: ["option": [voteWithoutUser]],
            votingVisibility: .anonymous
        )

        try savePoll(poll, fromEvent: false)
        try savePoll(anonymousPoll, fromEvent: true)

        XCTAssertEqual(try loadPoll(id: pollId).ownVotes.map(\.id), ["own_vote"])
    }

    func test_savePoll_whenOwnAnswerHasNoUser_keepsUserOfAnswer() throws {
        let pollId = String.unique
        let currentUserId = String.unique
        try database.createCurrentUser(id: currentUserId)
        let ownAnswer = dummyPollVotePayload(id: "answer", pollId: pollId, answerText: "Fish", isAnswer: true, user: .dummy(userId: currentUserId))
        let answerWithoutUser = dummyPollVotePayload(id: "answer", pollId: pollId, answerText: "Fish", isAnswer: true, user: nil)

        try savePoll(dummyPollPayload(id: pollId, latestAnswers: [ownAnswer]), fromEvent: false)
        try savePoll(dummyPollPayload(id: pollId, latestAnswers: [answerWithoutUser], votingVisibility: .anonymous), fromEvent: true)

        XCTAssertEqual(try loadPoll(id: pollId).latestAnswers.map(\.user?.id), [currentUserId])
    }

    func test_savePoll_whenVotesOfOtherUsersHaveNoUser_clearsTheirUsers() throws {
        let pollId = String.unique
        try database.createCurrentUser(id: .unique)
        let option = dummyPollOptionPayload(id: "option")
        let vote = dummyPollVotePayload(id: "vote", optionId: "option", pollId: pollId)
        let answer = dummyPollVotePayload(id: "answer", pollId: pollId, answerText: "Fish", isAnswer: true)
        let voteWithoutUser = dummyPollVotePayload(id: "vote", optionId: "option", pollId: pollId, user: nil)
        let answerWithoutUser = dummyPollVotePayload(id: "answer", pollId: pollId, answerText: "Fish", isAnswer: true, user: nil)
        let poll = dummyPollPayload(id: pollId, latestAnswers: [answer], options: [option], latestVotesByOption: ["option": [vote]])
        let anonymousPoll = dummyPollPayload(
            id: pollId,
            latestAnswers: [answerWithoutUser],
            options: [option],
            latestVotesByOption: ["option": [voteWithoutUser]],
            votingVisibility: .anonymous
        )

        try savePoll(poll, fromEvent: false)
        try savePoll(anonymousPoll, fromEvent: true)

        let savedPoll = try loadPoll(id: pollId)
        XCTAssertEqual(savedPoll.latestVotes.map(\.id), ["vote"])
        XCTAssertEqual(savedPoll.latestVotes.compactMap(\.user), [])
        XCTAssertEqual(savedPoll.latestAnswers.map(\.id), ["answer"])
        XCTAssertEqual(savedPoll.latestAnswers.compactMap(\.user), [])
    }

    func test_savePoll_whenOptionHasNoLatestVotes_clearsVotesOfOptionAndKeepsOwnVotes() throws {
        let pollId = String.unique
        let currentUserId = String.unique
        try database.createCurrentUser(id: currentUserId)
        let option = dummyPollOptionPayload(id: "option")
        let ownVote = dummyPollVotePayload(id: "own_vote", optionId: "option", pollId: pollId, user: .dummy(userId: currentUserId))
        let otherVote = dummyPollVotePayload(id: "other_vote", optionId: "option", pollId: pollId)
        let poll = dummyPollPayload(
            id: pollId,
            options: [option],
            ownVotes: [ownVote],
            latestVotesByOption: ["option": [ownVote, otherVote]]
        )

        try savePoll(poll, fromEvent: false)
        try savePoll(dummyPollPayload(id: pollId, options: [option], votingVisibility: .anonymous), fromEvent: true)

        let savedPoll = try loadPoll(id: pollId)
        XCTAssertEqual(savedPoll.options.map(\.id), ["option"])
        XCTAssertEqual(savedPoll.options.flatMap(\.latestVotes), [])
        XCTAssertEqual(savedPoll.latestVotes, [])
        XCTAssertEqual(savedPoll.ownVotes.map(\.id), ["own_vote"])
        XCTAssertEqual(savedPoll.ownVotes.map(\.optionId), ["option"])
    }

    func test_savePoll_whenVoteCountsContainRemovedOption_ignoresItsVotes() throws {
        let pollId = String.unique
        try database.createCurrentUser(id: .unique)
        let options = [dummyPollOptionPayload(id: "kept"), dummyPollOptionPayload(id: "removed")]
        let voteCounts = ["kept": 3, "removed": 5]
        let poll = dummyPollPayload(id: pollId, voteCount: 8, options: options, voteCountsByOption: voteCounts)
        let updatedPoll = dummyPollPayload(
            id: pollId,
            voteCount: 8,
            options: [options[0]],
            voteCountsByOption: voteCounts,
            isClosed: true
        )

        try savePoll(poll, fromEvent: false)
        try savePoll(updatedPoll, fromEvent: true)

        let savedPoll = try loadPoll(id: pollId)
        XCTAssertEqual(savedPoll.options.map(\.id), ["kept"])
        XCTAssertEqual(savedPoll.voteCount, 3)
        XCTAssertEqual(savedPoll.voteCountsByOption, ["kept": 3])
        XCTAssertTrue(savedPoll.isOptionWinner(savedPoll.options[0]))
    }

    func test_saveMessage_whenPollOptionIsRemoved_deletesOption() throws {
        let cid = ChannelId.unique
        let pollId = String.unique
        let messageId = MessageId.unique
        try database.createCurrentUser(id: .unique)
        try database.createChannel(cid: cid, withMessages: false)
        let options = [dummyPollOptionPayload(id: "kept"), dummyPollOptionPayload(id: "removed")]
        let polls = [dummyPollPayload(id: pollId, options: options), dummyPollPayload(id: pollId, options: [options[0]])]

        for poll in polls {
            try database.writeSynchronously { session in
                try session.saveMessage(payload: .dummy(messageId: messageId, cid: cid, poll: poll), syncOwnReactions: false, skipDraftUpdate: false, cache: nil)
            }
        }

        try database.readSynchronously { session in
            let message = try XCTUnwrap(session.message(id: messageId)?.asModel())
            XCTAssertEqual(message.poll?.options.map(\.id), ["kept"])
            XCTAssertNil(try session.option(id: "removed", pollId: pollId))
        }
    }

    func test_savePollVote_storesAndLoadsAnswerTranslations() throws {
        let pollId = String.unique
        try database.createCurrentUser(id: .unique)
        let vote = dummyPollVotePayload(
            id: "answer",
            pollId: pollId,
            answerText: "Bonjour",
            isAnswer: true,
            answerTextI18n: ["language": "fr", "fr_text": "Bonjour", "en_text": "Hello"]
        )

        try database.writeSynchronously { session in
            try session.savePoll(payload: self.dummyPollPayload(id: pollId), cache: nil)
            try session.savePollVote(payload: vote, query: nil, cache: nil)
        }

        let loadedVote = try XCTUnwrap(database.readSynchronously { try $0.pollVote(id: "answer", pollId: pollId)?.asModel() })
        XCTAssertEqual(loadedVote.originalLanguage, .french)
        XCTAssertEqual(loadedVote.answerTextTranslations, [.french: "Bonjour", .english: "Hello"])
        XCTAssertEqual(loadedVote.translatedAnswerText(for: .english), "Hello")
        XCTAssertNil(loadedVote.translatedAnswerText(for: .french))
    }

    // MARK: - Poll lists

    func test_savePolls_whenFirstPage_replacesTheListedPolls() throws {
        let query = PollListQuery()
        try savePolls(ids: ["a", "b"], query: query)

        try savePolls(ids: ["b", "c"], query: query)

        XCTAssertEqual(Set(try loadPollIds(query: query)), ["b", "c"])
        XCTAssertEqual(try loadPoll(id: "a").id, "a")
    }

    func test_savePolls_whenNextPage_addsToTheListedPolls() throws {
        let query = PollListQuery()
        var nextPageQuery = query
        nextPageQuery.pagination = Pagination(pageSize: 2, cursor: "cursor")
        try savePolls(ids: ["a", "b"], query: query)

        try savePolls(ids: ["b", "c"], query: nextPageQuery)

        XCTAssertEqual(Set(try loadPollIds(query: query)), ["a", "b", "c"])
    }

    func test_pollListFetchRequest_excludesPollsOfOtherQueries() throws {
        let query = PollListQuery()
        let otherQuery = PollListQuery(filter: .equal(.isClosed, to: true))
        try savePoll(dummyPollPayload(id: "unrelated"), fromEvent: false)
        try savePolls(ids: ["a", "b"], query: query)
        try savePolls(ids: ["b", "c"], query: otherQuery)

        XCTAssertEqual(Set(try loadPollIds(query: query)), ["a", "b"])
        XCTAssertEqual(Set(try loadPollIds(query: otherQuery)), ["b", "c"])
    }

    func test_pollListFetchRequest_sortsPolls() throws {
        let dates = [100, 200, 300, 400].map { Date(timeIntervalSince1970: $0) }
        let polls = [
            dummyPollPayload(createdAt: dates[0], id: "1", name: "B", updatedAt: dates[2], isClosed: true),
            dummyPollPayload(createdAt: dates[1], id: "2", name: "C", updatedAt: dates[0], isClosed: false),
            dummyPollPayload(createdAt: dates[1], id: "3", name: "A", updatedAt: dates[1], isClosed: true),
            dummyPollPayload(createdAt: dates[1], id: "4", name: "D", updatedAt: dates[3], isClosed: true)
        ]
        let expectedIds: [([Sorting<PollListSortingKey>], [String])] = [
            ([], ["1", "2", "3", "4"]),
            ([.init(key: .createdAt, isAscending: true)], ["1", "2", "3", "4"]),
            ([.init(key: .createdAt, isAscending: false)], ["4", "3", "2", "1"]),
            ([.init(key: .id, isAscending: true)], ["1", "2", "3", "4"]),
            ([.init(key: .isClosed, isAscending: true)], ["2", "1", "3", "4"]),
            ([.init(key: .isClosed, isAscending: true), .init(key: .createdAt, isAscending: false)], ["2", "4", "3", "1"]),
            ([.init(key: .isClosed, isAscending: true), .init(key: .id, isAscending: false)], ["2", "4", "3", "1"]),
            ([.init(key: .isClosed, isAscending: true), .init(key: .name, isAscending: false)], ["2", "4", "1", "3"]),
            ([.init(key: .name, isAscending: true)], ["3", "1", "2", "4"]),
            ([.init(key: .updatedAt, isAscending: true)], ["2", "3", "1", "4"]),
            ([.init(key: .init(rawValue: "unknown"), isAscending: false)], ["1", "2", "3", "4"]),
            ([.init(key: .init(rawValue: "unknown"), isAscending: false), .init(key: .name, isAscending: true)], ["3", "1", "2", "4"])
        ]

        for (sort, ids) in expectedIds {
            let query = PollListQuery(sort: sort)
            try savePolls(polls, query: query)

            XCTAssertEqual(try loadPollIds(query: query), ids, "\(sort)")
        }
    }

    func test_savePolls_keepsOwnVotes() throws {
        let currentUserId = String.unique
        try database.createCurrentUser(id: currentUserId)
        let option = dummyPollOptionPayload(id: "option")
        let ownVote = dummyPollVotePayload(id: "own_vote", optionId: "option", pollId: "poll", user: .dummy(userId: currentUserId))
        try savePoll(dummyPollPayload(id: "poll", options: [option], ownVotes: [ownVote]), fromEvent: false)

        try savePolls([dummyPollPayload(id: "poll", name: "Updated", options: [option])], query: PollListQuery())

        let poll = try loadPoll(id: "poll")
        XCTAssertEqual(poll.name, "Updated")
        XCTAssertEqual(poll.ownVotes.map(\.id), ["own_vote"])
    }

    func test_savePolls_whenAPollCannotBeSaved_listsTheOthers() throws {
        let query = PollListQuery()
        let answerOfUnknownPoll = dummyPollVotePayload(pollId: "unknown", isAnswer: true)

        try savePolls([dummyPollPayload(id: "invalid", latestAnswers: [answerOfUnknownPoll]), dummyPollPayload(id: "valid")], query: query)

        XCTAssertEqual(try loadPollIds(query: query), ["valid"])
    }

    func test_savePolls_whenThePollCreatorIsUnknown_listsThePollWithoutTheCreator() throws {
        let query = PollListQuery()

        try savePolls([dummyPollPayload(createdById: "unknown", id: "a", user: nil), dummyPollPayload(id: "b")], query: query)

        XCTAssertEqual(Set(try loadPollIds(query: query)), ["a", "b"])
        XCTAssertNil(try loadPoll(id: "a").createdBy)
    }

    func test_savePolls_whenThePayloadHasNoCreator_linksTheStoredUser() throws {
        try database.writeSynchronously { session in
            try session.saveUser(payload: .dummy(userId: "creator"))
        }

        try savePolls([dummyPollPayload(createdById: "creator", id: "a", user: nil)], query: PollListQuery())

        XCTAssertEqual(try loadPoll(id: "a").createdBy?.id, "creator")
    }

    func test_saveEvent_whenPollUpdatedAfterItWasDeleted_doesNotListThePollAgain() throws {
        let query = PollListQuery()
        try savePolls(ids: ["a", "b"], query: query)
        let poll = dummyPollPayload(id: "a")

        try database.writeSynchronously { session in
            try session.saveEvent(event: .typePollDeletedEvent(PollDeletedEventDTO(createdAt: .unique, poll: poll)))
        }
        try database.writeSynchronously { session in
            try session.saveEvent(event: .typePollUpdatedEvent(PollUpdatedEventDTO(createdAt: .unique, poll: poll)))
        }

        XCTAssertEqual(try loadPollIds(query: query), ["b"])
    }

    func test_saveEvent_whenPollDeleted_removesThePollFromLists() throws {
        let query = PollListQuery()
        try savePolls(ids: ["a", "b"], query: query)

        try database.writeSynchronously { session in
            try session.saveEvent(event: .typePollDeletedEvent(PollDeletedEventDTO(createdAt: .unique, poll: self.dummyPollPayload(id: "a"))))
        }

        XCTAssertEqual(try loadPollIds(query: query), ["b"])
    }

    func test_deletePoll_keepsTheQueryAndItsOtherPolls() throws {
        let query = PollListQuery()
        try savePolls(ids: ["a", "b"], query: query)

        try database.writeSynchronously { session in
            _ = try session.deletePoll(pollId: "a")
        }

        try database.readSynchronously { session in
            let context = try XCTUnwrap(session as? NSManagedObjectContext)
            let queryDTO = try XCTUnwrap(PollListQueryDTO.load(queryHash: query.queryHash, context: context))
            XCTAssertEqual(queryDTO.polls.map(\.id), ["b"])
        }
    }

    func test_pollListObserver_whenStoredPollIsLinkedLater_isNotified() throws {
        let query = PollListQuery()
        try savePoll(dummyPollPayload(id: "poll"), fromEvent: false)
        let observer = StateLayerDatabaseObserver<ListResult, Poll, PollDTO>(
            database: database,
            fetchRequest: PollDTO.pollListFetchRequest(query: query),
            itemCreator: { try $0.asModel() },
            itemReuseKeyPaths: (\Poll.id, \PollDTO.id)
        )
        let notified = expectation(description: "observer is notified")
        let initialPolls = try observer.startObserving(onContextDidChange: { polls, _ in
            XCTAssertEqual(polls.map(\.id), ["poll"])
            notified.fulfill()
        })
        XCTAssertEqual(initialPolls, [])

        try savePolls(ids: ["poll"], query: query)

        wait(for: [notified], timeout: defaultTimeout)
    }

    // MARK: - Helpers

    private func savePolls(ids: [String], query: PollListQuery) throws {
        try savePolls(ids.map { dummyPollPayload(id: $0) }, query: query)
    }

    private func savePolls(_ payloads: [PollPayload], query: PollListQuery) throws {
        try database.writeSynchronously { session in
            session.savePolls(payload: QueryPollsResponse(polls: payloads), query: query)
        }
    }

    private func loadPollIds(query: PollListQuery) throws -> [String] {
        try database.readSynchronously { session in
            let context = try XCTUnwrap(session as? NSManagedObjectContext)
            return try context.fetch(PollDTO.pollListFetchRequest(query: query)).map(\.id)
        }
    }

    private func savePoll(_ payload: PollPayload, fromEvent: Bool) throws {
        try database.writeSynchronously { session in
            try session.savePoll(payload: payload, cache: nil, fromEvent: fromEvent)
        }
    }

    private func loadPoll(id: String) throws -> Poll {
        try XCTUnwrap(database.readSynchronously { try $0.poll(id: id)?.asModel() })
    }
}
