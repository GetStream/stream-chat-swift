//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

import CoreData
@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class MessageDTO_Tests: XCTestCase {
    var database: DatabaseContainer!

    override func setUp() {
        super.setUp()
        database = DatabaseContainer_Spy()
    }

    override func tearDown() {
        AssertAsync.canBeReleased(&database)
        database = nil
        super.tearDown()
    }

    // MARK: - saveMessage

    func test_saveMessage_messageSentByAnotherUser_hasNoReads() throws {
        // GIVEN
        let anotherUser: UserPayload = .dummy(userId: .unique)
        let anotherUserMember: MemberPayload = .dummy(user: anotherUser)
        let anotherUserMessage: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: anotherUser.id,
            createdAt: .init()
        )
        let anotherUserRead: ChannelReadPayload = .init(
            user: anotherUser,
            lastReadAt: anotherUserMessage.createdAt,
            lastReadMessageId: .unique,
            unreadMessagesCount: 0
        )

        let currentUser: CurrentUserPayload = .dummy(userId: .unique, role: .user)
        let currentUserMember: MemberPayload = .dummy(user: .dummy(userId: currentUser.id))
        let currentUserRead: ChannelReadPayload = .init(
            user: .dummy(userId: currentUser.id),
            lastReadAt: anotherUserMessage.createdAt.addingTimeInterval(10),
            lastReadMessageId: .unique,
            unreadMessagesCount: 0
        )

        let channelPayload: ChannelPayload = .dummy(
            channel: .dummy(),
            members: [
                currentUserMember,
                anotherUserMember
            ],
            membership: currentUserMember,
            channelReads: [
                currentUserRead,
                anotherUserRead
            ]
        )

        // WHEN
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)

            let channel = try session.saveChannel(payload: channelPayload)

            try session.saveMessage(
                payload: anotherUserMessage,
                channelDTO: channel,
                syncOwnReactions: false,
                cache: nil
            )
        }

        let message = try XCTUnwrap(
            database.viewContext.message(id: anotherUserMessage.id)?.asModel()
        )

        // THEN:
        //
        // For messages from other users reads are always empty.
        XCTAssertTrue(message.readBy.isEmpty)
        XCTAssertEqual(message.readByCount, 0)
    }

    func test_saveMessage_messageSentByCurrentUser_hasReadsFromOtherMembers() throws {
        // GIVEN
        let currentUser: CurrentUserPayload = .dummy(userId: .unique, role: .user)
        let currentUserMember: MemberPayload = .dummy(user: .dummy(userId: currentUser.id))
        let currentUserMessage: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: currentUser.id,
            createdAt: .init()
        )
        let currentUserRead: ChannelReadPayload = .init(
            user: .dummy(userId: currentUser.id),
            lastReadAt: currentUserMessage.createdAt,
            lastReadMessageId: .unique,
            unreadMessagesCount: 0
        )

        let member1ReadEarlierOwnMessage: ChannelReadPayload = .init(
            user: .dummy(userId: .unique),
            lastReadAt: currentUserMessage.createdAt.addingTimeInterval(-10),
            lastReadMessageId: .unique,
            unreadMessagesCount: 0
        )
        let member2ReadAtOwnMessage: ChannelReadPayload = .init(
            user: .dummy(userId: .unique),
            lastReadAt: currentUserMessage.createdAt.addingTimeInterval(2),
            lastReadMessageId: .unique,
            unreadMessagesCount: 0
        )
        let member3ReadLaterOwnMessage: ChannelReadPayload = .init(
            user: .dummy(userId: .unique),
            lastReadAt: currentUserMessage.createdAt.addingTimeInterval(10),
            lastReadMessageId: .unique,
            unreadMessagesCount: 0
        )

        let channelPayload: ChannelPayload = .dummy(
            channel: .dummy(),
            members: [
                currentUserMember,
                .dummy(user: member1ReadEarlierOwnMessage.user),
                .dummy(user: member2ReadAtOwnMessage.user),
                .dummy(user: member3ReadLaterOwnMessage.user)
            ],
            membership: currentUserMember,
            channelReads: [
                currentUserRead,
                member1ReadEarlierOwnMessage,
                member2ReadAtOwnMessage,
                member3ReadLaterOwnMessage
            ]
        )

        // WHEN
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)

            let channel = try session.saveChannel(payload: channelPayload)

            try session.saveMessage(
                payload: currentUserMessage,
                channelDTO: channel,
                syncOwnReactions: false,
                cache: nil
            )
        }

        let message = try XCTUnwrap(
            database.viewContext.message(id: currentUserMessage.id)?.asModel()
        )

        // THEN:
        //
        // Assert own message contains reads from other members that
        // happened later message creation exluding own channel read.
        let expectedReadBy: Set = [
            member2ReadAtOwnMessage.user.id,
            member3ReadLaterOwnMessage.user.id
        ]
        XCTAssertEqual(Set(message.readBy.map(\.id)), expectedReadBy)
        XCTAssertEqual(message.readByCount, expectedReadBy.count)
    }

    // This is required because FRC can report a deletion when inserting a message which already exists
    // in the FRC data because it thinks it is a duplicated.
    func test_saveMessage_whenMessageAlreadyInParentReplies_shouldNotReportChangesInFRC() throws {
        let channelPayload: ChannelPayload = .dummy(
            channel: .dummy()
        )

        let currentUser: CurrentUserPayload = .dummy(userId: .unique, role: .user)
        let parentId = MessageId.unique
        let duplicatedMessageId = MessageId.unique
        let duplicatedMessage = MessagePayload.dummy(
            messageId: duplicatedMessageId,
            parentId: parentId,
            text: "test"
        )

        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)

            let channel = try session.saveChannel(payload: channelPayload)

            // Save reply
            let reply = try session.saveMessage(
                payload: duplicatedMessage,
                channelDTO: channel,
                syncOwnReactions: false,
                cache: nil
            )

            // Save parent message and insert to replies
            let parentMessage = try session.saveMessage(
                payload: .dummy(messageId: parentId),
                channelDTO: channel,
                syncOwnReactions: false,
                cache: nil
            )
            parentMessage.replies.insert(reply)
        }

        let exp = expectation(description: "FRC should not report any changes")
        exp.isInverted = true
        var changes: [ListChange<ChatMessage>] = []
        let observer = try createMessagesFRC(for: channelPayload) { newChanges in
            changes += newChanges
            exp.fulfill()
        }

        try database.writeSynchronously { session in
            let channel = try XCTUnwrap(session.channel(cid: channelPayload.channel.cid))

            // Save the same reply
            try session.saveMessage(
                payload: duplicatedMessage,
                channelDTO: channel,
                syncOwnReactions: false,
                cache: nil
            )
        }

        waitForExpectations(timeout: defaultTimeout)
        XCTAssertEqual(1, observer.items.count)
    }

    func test_saveMessage_whenMessageNotInParentReplies_shouldReportChangesInFRC() throws {
        let channelPayload: ChannelPayload = .dummy(
            channel: .dummy()
        )

        let currentUser: CurrentUserPayload = .dummy(userId: .unique, role: .user)
        let parentId = MessageId.unique
        let messageId = MessageId.unique
        let message = MessagePayload.dummy(
            messageId: messageId,
            parentId: parentId
        )
        let anotherMessage = MessagePayload.dummy(parentId: parentId)

        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)

            let channel = try session.saveChannel(payload: channelPayload)

            // Save reply
            let reply = try session.saveMessage(
                payload: message,
                channelDTO: channel,
                syncOwnReactions: false,
                cache: nil
            )

            // Save parent message and insert to replies
            let parentMessage = try session.saveMessage(
                payload: .dummy(messageId: parentId),
                channelDTO: channel,
                syncOwnReactions: false,
                cache: nil
            )
            parentMessage.replies.insert(reply)
        }

        let exp = expectation(description: "FRC should report changes")
        var changes: [ListChange<ChatMessage>] = []
        let observer = try createMessagesFRC(for: channelPayload) { newChanges in
            changes += newChanges
            exp.fulfill()
        }

        try database.writeSynchronously { session in
            let channel = try XCTUnwrap(session.channel(cid: channelPayload.channel.cid))

            // Save another reply
            try session.saveMessage(
                payload: anotherMessage,
                channelDTO: channel,
                syncOwnReactions: false,
                cache: nil
            )
        }

        waitForExpectations(timeout: defaultTimeout)

        let parentMessage = try XCTUnwrap(database.viewContext.message(id: parentId))
        XCTAssertEqual(parentMessage.replies.count, 2)
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(1, observer.items.count)
    }

    // This is required because FRC can report a deletion when inserting a message which already exists
    // in the FRC data because it thinks it is a duplicated.
    func test_saveMessage_whenQuotedMessageAlreadyExists_shouldNotReportChangesForQuotedMessageInFRC() throws {
        let channelPayload: ChannelPayload = .dummy(
            channel: .dummy()
        )

        let currentUser: CurrentUserPayload = .dummy(userId: .unique, role: .user)
        let quotedMessageId = MessageId.unique
        let quotedMessage = MessagePayload.dummy(messageId: quotedMessageId)
        let messageId = MessageId.unique
        let message = MessagePayload.dummy(
            messageId: messageId,
            quotedMessageId: quotedMessageId,
            quotedMessage: quotedMessage
        )

        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)

            let channel = try session.saveChannel(payload: channelPayload)

            // Save quotedMessage
            try session.saveMessage(
                payload: quotedMessage,
                channelDTO: channel,
                syncOwnReactions: false,
                cache: nil
            )

            // Save message with quoted message
            try session.saveMessage(
                payload: message,
                channelDTO: channel,
                syncOwnReactions: false,
                cache: nil
            )
        }

        let exp = expectation(description: "FRC should not report changes for quoted message")
        var changes: [ListChange<ChatMessage>] = []
        let observer = try createMessagesFRC(for: channelPayload) { newChanges in
            changes += newChanges
            exp.fulfill()
        }

        try database.writeSynchronously { session in
            let channel = try XCTUnwrap(session.channel(cid: channelPayload.channel.cid))

            // Save message again
            try session.saveMessage(
                payload: message,
                channelDTO: channel,
                syncOwnReactions: false,
                cache: nil
            )
        }

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertEqual(changes.count, 1)
        XCTAssertNil(changes.first { $0.item.id == quotedMessageId })
        XCTAssertEqual(2, observer.items.count)
    }

    func test_saveMessage_whenQuotedMessageDoesNotExist_shouldReportChangesForQuotedMessageInFRC() throws {
        let channelPayload: ChannelPayload = .dummy(
            channel: .dummy()
        )

        let currentUser: CurrentUserPayload = .dummy(userId: .unique, role: .user)
        let quotedMessageId = MessageId.unique
        let quotedMessage = MessagePayload.dummy(messageId: quotedMessageId)
        let messageId = MessageId.unique
        let message = MessagePayload.dummy(
            messageId: messageId,
            quotedMessageId: quotedMessageId,
            quotedMessage: quotedMessage
        )

        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)
            try session.saveChannel(payload: channelPayload)
        }

        let exp = expectation(description: "FRC should report changes for quoted message")
        var changes: [ListChange<ChatMessage>] = []
        let observer = try createMessagesFRC(for: channelPayload) { newChanges in
            changes += newChanges
            exp.fulfill()
        }

        try database.writeSynchronously { session in
            let channel = try XCTUnwrap(session.channel(cid: channelPayload.channel.cid))

            // Save message with quoted message which is not yet in DB
            try session.saveMessage(
                payload: message,
                channelDTO: channel,
                syncOwnReactions: false,
                cache: nil
            )
        }

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertEqual(changes.count, 2)
        XCTAssertNotNil(changes.first { $0.item.id == quotedMessageId })
        XCTAssertEqual(2, observer.items.count)
    }

    func test_numberOfReads() {
        let context = database.viewContext

        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let channelReadsCount = 5

        let message = MessageDTO.loadOrCreate(id: messageId, context: context, cache: nil)
        for _ in 0..<channelReadsCount {
            let read = ChannelReadDTO.loadOrCreate(cid: cid, userId: .unique, context: context, cache: nil)
            message.reads.insert(read)
        }

        XCTAssertEqual(
            MessageDTO.numberOfReads(for: messageId, context: context),
            channelReadsCount
        )
    }

    func test_messagePayload_enhancedMentions_areStoredAndLoadedAndSerialized() throws {
        let messageId: MessageId = .unique
        let channelId: ChannelId = .unique

        try database.createCurrentUser()
        try database.createChannel(cid: channelId, withMessages: false)

        let backendSupport = UserGroup.dummy(id: "backendsupport", name: "Backend Support")
        let engineering = UserGroup.dummy(id: "engineering", name: "Engineering")
        let messagePayload: MessagePayload = .dummy(
            messageId: messageId,
            authorUserId: .unique,
            cid: channelId,
            mentionedHere: true,
            mentionedChannel: true,
            mentionedGroups: [backendSupport, engineering],
            mentionedRoles: ["admin"]
        )

        try database.writeSynchronously { session in
            try session.saveMessage(payload: messagePayload, syncOwnReactions: true, cache: nil)
        }

        // Verify the model exposes the fields
        let loadedMessage: ChatMessage = try XCTUnwrap(
            database.viewContext.message(id: messageId)?.asModel()
        )
        XCTAssertTrue(loadedMessage.mentionedHere)
        XCTAssertTrue(loadedMessage.mentionedChannel)
        XCTAssertEqual(
            loadedMessage.mentionedGroups,
            [backendSupport, engineering]
        )
        XCTAssertEqual(loadedMessage.mentionedRoles, ["admin"])

        // Verify the request body re-serializes the group ids
        let requestBody: MessageRequest = try database.readSynchronously { session in
            let messageDTO = try XCTUnwrap(session.message(id: messageId))
            return messageDTO.asMessageRequest()
        }
        XCTAssertEqual(requestBody.mentionedHere, true)
        XCTAssertEqual(requestBody.mentionedChannel, true)
        XCTAssertEqual(requestBody.mentionedGroupIds, ["backendsupport", "engineering"])
        XCTAssertEqual(requestBody.mentionedRoles, ["admin"])
    }

    func test_messagePayload_isStoredAndLoadedFromDB() throws {
        let userId: UserId = .unique
        let messageId: MessageId = .unique
        let channelId: ChannelId = .unique

        let channelPayload: ChannelDetailPayload = .dummy(cid: channelId)

        let quotedMessagePayload: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: userId,
            extraData: ["k1": .string("v1")],
            createdAt: max(channelPayload.lastMessageAt ?? channelPayload.createdAt, channelPayload.createdAt) + 1,
            cid: channelId
        )

        let messagePayload: MessagePayload = .dummy(
            messageId: messageId,
            quotedMessageId: quotedMessagePayload.id,
            quotedMessage: quotedMessagePayload,
            authorUserId: userId,
            extraData: ["k2": .string("v2")],
            latestReactions: [
                .dummy(messageId: messageId, user: UserPayload.dummy(userId: .unique))
            ],
            ownReactions: [
                .dummy(messageId: messageId, user: UserPayload.dummy(userId: userId))
            ],
            createdAt: max(channelPayload.lastMessageAt ?? channelPayload.createdAt, channelPayload.createdAt) + 2,
            cid: channelId,
            pinned: true,
            pinnedByUserId: .unique,
            pinnedAt: .unique,
            pinExpires: .unique,
            isShadowed: true,
            reactionGroups: [
                "love": .init(
                    count: 2,
                    firstReactionAt: .unique,
                    lastReactionAt: .unique,
                    sumScores: 2
                ),
                "like": .init(
                    count: 1,
                    firstReactionAt: .unique,
                    lastReactionAt: .unique,
                    sumScores: 1
                )
            ],
            translations: [.english: .unique],
            originalLanguage: "es",
            messageTextUpdatedAt: .unique
        )

        try! database.writeSynchronously { session in
            try! session.saveChannel(payload: channelPayload, query: nil, cache: nil)
            try! session.saveMessage(payload: messagePayload, syncOwnReactions: true, cache: nil)
        }

        // Load the channel from the db and check the fields are correct
        var loadedChannel: ChatChannel? {
            try? database.viewContext.channel(cid: channelId)?.asModel()
        }

        // Load the message from the db and check the fields are correct
        var loadedMessage: MessageDTO? {
            database.viewContext.message(id: messageId)
        }

        // Load the message reactions from the db
        var loadedReactions: Set<MessageReactionDTO> {
            let request = NSFetchRequest<MessageReactionDTO>(entityName: MessageReactionDTO.entityName)
            request.predicate = .init(format: "message.id == %@", messageId)
            return Set(try! database.viewContext.fetch(request))
        }

        // Channel details
        XCTAssertEqual(channelId, loadedChannel?.cid)
        XCTAssertEqual(channelPayload.name, loadedChannel?.name)
        XCTAssertEqual(channelPayload.imageURL, loadedChannel?.imageURL)
        XCTAssertEqual(channelPayload.memberCount, loadedChannel?.memberCount)
        XCTAssertEqual(channelPayload.extraData, loadedChannel?.extraData)
        XCTAssertEqual(channelPayload.type, loadedChannel?.type.rawValue)
        XCTAssertNearlySameDate(loadedChannel?.lastMessageAt, messagePayload.createdAt)
        XCTAssertNearlySameDate(channelPayload.createdAt, loadedChannel?.createdAt)
        XCTAssertNearlySameDate(channelPayload.updatedAt, loadedChannel?.updatedAt)
        XCTAssertNearlySameDate(channelPayload.deletedAt, loadedChannel?.deletedAt)

        // Config
        XCTAssertEqual(channelPayload.config.reactionsEnabled, loadedChannel?.config.reactionsEnabled)
        XCTAssertEqual(channelPayload.config.typingEventsEnabled, loadedChannel?.config.typingEventsEnabled)
        XCTAssertEqual(channelPayload.config.readEventsEnabled, loadedChannel?.config.readEventsEnabled)
        XCTAssertEqual(channelPayload.config.connectEventsEnabled, loadedChannel?.config.connectEventsEnabled)
        XCTAssertEqual(channelPayload.config.uploadsEnabled, loadedChannel?.config.uploadsEnabled)
        XCTAssertEqual(channelPayload.config.repliesEnabled, loadedChannel?.config.repliesEnabled)
        XCTAssertEqual(channelPayload.config.quotesEnabled, loadedChannel?.config.quotesEnabled)
        XCTAssertEqual(channelPayload.config.searchEnabled, loadedChannel?.config.searchEnabled)
        XCTAssertEqual(channelPayload.config.mutesEnabled, loadedChannel?.config.mutesEnabled)
        XCTAssertEqual(channelPayload.config.urlEnrichmentEnabled, loadedChannel?.config.urlEnrichmentEnabled)
        XCTAssertEqual(channelPayload.config.messageRetention, loadedChannel?.config.messageRetention)
        XCTAssertEqual(channelPayload.config.maxMessageLength, loadedChannel?.config.maxMessageLength)
        XCTAssertEqual(channelPayload.config.commands, loadedChannel?.config.commands)
        XCTAssertNearlySameDate(channelPayload.config.createdAt, loadedChannel?.config.createdAt)
        XCTAssertNearlySameDate(channelPayload.config.updatedAt, loadedChannel?.config.updatedAt)

        // Creator
        XCTAssertEqual(channelPayload.createdBy!.id, loadedChannel?.createdBy?.id)
        XCTAssertEqual(channelPayload.createdBy!.createdAt, loadedChannel?.createdBy?.userCreatedAt)
        XCTAssertEqual(channelPayload.createdBy!.updatedAt, loadedChannel?.createdBy?.userUpdatedAt)
        XCTAssertEqual(channelPayload.createdBy!.lastActiveAt, loadedChannel?.createdBy?.lastActiveAt)
        XCTAssertEqual(channelPayload.createdBy!.isOnline, loadedChannel?.createdBy?.isOnline)
        XCTAssertEqual(channelPayload.createdBy!.isBanned, loadedChannel?.createdBy?.isBanned)
        XCTAssertEqual(channelPayload.createdBy!.role, loadedChannel?.createdBy?.userRole.rawValue)
        XCTAssertEqual(channelPayload.createdBy!.extraData, loadedChannel?.createdBy?.extraData)

        // Assert the message was saved correctly
        XCTAssertEqual(messagePayload.id, loadedMessage?.id)
        XCTAssertEqual(messagePayload.type, loadedMessage?.type)
        XCTAssertEqual(messagePayload.user.id, loadedMessage?.user.id)
        XCTAssertNearlySameDate(messagePayload.createdAt, loadedMessage?.createdAt.bridgeDate)
        XCTAssertNearlySameDate(messagePayload.updatedAt, loadedMessage?.updatedAt.bridgeDate)
        XCTAssertNearlySameDate(messagePayload.deletedAt, loadedMessage?.deletedAt?.bridgeDate)
        XCTAssertNearlySameDate(messagePayload.messageTextUpdatedAt, loadedMessage?.textUpdatedAt?.bridgeDate)
        XCTAssertNotNil(messagePayload.messageTextUpdatedAt)
        XCTAssertEqual(messagePayload.text, loadedMessage?.text)
        XCTAssertEqual(loadedMessage?.command, messagePayload.command)
        XCTAssertEqual(messagePayload.parentId, loadedMessage?.parentMessageId)
        XCTAssertEqual(messagePayload.quotedMessage?.id, loadedMessage?.quotedMessage?.id)
        XCTAssertEqual(messagePayload.showInChannel, loadedMessage?.showReplyInChannel)
        XCTAssertEqual(messagePayload.pinned, loadedMessage?.pinned)
        XCTAssertNearlySameDate(messagePayload.pinExpires, loadedMessage?.pinExpires?.bridgeDate)
        XCTAssertNearlySameDate(messagePayload.pinnedAt, loadedMessage?.pinnedAt?.bridgeDate)
        XCTAssertEqual(messagePayload.pinnedBy!.id, loadedMessage?.pinnedBy!.id)
        XCTAssertEqual(
            messagePayload.mentionedUsers.map(\.id),
            loadedMessage?.mentionedUsers.map(\.id)
        )
        XCTAssertEqual(
            messagePayload.threadParticipants?.map(\.id),
            (loadedMessage?.threadParticipants.array as? [UserDTO])?.map(\.id)
        )
        XCTAssertEqual(Int32(messagePayload.replyCount), loadedMessage?.replyCount)
        XCTAssertEqual(messagePayload.custom, loadedMessage.map {
            try? JSONDecoder.default.decode([String: RawJSON].self, from: $0.extraData!)
        })
        XCTAssertEqual(messagePayload.reactionScores, loadedMessage?.reactionScores)
        XCTAssertEqual(loadedMessage?.latestReactions.count, messagePayload.latestReactions.count)
        XCTAssertEqual(messagePayload.silent, loadedMessage?.isSilent)
        XCTAssertEqual(messagePayload.shadowed, loadedMessage?.isShadowed)
        XCTAssertEqual(
            Set(messagePayload.attachmentIDs(cid: channelId)),
            loadedMessage.flatMap { Set($0.attachments.compactMap(\.attachmentID)) }
        )
        XCTAssertEqual(messagePayload.translations, loadedMessage?.translations)
        XCTAssertEqual("es", loadedMessage?.originalLanguage)

        // Reaction Groups
        let loadedMessageReactionGroup = try XCTUnwrap(loadedMessage?.reactionGroups)
        let loadedLoveReactionGroup = try XCTUnwrap(loadedMessageReactionGroup.first(where: { $0.type == "love" }))
        let loadedLikeReactionGroup = try XCTUnwrap(loadedMessageReactionGroup.first(where: { $0.type == "like" }))
        let payloadReactionGroups = try XCTUnwrap(messagePayload.reactionGroups)
        let payloadLoveReactionGroup = try XCTUnwrap(payloadReactionGroups["love"] ?? nil)
        let payloadLikeReactionGroup = try XCTUnwrap(payloadReactionGroups["like"] ?? nil)
        XCTAssertEqual(loadedLoveReactionGroup.type, "love")
        XCTAssertEqual(payloadLoveReactionGroup.count, Int(loadedLoveReactionGroup.count))
        XCTAssertEqual(payloadLoveReactionGroup.sumScores, Int(loadedLoveReactionGroup.sumScores))
        XCTAssertEqual(payloadLoveReactionGroup.firstReactionAt, loadedLoveReactionGroup.firstReactionAt.bridgeDate)
        XCTAssertEqual(payloadLoveReactionGroup.lastReactionAt, loadedLoveReactionGroup.lastReactionAt.bridgeDate)
        XCTAssertEqual(loadedLikeReactionGroup.type, "like")
        XCTAssertEqual(payloadLikeReactionGroup.count, Int(loadedLikeReactionGroup.count))
        XCTAssertEqual(payloadLikeReactionGroup.sumScores, Int(loadedLikeReactionGroup.sumScores))
        XCTAssertEqual(payloadLikeReactionGroup.firstReactionAt, loadedLikeReactionGroup.firstReactionAt.bridgeDate)
        XCTAssertEqual(payloadLikeReactionGroup.lastReactionAt, loadedLikeReactionGroup.lastReactionAt.bridgeDate)
    }

    func test_message_isNotOverwrittenWhenAlreadyInDatabase_andIsPending() throws {
        let pairs: [(LocalMessageState, shouldOverwrite: Bool)] = [
            (.pendingSync, false),
            (.syncing, true),
            (.syncingFailed, true),
            (.pendingSend, false),
            (.sending, true),
            (.sendingFailed, true),
            (.deleting, true),
            (.deletingFailed, true)
        ]

        try pairs.forEach { (state, shouldOverwrite) in
            // Given
            let expectedMessage = shouldOverwrite ? "Edited Text" : "Original Text"
            let messageId = MessageId.unique
            let channelId = ChannelId.unique
            let originalMessage = MessagePayload.dummy(messageId: messageId, text: "Original Text", cid: channelId)

            try database.writeSynchronously {
                try $0.saveChannel(payload: .dummy(channel: .dummy(cid: channelId)))
                let dto = try $0.saveMessage(payload: originalMessage, syncOwnReactions: false, cache: nil)
                dto.localMessageState = state
            }

            var messageInDatabase: MessageDTO? {
                database.viewContext.message(id: messageId)
            }

            XCTAssertEqual(messageInDatabase?.text, originalMessage.text)
            XCTAssertEqual(messageInDatabase?.localMessageState, state)

            // When
            let editedMessage = MessagePayload.dummy(messageId: messageId, text: "Edited Text", cid: channelId)
            try database.writeSynchronously {
                try $0.saveMessage(payload: editedMessage, syncOwnReactions: false, cache: nil)
            }

            // Then
            XCTAssertEqual(messageInDatabase?.text, expectedMessage)
            XCTAssertEqual(messageInDatabase?.localMessageState, state)
        }
    }

    func test_messagePayload_withExtraData_isStoredAndLoadedFromDB() throws {
        let userId: UserId = .unique
        let messageId: MessageId = .unique
        let channelId: ChannelId = .unique

        let channelPayload: ChannelPayload = dummyPayload(with: channelId)

        let messagePayload: MessagePayload = .dummy(
            messageId: messageId,
            authorUserId: userId,
            extraData: ["isSecretDeathStarPlanIncluded": .bool(true)],
            latestReactions: [
                .dummy(messageId: messageId, user: UserPayload.dummy(userId: .unique))
            ],
            ownReactions: [
                .dummy(messageId: messageId, user: UserPayload.dummy(userId: userId))
            ],
            cid: channelId,
            pinned: true,
            pinnedByUserId: .unique,
            pinnedAt: .unique,
            pinExpires: .unique,
            member: MemberInfoPayload(
                channelRole: MemberRole.moderator.rawValue,
                custom: ["badge": .dictionary(["tier": .string("gold")])],
                notificationsMuted: true
            )
        )

        // Asynchronously save the payload to the db
        try database.writeSynchronously { session in
            try! session.saveCurrentUser(payload: CurrentUserPayload.dummy(userPayload: UserPayload.dummy(userId: userId)))
            // Create the channel first
            try! session.saveChannel(payload: channelPayload, query: nil, cache: nil)

            // Save the message
            try! session.saveMessage(payload: messagePayload, syncOwnReactions: true, cache: nil)
        }

        // Load the message from the db and check the fields are correct
        var loadedMessage: MessageDTO? {
            database.viewContext.message(id: messageId)
        }

        // Load the message reactions from the db
        var loadedReactions: Set<MessageReactionDTO> {
            let request = NSFetchRequest<MessageReactionDTO>(entityName: MessageReactionDTO.entityName)
            request.predicate = .init(format: "message.id == %@", messageId)
            return Set(try! database.viewContext.fetch(request))
        }

        AssertAsync {
            Assert.willBeEqual(messagePayload.id, loadedMessage?.id)
            Assert.willBeEqual(messagePayload.type, loadedMessage?.type)
            Assert.willBeEqual(messagePayload.user.id, loadedMessage?.user.id)
            Assert.willBeEqual(messagePayload.createdAt.bridgeDate, loadedMessage?.createdAt)
            Assert.willBeEqual(messagePayload.updatedAt.bridgeDate, loadedMessage?.updatedAt)
            Assert.willBeEqual(messagePayload.deletedAt?.bridgeDate, loadedMessage?.deletedAt)
            Assert.willBeEqual(messagePayload.text, loadedMessage?.text)
            Assert.willBeEqual(loadedMessage?.command, messagePayload.command)
            Assert.willBeEqual(messagePayload.parentId, loadedMessage?.parentMessageId)
            Assert.willBeEqual(messagePayload.showInChannel, loadedMessage?.showReplyInChannel)
            Assert.willBeEqual(messagePayload.pinned, loadedMessage?.pinned)
            Assert.willBeEqual(messagePayload.pinExpires?.bridgeDate, loadedMessage?.pinExpires!)
            Assert.willBeEqual(messagePayload.pinnedAt?.bridgeDate, loadedMessage?.pinnedAt!)
            Assert.willBeEqual(messagePayload.pinnedBy!.id, loadedMessage?.pinnedBy!.id)
            Assert.willBeEqual(
                messagePayload.mentionedUsers.map(\.id),
                loadedMessage?.mentionedUsers.map(\.id)
            )
            Assert.willBeEqual(
                messagePayload.threadParticipants?.map(\.id),
                (loadedMessage?.threadParticipants.array as? [UserDTO])?.map(\.id)
            )
            Assert.willBeEqual(Int32(messagePayload.replyCount), loadedMessage?.replyCount)
            Assert.willBeEqual(messagePayload.custom, loadedMessage.map {
                try? JSONDecoder.default.decode([String: RawJSON].self, from: $0.extraData!)
            })
            Assert.willBeEqual(messagePayload.reactionScores, loadedMessage?.reactionScores)
            Assert.willBeEqual(messagePayload.reactionCounts, loadedMessage?.reactionCounts)
            Assert.willBeEqual(loadedMessage?.latestReactions.count, messagePayload.latestReactions.count)
            Assert.willBeEqual(loadedMessage?.ownReactions.count, messagePayload.ownReactions.count)
            Assert.willBeEqual(messagePayload.silent, loadedMessage?.isSilent)
            Assert.willBeEqual(
                Set(messagePayload.attachmentIDs(cid: channelId)),
                loadedMessage.flatMap { Set($0.attachments.compactMap(\.attachmentID)) }
            )
            Assert.willBeEqual(messagePayload.member?.channelRole, loadedMessage?.channelRole)
            Assert.willBeEqual(true, loadedMessage?.memberNotificationsMuted)
            Assert.willBeEqual(
                ["badge": .dictionary(["tier": .string("gold")])],
                loadedMessage.flatMap { dto -> [String: RawJSON]? in
                    guard let data = dto.memberExtraData else { return nil }
                    return try? JSONDecoder.default.decode([String: RawJSON].self, from: data)
                }
            )
        }

        let chatMessage = try XCTUnwrap(try loadedMessage?.asModel())
        XCTAssertEqual(chatMessage.member?.channelRole, .moderator)
        XCTAssertEqual(chatMessage.member?.notificationsMuted, true)
        XCTAssertEqual(chatMessage.member?.extraData, ["badge": .dictionary(["tier": .string("gold")])])
        XCTAssertEqual(chatMessage.channelRole, .moderator)
    }

    func test_updateMemberInfo_clearsStoredRole_whenNewSnapshotHasNoRole() throws {
        let userId: UserId = .unique
        let messageId: MessageId = .unique
        let channelId: ChannelId = .unique

        let channelPayload: ChannelPayload = dummyPayload(with: channelId)

        try database.writeSynchronously { session in
            try session.saveChannel(payload: channelPayload, query: nil, cache: nil)
            try session.saveMessage(
                payload: .dummy(
                    messageId: messageId,
                    authorUserId: userId,
                    cid: channelId,
                    member: MemberInfoPayload(channelRole: MemberRole.moderator.rawValue, notificationsMuted: false)
                ),
                syncOwnReactions: false,
                cache: nil
            )
        }

        var loadedMessage: MessageDTO? {
            database.viewContext.message(id: messageId)
        }
        XCTAssertEqual(loadedMessage?.channelRole, MemberRole.moderator.rawValue)

        try database.writeSynchronously { session in
            session.message(id: messageId)?.updateMemberInfo(
                channelRole: nil,
                notificationsMuted: true,
                extraData: [:]
            )
        }

        XCTAssertNil(loadedMessage?.channelRole)
        XCTAssertEqual(loadedMessage?.memberNotificationsMuted, true)
    }

    func test_messagePayload_withMentionedChannelMembers_isStoredAndLoadedFromDB() throws {
        let channelId: ChannelId = .unique
        let mentionedUser = UserPayload.dummy(userId: "u2", name: "Martin")
        let messagePayload: MessagePayload = .dummy(
            cid: channelId,
            mentionedUsers: [mentionedUser],
            mentionedChannelMembers: [
                "u2": MemberInfoPayload(
                    channelRole: "channel_member",
                    custom: ["nickname": .string("Marty")],
                    notificationsMuted: false
                )
            ]
        )
        let channelPayload: ChannelPayload = dummyPayload(with: channelId)

        try database.writeSynchronously { session in
            try session.saveChannel(payload: channelPayload, query: nil, cache: nil)
            try session.saveMessage(
                payload: messagePayload,
                syncOwnReactions: false,
                cache: nil
            )
        }

        let loadedMessage = try database.readSynchronously { session in
            try XCTUnwrap(session.message(id: messagePayload.id)?.asModel())
        }
        XCTAssertEqual(loadedMessage.mentionedChannelMembers["u2"]?.channelRole, .member)
        XCTAssertEqual(loadedMessage.mentionedChannelMembers["u2"]?.extraData, ["nickname": .string("Marty")])
    }

    func test_saveMessage_preservesMentionedChannelMembers_whenFieldIsOmitted() throws {
        let channelId: ChannelId = .unique
        let mentionedUser = UserPayload.dummy(userId: "u2", name: "Martin")
        let messageId: MessageId = .unique
        let channelPayload: ChannelPayload = dummyPayload(with: channelId)

        try database.writeSynchronously { session in
            try session.saveChannel(payload: channelPayload, query: nil, cache: nil)
            try session.saveMessage(
                payload: .dummy(
                    messageId: messageId,
                    cid: channelId,
                    mentionedUsers: [mentionedUser],
                    mentionedChannelMembers: [
                        "u2": MemberInfoPayload(
                            channelRole: "channel_member",
                            custom: ["nickname": .string("Marty")],
                            notificationsMuted: false
                        )
                    ]
                ),
                syncOwnReactions: false,
                cache: nil
            )
        }

        try database.writeSynchronously { session in
            try session.saveMessage(
                payload: .dummy(
                    messageId: messageId,
                    cid: channelId,
                    mentionedUsers: [mentionedUser],
                    mentionedChannelMembers: nil
                ),
                syncOwnReactions: false,
                cache: nil
            )
        }

        let loadedMessage = try database.readSynchronously { session in
            try XCTUnwrap(session.message(id: messageId)?.asModel())
        }
        XCTAssertEqual(loadedMessage.mentionedChannelMembers["u2"]?.extraData, ["nickname": .string("Marty")])
    }

    func test_saveMessage_whenSending_appliesMentionedChannelMembersFromPayload() throws {
        let channelId: ChannelId = .unique
        let mentionedUser = UserPayload.dummy(userId: "u2", name: "Martin")
        let messageId: MessageId = .unique

        try database.writeSynchronously { session in
            try session.saveChannel(payload: self.dummyPayload(with: channelId), query: nil, cache: nil)
            let dto = try session.saveMessage(
                payload: .dummy(messageId: messageId, cid: channelId, mentionedUsers: [mentionedUser]),
                syncOwnReactions: false,
                cache: nil
            )
            dto.localMessageState = .sending
        }

        try database.writeSynchronously { session in
            try session.saveMessage(
                payload: .dummy(
                    messageId: messageId,
                    cid: channelId,
                    mentionedUsers: [mentionedUser],
                    mentionedChannelMembers: [
                        "u2": MemberInfoPayload(
                            channelRole: .member,
                            extraData: ["is_premium": .bool(true)]
                        )
                    ]
                ),
                syncOwnReactions: false,
                cache: nil
            )
        }

        let loadedMessage = try database.readSynchronously { session in
            try XCTUnwrap(session.message(id: messageId)?.asModel())
        }
        XCTAssertEqual(loadedMessage.mentionedChannelMembers["u2"]?.extraData["is_premium"], .bool(true))
    }

    func test_messagePayload_isPinned_addedToPinnedMessages() throws {
        let channelId: ChannelId = .unique
        let channelPayload: ChannelPayload = dummyPayload(with: channelId)
        let payload: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique,
            createdAt: "2018-12-12T15:33:46.488935Z".toDate(),
            cid: channelId,
            pinned: true
        )

        let (channelDTO, messageDTO): (ChannelDTO, MessageDTO) = try waitFor { completion in
            nonisolated(unsafe) var channelDTO: ChannelDTO!
            nonisolated(unsafe) var messageDTO: MessageDTO!

            // Asynchronously save the payload to the db
            database.write { session in
                // Create the channel first
                channelDTO = try! session.saveChannel(payload: channelPayload, query: nil, cache: nil)

                // Save the message
                messageDTO = try! session.saveMessage(payload: payload, syncOwnReactions: true, cache: nil)
            } completion: { _ in
                completion((channelDTO, messageDTO))
            }
        }

        XCTAssertTrue(
            channelDTO.inContext(database.viewContext).pinnedMessages
                .contains(messageDTO.inContext(database.viewContext))
        )
    }

    func test_messagePayload_isPinned_whenAlreadyAddedToPinnedMessages() throws {
        let channelId: ChannelId = .unique
        let messageId: MessageId = .unique
        let channelPayload: ChannelPayload = dummyPayload(with: channelId, pinnedMessages: [.dummy(messageId: messageId, cid: channelId)])
        let payload: MessagePayload = .dummy(
            messageId: messageId,
            authorUserId: .unique,
            createdAt: "2018-12-12T15:33:46.488935Z".toDate(),
            cid: channelId,
            pinned: true
        )

        let (channelDTO, messageDTO): (ChannelDTO, MessageDTO) = try waitFor { completion in
            nonisolated(unsafe) var channelDTO: ChannelDTO!
            nonisolated(unsafe) var messageDTO: MessageDTO!

            database.write { session in
                // Create the channel first
                channelDTO = try! session.saveChannel(payload: channelPayload, query: nil, cache: nil)
                // Save the message twice
                messageDTO = try! session.saveMessage(payload: payload, syncOwnReactions: true, cache: nil)
                messageDTO = try! session.saveMessage(payload: payload, syncOwnReactions: true, cache: nil)
            } completion: { _ in
                completion((channelDTO, messageDTO))
            }
        }

        let channel = try XCTUnwrap(channelDTO.inContext(database.viewContext))
        let message = try XCTUnwrap(messageDTO.inContext(database.viewContext))
        XCTAssertTrue(channel.pinnedMessages.contains(message))
        XCTAssertEqual(channel.pinnedMessages.count, 1)
    }

    func test_messagePayload_isNotPinned_removedFromPinnedMessages() throws {
        let channelId: ChannelId = .unique
        let channelPayload: ChannelPayload = dummyPayload(with: channelId)
        let payload: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique,
            createdAt: "2018-12-12T15:33:46.488935Z".toDate(),
            cid: channelId,
            pinned: false
        )

        let (channelDTO, messageDTO): (ChannelDTO, MessageDTO) = try waitFor { completion in
            // Asynchronously save the payload to the db
            database.write { session in
                // Create the channel first
                let channelDTO = try! session.saveChannel(payload: channelPayload, query: nil, cache: nil)

                // Save the message
                let messageDTO = try! session.saveMessage(
                    payload: payload,
                    channelDTO: channelDTO,
                    syncOwnReactions: true,
                    cache: nil
                )
                completion((channelDTO, messageDTO))
            }
        }

        let context = try XCTUnwrap(channelDTO.managedObjectContext)

        context.performAndWait {
            XCTAssertFalse(channelDTO.pinnedMessages.contains(messageDTO))
        }
    }

    func test_messagePayload_whenEmptyPinExpiration_addedToPinnedMessages() throws {
        let channelId: ChannelId = .unique
        let channelPayload: ChannelPayload = dummyPayload(with: channelId)
        let payload: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique,
            createdAt: "2018-12-12T15:33:46.488935Z".toDate(),
            cid: channelId,
            pinned: true,
            pinnedByUserId: .unique,
            pinnedAt: "2018-12-12T15:33:46.488935Z".toDate(),
            pinExpires: nil
        )

        let (channelDTO, messageDTO): (ChannelDTO, MessageDTO) = try waitFor { completion in
            nonisolated(unsafe) var channelDTO: ChannelDTO!
            nonisolated(unsafe) var messageDTO: MessageDTO!

            // Asynchronously save the payload to the db
            database.write { session in
                // Create the channel first
                channelDTO = try! session.saveChannel(payload: channelPayload, query: nil, cache: nil)

                // Save the message
                messageDTO = try! session.saveMessage(payload: payload, syncOwnReactions: true, cache: nil)

                try? XCTAssertTrue(messageDTO?.asModel().isPinned ?? false)
            } completion: { _ in
                completion((channelDTO, messageDTO))
            }
        }

        XCTAssertTrue(
            channelDTO.inContext(database.viewContext).pinnedMessages
                .contains(messageDTO.inContext(database.viewContext))
        )
    }
    
    func test_messagePayload_whenMessageHasReactionsWithScoresAndCounts_isCorrectlyStored() throws {
        let channelId: ChannelId = .unique
        let channelPayload: ChannelPayload = dummyPayload(with: channelId)
        let payload: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique,
            cid: channelId,
            reactionScores: ["like": 10],
            reactionCounts: ["like": 2]
        )
        let (_, _): (ChannelDTO, MessageDTO) = try waitFor { completion in
            nonisolated(unsafe) var channelDTO: ChannelDTO!
            nonisolated(unsafe) var messageDTO: MessageDTO!

            // Asynchronously save the payload to the db
            database.write { session in
                // Create the channel first
                channelDTO = try! session.saveChannel(payload: channelPayload, query: nil, cache: nil)

                // Save the message
                messageDTO = try! session.saveMessage(payload: payload, syncOwnReactions: true, cache: nil)
                
                XCTAssertEqual(2, messageDTO.reactionCounts["like"])
                XCTAssertEqual(10, messageDTO.reactionScores["like"])
            } completion: { _ in
                completion((channelDTO, messageDTO))
            }
        }
    }

    func test_defaultExtraDataIsUsed_whenExtraDataDecodingFails() throws {
        let userId: UserId = .unique
        let messageId: MessageId = .unique
        let channelId: ChannelId = .unique

        let channelPayload: ChannelPayload = dummyPayload(with: channelId)
        let messagePayload: MessagePayload = .dummy(messageId: messageId, authorUserId: userId, cid: channelId)

        try database.writeSynchronously { session in
            // Create the channel first
            let channelDTO = try! session.saveChannel(payload: channelPayload, query: nil, cache: nil)

            // Save the message
            let messageDTO = try! session.saveMessage(
                payload: messagePayload,
                channelDTO: channelDTO,
                syncOwnReactions: true,
                cache: nil
            )
            // Make the extra data JSON invalid
            messageDTO.extraData = #"{"invalid": json}"#.data(using: .utf8)!
        }

        let loadedMessage: ChatMessage? = try database.viewContext.message(id: messageId)?.asModel()
        XCTAssertEqual(loadedMessage?.extraData, [:])
    }

    func test_messagePayload_asModel() throws {
        let currentUserId: UserId = .unique
        let messageAuthorId: UserId = .unique
        let messageId: MessageId = .unique
        let channelId: ChannelId = .unique
        let quotedMessageId: MessageId = .unique
        let quotedMessageAuthorId: UserId = .unique

        try database.createCurrentUser(id: currentUserId)
        try database.createChannel(cid: channelId, withMessages: false)

        let imageAttachmentPayload: MessageAttachmentPayload = .image()
        let fileAttachmentPayload: MessageAttachmentPayload = .file()
        let giphyAttachmentPayload: MessageAttachmentPayload = .giphy()
        let linkAttachmentPayload: MessageAttachmentPayload = .link()
        let videoAttachmentPayload: MessageAttachmentPayload = .video()
        let testPayload = TestAttachmentPayload.unique
        let testAttachmentPayload = MessageAttachmentPayload(
            custom: [
                "name": .string(testPayload.name),
                "number": .number(Double(testPayload.number))
            ],
            type: TestAttachmentPayload.type.rawValue
        )

        let messagePayload: MessagePayload = .dummy(
            messageId: messageId,
            quotedMessage: .dummy(
                messageId: quotedMessageId,
                authorUserId: quotedMessageAuthorId,
                cid: channelId
            ),
            attachments: [
                imageAttachmentPayload,
                fileAttachmentPayload,
                giphyAttachmentPayload,
                linkAttachmentPayload,
                testAttachmentPayload,
                videoAttachmentPayload
            ],
            authorUserId: messageAuthorId,
            extraData: ["k": .string("v")],
            latestReactions: (0..<3).map { _ in
                .dummy(messageId: messageId, user: .dummy(userId: .unique))
            },
            ownReactions: (0..<2).map { _ in
                .dummy(messageId: messageId, user: .dummy(userId: currentUserId))
            },
            cid: channelId,
            pinned: true,
            pinnedByUserId: .unique,
            pinnedAt: .unique,
            pinExpires: .unique,
            reactionGroups: [
                "love": .init(
                    count: 2,
                    firstReactionAt: .unique,
                    lastReactionAt: .unique,
                    sumScores: 2
                ),
                "like": .init(
                    count: 1,
                    firstReactionAt: .unique,
                    lastReactionAt: .unique,
                    sumScores: 1
                )
            ],
            moderation: .init(
                action: "bounce",
                blocklistsMatched: ["block"],
                imageHarms: ["imageHarm"],
                originalText: "Original",
                platformCircumvented: true,
                semanticFilterMatched: "semantic",
                textHarms: ["textHarm"]
            )
        )

        // Asynchronously save the payload to the db
        try database.writeSynchronously { session in
            // Save the message
            try session.saveMessage(payload: messagePayload, syncOwnReactions: true, cache: nil)
        }

        // Load the message from the db and check the fields are correct
        let loadedMessage: ChatMessage = try XCTUnwrap(
            database.viewContext.message(id: messageId)?.asModel()
        )

        XCTAssertEqual(loadedMessage.id, messagePayload.id)
        XCTAssertEqual(loadedMessage.cid, try ChannelId(cid: messagePayload.cid))
        XCTAssertEqual(loadedMessage.type.rawValue, messagePayload.type)
        XCTAssertEqual(loadedMessage.author.id, messagePayload.user.id)
        XCTAssertNearlySameDate(loadedMessage.createdAt, messagePayload.createdAt)
        XCTAssertNearlySameDate(loadedMessage.updatedAt, messagePayload.updatedAt)
        XCTAssertNearlySameDate(loadedMessage.deletedAt, messagePayload.deletedAt)
        XCTAssertEqual(loadedMessage.text, messagePayload.text)
        XCTAssertEqual(loadedMessage.command, messagePayload.command)
        XCTAssertEqual(loadedMessage.parentMessageId, messagePayload.parentId)
        XCTAssertEqual(loadedMessage.showReplyInChannel, messagePayload.showInChannel)
        XCTAssertEqual(loadedMessage.mentionedUsers.map(\.id), messagePayload.mentionedUsers.map(\.id))
        XCTAssertEqual(loadedMessage.threadParticipants.map(\.id), messagePayload.threadParticipants?.map(\.id))
        XCTAssertEqual(loadedMessage.replyCount, messagePayload.replyCount)
        XCTAssertEqual(loadedMessage.extraData, messagePayload.custom)
        XCTAssertEqual(loadedMessage.reactionScores.mapKeys(\.rawValue), messagePayload.reactionScores)
        XCTAssertEqual(loadedMessage.reactionCounts.mapKeys(\.rawValue), messagePayload.reactionCounts)
        XCTAssertEqual(loadedMessage.isSilent, messagePayload.silent)
        XCTAssertEqual(loadedMessage.latestReactions.count, 3)
        XCTAssertEqual(loadedMessage.currentUserReactions.count, 2)
        XCTAssertEqual(loadedMessage.isPinned, true)
        let pin = try XCTUnwrap(loadedMessage.pinDetails)
        XCTAssertEqual(pin.expiresAt, messagePayload.pinExpires)
        XCTAssertEqual(pin.pinnedAt, messagePayload.pinnedAt)
        XCTAssertEqual(pin.pinnedBy.id, messagePayload.pinnedBy?.id)
        // Quoted message
        XCTAssertEqual(loadedMessage.quotedMessage?.id, messagePayload.quotedMessage?.id)
        XCTAssertEqual(loadedMessage.quotedMessage?.author.id, messagePayload.quotedMessage?.user.id)
        XCTAssertEqual(loadedMessage.quotedMessage?.extraData, messagePayload.quotedMessage?.extraData)
        // Moderation
        XCTAssertEqual(loadedMessage.moderationDetails?.originalText, "Original")
        XCTAssertEqual(loadedMessage.moderationDetails?.action, MessageModerationAction.bounce)
        XCTAssertEqual(loadedMessage.moderationDetails?.textHarms, ["textHarm"])
        XCTAssertEqual(loadedMessage.moderationDetails?.imageHarms, ["imageHarm"])
        XCTAssertEqual(loadedMessage.moderationDetails?.blocklistsMatched, ["block"])
        XCTAssertEqual(loadedMessage.moderationDetails?.semanticFilterMatched, "semantic")
        XCTAssertEqual(loadedMessage.moderationDetails?.platformCircumvented, true)
        XCTAssertEqual(loadedMessage.isBounced, true)

        // Attachments
        XCTAssertEqual(
            loadedMessage._attachments.map(\.id),
            messagePayload.attachmentIDs(cid: channelId)
        )
        XCTAssertEqual(
            loadedMessage._attachments.map(\.type),
            messagePayload.attachments.map(\.attachmentType)
        )
        XCTAssertEqual(loadedMessage.imageAttachments.map(\.payload), [imageAttachmentPayload.decodedImagePayload])
        XCTAssertEqual(loadedMessage.fileAttachments.map(\.payload), [fileAttachmentPayload.decodedFilePayload])
        XCTAssertEqual(loadedMessage.giphyAttachments.map(\.payload), [giphyAttachmentPayload.decodedGiphyPayload])
        XCTAssertEqual(loadedMessage.linkAttachments.map(\.payload), [linkAttachmentPayload.decodedLinkPayload])
        XCTAssertEqual(
            loadedMessage.videoAttachments.map(\.payload),
            [videoAttachmentPayload.decodedVideoPayload]
        )
        XCTAssertEqual(
            loadedMessage.attachments(payloadType: TestAttachmentPayload.self).map(\.payload),
            [testPayload]
        )
        XCTAssertEqual(
            loadedMessage.attachmentCounts,
            messagePayload.attachments.reduce(into: [:]) { scores, attachment in
                scores[attachment.attachmentType, default: 0] += 1
            }
        )
        // Reaction Groups
        let loadedMessageReactionGroup = try XCTUnwrap(loadedMessage.reactionGroups)
        let loadedLoveReactionGroup = try XCTUnwrap(loadedMessageReactionGroup["love"])
        let loadedLikeReactionGroup = try XCTUnwrap(loadedMessageReactionGroup["like"])
        let payloadReactionGroups = try XCTUnwrap(messagePayload.reactionGroups)
        let payloadLoveReactionGroup = try XCTUnwrap(payloadReactionGroups["love"] ?? nil)
        let payloadLikeReactionGroup = try XCTUnwrap(payloadReactionGroups["like"] ?? nil)
        XCTAssertEqual(loadedLoveReactionGroup.type, "love")
        XCTAssertEqual(payloadLoveReactionGroup.count, loadedLoveReactionGroup.count)
        XCTAssertEqual(payloadLoveReactionGroup.sumScores, loadedLoveReactionGroup.sumScores)
        XCTAssertEqual(payloadLoveReactionGroup.firstReactionAt, loadedLoveReactionGroup.firstReactionAt)
        XCTAssertEqual(payloadLoveReactionGroup.lastReactionAt, loadedLoveReactionGroup.lastReactionAt)
        XCTAssertEqual(loadedLikeReactionGroup.type, "like")
        XCTAssertEqual(payloadLikeReactionGroup.count, loadedLikeReactionGroup.count)
        XCTAssertEqual(payloadLikeReactionGroup.sumScores, loadedLikeReactionGroup.sumScores)
        XCTAssertEqual(payloadLikeReactionGroup.firstReactionAt, loadedLikeReactionGroup.firstReactionAt)
        XCTAssertEqual(payloadLikeReactionGroup.lastReactionAt, loadedLikeReactionGroup.lastReactionAt)
    }

    func test_newMessage_asRequestBody() throws {
        let currentUserId: UserId = .unique
        let cid: ChannelId = .unique
        let parentMessageId: MessageId = .unique

        // Create current user in the database.
        try database.createCurrentUser(id: currentUserId)

        // Create channel in the database.
        try database.createChannel(cid: cid, withMessages: false)

        // Create parent message in the database.
        try database.createMessage(id: parentMessageId, cid: cid)

        let messageId: MessageId = .unique
        let messageText: String = .unique
        let messagePinning: MessagePinning? = MessagePinning(expirationDate: .unique)
        let messageCommand: String = .unique
        let messageArguments: String = .unique
        let mentionedUserIds: [UserId] = [currentUserId]
        let messageShowReplyInChannel = true
        let messageIsSilent = true
        let messageExtraData: [String: RawJSON] = ["k": .string("v")]

        // Create message with attachments in the database.
        try database.writeSynchronously { session in
            let message = try session.createNewMessage(
                in: cid,
                messageId: messageId,
                text: messageText,
                pinning: messagePinning,
                command: messageCommand,
                arguments: messageArguments,
                parentMessageId: parentMessageId,
                attachments: [],
                mentionedUserIds: mentionedUserIds,
                showReplyInChannel: messageShowReplyInChannel,
                isSilent: messageIsSilent,
                isSystem: false,
                quotedMessageId: nil,
                createdAt: nil,
                skipPush: false,
                skipEnrichUrl: false,
                poll: nil,
                location: nil,
                restrictedVisibility: [],
                extraData: messageExtraData
            )

            // Save pending local attachments, these should not be sent to the server
            let attachment1 = try session.saveAttachment(
                payload: .audio(),
                id: .init(cid: cid, messageId: messageId, index: 1)
            )
            attachment1.localState = .pendingUpload
            let attachment2 = try session.saveAttachment(
                payload: .audio(),
                id: .init(cid: cid, messageId: messageId, index: 2)
            )
            attachment2.localState = .uploadingFailed
            message.attachments.insert(attachment1)
            message.attachments.insert(attachment2)

            // Save finished uploading attachments
            let attachment3 = try session.saveAttachment(
                payload: .image(),
                id: .init(cid: cid, messageId: messageId, index: 3)
            )
            attachment3.localState = .uploaded
            let attachment4 = try session.saveAttachment(
                payload: .video(),
                id: .init(cid: cid, messageId: messageId, index: 4)
            )
            attachment4.localState = nil
            message.attachments.insert(attachment3)
            message.attachments.insert(attachment4)
        }

        let messageDTO: MessageDTO = try XCTUnwrap(database.viewContext.message(id: messageId))

        // Load the message from the database and convert to request body.
        let requestBody: MessageRequest = messageDTO.asMessageRequest()

        // Assert request body has correct fields.
        XCTAssertEqual(requestBody.id, messageId)
        XCTAssertEqual(requestBody.text, messageText)
        XCTAssertEqual(requestBody.parentId, parentMessageId)
        XCTAssertEqual(requestBody.showInChannel, messageShowReplyInChannel)
        XCTAssertEqual(requestBody.silent, messageIsSilent)
        XCTAssertEqual(requestBody.custom, ["k": .string("v"), "args": .string(messageArguments)])
        XCTAssertEqual(requestBody.pinned, true)
        XCTAssertEqual(requestBody.pinExpires, messagePinning!.expirationDate)
        XCTAssertEqual(requestBody.attachments?.map(\.attachmentType), [.image, .video])
        XCTAssertEqual(requestBody.attachments?.count, 2)
        XCTAssertEqual(requestBody.mentionedUsers, mentionedUserIds)
        XCTAssertEqual(requestBody.type, nil)
    }

    func test_newMessage_asRequestBody_whenSystemMessage() throws {
        let currentUserId: UserId = .unique
        let cid: ChannelId = .unique

        // Create current user in the database.
        try database.createCurrentUser(id: currentUserId)

        // Create channel in the database.
        try database.createChannel(cid: cid, withMessages: false)

        let messageId: MessageId = .unique
        let messageText: String = .unique
        let messageIsSystem = true

        // Create message with attachments in the database.
        try database.writeSynchronously { session in
            try session.createNewMessage(
                in: cid,
                messageId: messageId,
                text: messageText,
                pinning: nil,
                command: nil,
                arguments: nil,
                parentMessageId: nil,
                attachments: [],
                mentionedUserIds: [],
                showReplyInChannel: false,
                isSilent: false,
                isSystem: messageIsSystem,
                quotedMessageId: nil,
                createdAt: nil,
                skipPush: false,
                skipEnrichUrl: false,
                poll: nil,
                location: nil,
                restrictedVisibility: [],
                extraData: [:]
            )
        }

        let messageDTO: MessageDTO = try XCTUnwrap(database.viewContext.message(id: messageId))

        // Load the message from the database and convert to request body.
        let requestBody: MessageRequest = messageDTO.asMessageRequest()

        // Assert request body has correct fields.
        XCTAssertEqual(requestBody.id, messageId)
        XCTAssertEqual(requestBody.text, messageText)
        XCTAssertEqual(requestBody.type, .system)
    }

    func test_additionalLocalState_isStored() throws {
        let userId: UserId = .unique
        let messageId: MessageId = .unique
        let channelId: ChannelId = .unique

        let channelPayload: ChannelPayload = dummyPayload(with: channelId)
        let messagePayload: MessagePayload = .dummy(messageId: messageId, authorUserId: userId, cid: channelId)

        // Asynchronously save the payload to the db
        try database.writeSynchronously { session in
            // Create the channel first
            try! session.saveChannel(payload: channelPayload, query: nil, cache: nil)

            // Save the message
            try! session.saveMessage(payload: messagePayload, syncOwnReactions: true, cache: nil)
        }

        // Set the local state of the message
        try database.writeSynchronously {
            $0.message(id: messageId)?.localMessageState = .pendingSend
        }

        // Load the message from the db
        var loadedMessage: ChatMessage? {
            try? database.viewContext.message(id: messageId)?.asModel()
        }

        // Assert the local state is set
        AssertAsync.willBeEqual(loadedMessage?.localState, .pendingSend)

        // Re-save the payload and check the local state is not overridden
        try database.writeSynchronously { session in
            try session.saveMessage(payload: messagePayload, syncOwnReactions: true, cache: nil)
        }
        XCTAssertEqual(loadedMessage?.localState, .pendingSend)

        // Reset the local state and check it gets propagated
        try database.writeSynchronously {
            $0.message(id: messageId)?.localMessageState = nil
        }
        XCTAssertNil(loadedMessage?.localState)
    }

    func test_defaultSortingKey_isAutomaticallyAssigned() throws {
        // Prepare the current user and channel first
        let cid: ChannelId = .unique
        let currentUserId: UserId = .unique

        _ = try waitFor { completion in
            database.write({ (session) in
                let currentUserPayload: CurrentUserPayload = .dummy(
                    userId: currentUserId,
                    role: .admin,
                    extraData: [:]
                )

                try session.saveCurrentUser(payload: currentUserPayload)

                try session.saveChannel(payload: self.dummyPayload(with: cid))

            }, completion: completion)
        }

        // Create two messages in the DB

        nonisolated(unsafe) var message1Id: MessageId!
        nonisolated(unsafe) var message2Id: MessageId!

        _ = try waitFor { completion in
            database.write({ session in
                let message1DTO = try session.createNewMessage(
                    in: cid,
                    messageId: .unique,
                    text: .unique,
                    pinning: nil,
                    command: nil,
                    arguments: nil,
                    parentMessageId: nil,
                    attachments: [],
                    mentionedUserIds: [],
                    showReplyInChannel: false,
                    isSilent: false,
                    isSystem: false,
                    quotedMessageId: nil,
                    createdAt: nil,
                    skipPush: false,
                    skipEnrichUrl: false,
                    poll: nil,
                    location: nil,
                    restrictedVisibility: [],
                    extraData: [:]
                )
                message1Id = message1DTO.id
                // Assign locallyCreatedAt data do message 1
                message1DTO.locallyCreatedAt = .unique

                let message2DTO = try session.createNewMessage(
                    in: cid,
                    messageId: .unique,
                    text: .unique,
                    pinning: nil,
                    command: nil,
                    arguments: nil,
                    parentMessageId: nil,
                    attachments: [],
                    mentionedUserIds: [],
                    showReplyInChannel: false,
                    isSilent: false,
                    isSystem: false,
                    quotedMessageId: nil,
                    createdAt: nil,
                    skipPush: false,
                    skipEnrichUrl: false,
                    poll: nil,
                    location: nil,
                    restrictedVisibility: [],
                    extraData: [:]
                )
                // Reset the `locallyCreateAt` value of the second message to simulate the message was sent
                message2DTO.locallyCreatedAt = nil
                message2Id = message2DTO.id
            }, completion: completion)
        }

        let message1: MessageDTO = try XCTUnwrap(database.viewContext.message(id: message1Id))
        let message2: MessageDTO = try XCTUnwrap(database.viewContext.message(id: message2Id))

        AssertAsync {
            // Message 1 should have `locallyCreatedAt` as `defaultSortingKey`
            Assert.willBeEqual(message1.defaultSortingKey, message1.locallyCreatedAt)

            // Message 2 should have `createdAt` as `defaultSortingKey`
            Assert.willBeEqual(message2.defaultSortingKey, message2.createdAt)
        }
    }

    func test_moderationDetails_whenIsNil_shouldResetCurrentModerationDetails() throws {
        let messageId: MessageId = .unique
        let channelId: ChannelId = .unique
        let userId: UserId = .unique
        let messagePayload: MessagePayload = .dummy(
            messageId: messageId,
            authorUserId: userId,
            cid: channelId,
            moderation: .dummy(originalText: "original", action: "dummy")
        )

        let messagePayloadResetModeration: MessagePayload = .dummy(
            messageId: messageId,
            authorUserId: userId,
            cid: channelId,
            moderation: nil
        )

        var loadedMessage: ChatMessage? {
            try? database.viewContext.message(id: messageId)?.asModel()
        }

        try database.writeSynchronously { session in
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: channelId)))
            try session.saveMessage(
                payload: messagePayload,
                syncOwnReactions: true,
                cache: nil
            )
        }

        XCTAssertNotNil(loadedMessage?.moderationDetails)

        try database.writeSynchronously { session in
            try session.saveMessage(
                payload: messagePayloadResetModeration,
                syncOwnReactions: true,
                cache: nil
            )
        }

        XCTAssertNil(loadedMessage?.moderationDetails)
    }

    func test_DTO_updateFromSamePayload_doNotProduceChanges() throws {
        // Arrange: Store random message payload to db
        let channelId: ChannelId = .unique
        try database.createCurrentUser(id: .unique)
        try database.createChannel(cid: channelId, withMessages: false)
        let messagePayload: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique,
            cid: channelId
        )

        try database.writeSynchronously { session in
            try session.saveMessage(payload: messagePayload, syncOwnReactions: true, cache: nil)
        }

        // Act: Save payload again
        guard let message = try? database.viewContext.saveMessage(payload: messagePayload, cache: nil) else {
            XCTFail()
            return
        }

        // Assert: DTO should not contain any changes
        XCTAssertFalse(message.hasPersistentChangedValues)
    }

    // MARK: - createNewMessage

    func test_createNewMessage() throws {
        // Prepare the current user and channel first
        let cid: ChannelId = .unique
        let currentUserId: UserId = .unique

        try database.writeSynchronously { session in
            let currentUserPayload: CurrentUserPayload = .dummy(
                userId: currentUserId,
                role: .admin,
                extraData: [:]
            )

            try session.saveCurrentUser(payload: currentUserPayload)

            try session.saveChannel(payload: self.dummyPayload(with: cid))
        }

        // Create a new message
        nonisolated(unsafe) var newMessageId: MessageId!

        let newMessageText: String = .unique
        let newMessageCommand: String = .unique
        let newMessageArguments: String = .unique
        let newMessageParentMessageId: String = .unique
        let newMessageAttachments: [AnyAttachmentPayload] = [
            .init(payload: TestAttachmentPayload.unique),
            .mockFile,
            .mockImage
        ]
        let newMessagePinning: MessagePinning? = MessagePinning(expirationDate: .unique)
        let newMentionedUserIds: [UserId] = [.unique]

        try database.writeSynchronously { session in
            let messageDTO = try session.createNewMessage(
                in: cid,
                messageId: .unique,
                text: newMessageText,
                pinning: newMessagePinning,
                command: newMessageCommand,
                arguments: newMessageArguments,
                parentMessageId: newMessageParentMessageId,
                attachments: newMessageAttachments,
                mentionedUserIds: newMentionedUserIds,
                showReplyInChannel: true,
                isSilent: false,
                isSystem: false,
                quotedMessageId: nil,
                createdAt: nil,
                skipPush: true,
                skipEnrichUrl: true,
                poll: nil,
                location: nil,
                restrictedVisibility: [],
                extraData: [:]
            )
            newMessageId = messageDTO.id
        }

        let loadedChannel: ChatChannel = try XCTUnwrap(database.viewContext.channel(cid: cid)).asModel()

        let messageDTO: MessageDTO = try XCTUnwrap(database.viewContext.message(id: newMessageId))
        XCTAssertEqual(messageDTO.skipPush, true)
        XCTAssertEqual(messageDTO.skipEnrichUrl, true)
        XCTAssertEqual(messageDTO.type, "reply")

        let loadedMessage: ChatMessage = try messageDTO.asModel()
        XCTAssertEqual(loadedMessage.text, newMessageText)
        XCTAssertEqual(loadedMessage.command, newMessageCommand)
        XCTAssertEqual(loadedMessage.arguments, newMessageArguments)
        XCTAssertEqual(loadedMessage.parentMessageId, newMessageParentMessageId)
        XCTAssertEqual(loadedMessage.author.id, currentUserId)
        XCTAssertEqual(loadedMessage.pinDetails?.expiresAt, newMessagePinning!.expirationDate)
        XCTAssertEqual(loadedMessage.pinDetails?.pinnedBy.id, currentUserId)
        XCTAssertNotNil(loadedMessage.pinDetails?.pinnedAt)
        // Assert the created date of the message is roughly "now"
        XCTAssertLessThan(loadedMessage.createdAt.timeIntervalSince(Date()), 0.1)
        XCTAssertEqual(loadedMessage.createdAt, loadedMessage.locallyCreatedAt)
        XCTAssertEqual(loadedMessage.createdAt, loadedMessage.updatedAt)
        XCTAssertEqual(
            loadedMessage._attachments.map { $0.uploadingState?.localFileURL },
            newMessageAttachments.map(\.localFileURL)
        )
        XCTAssertEqual(loadedChannel.latestMessages.first?.id, loadedMessage.id)
    }

    func test_createNewMessage_whenIsSystemMessage() throws {
        // Prepare the current user and channel first
        let cid: ChannelId = .unique
        let currentUserId: UserId = .unique

        try database.writeSynchronously { session in
            let currentUserPayload: CurrentUserPayload = .dummy(
                userId: currentUserId,
                role: .admin,
                extraData: [:]
            )

            try session.saveCurrentUser(payload: currentUserPayload)

            try session.saveChannel(payload: self.dummyPayload(with: cid))
        }

        // Create a new message
        nonisolated(unsafe) var newMessageId: MessageId!
        let newMessageText: String = .unique
        try database.writeSynchronously { session in
            let messageDTO = try session.createNewMessage(
                in: cid,
                messageId: .unique,
                text: newMessageText,
                pinning: nil,
                command: nil,
                arguments: nil,
                parentMessageId: nil,
                attachments: [],
                mentionedUserIds: [],
                showReplyInChannel: true,
                isSilent: false,
                isSystem: true,
                quotedMessageId: nil,
                createdAt: nil,
                skipPush: true,
                skipEnrichUrl: true,
                poll: nil,
                location: nil,
                restrictedVisibility: [],
                extraData: [:]
            )
            newMessageId = messageDTO.id
        }

        let messageDTO: MessageDTO = try XCTUnwrap(database.viewContext.message(id: newMessageId))
        XCTAssertEqual(messageDTO.type, "system")

        let loadedMessage: ChatMessage = try messageDTO.asModel()
        XCTAssertEqual(loadedMessage.text, newMessageText)
        XCTAssertEqual(loadedMessage.type, .system)
    }

    func test_createNewMessage_whenRegularMessageIsCreated_makesItChannelPreview() throws {
        // GIVEN
        let cid: ChannelId = .unique
        let channel: ChannelPayload = .dummy(channel: .dummy(cid: cid))

        let currentUserId: UserId = .unique
        let currentUser: CurrentUserPayload = .dummy(
            userId: currentUserId,
            role: .admin
        )

        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)
            try session.saveChannel(payload: channel)
        }

        // WHEN
        nonisolated(unsafe) var messageId: MessageId!
        try database.writeSynchronously { session in
            let messageDTO = try session.createNewMessage(
                in: cid,
                messageId: .unique,
                text: .unique,
                pinning: nil,
                command: nil,
                arguments: nil,
                parentMessageId: nil,
                attachments: [],
                mentionedUserIds: [],
                showReplyInChannel: false,
                isSilent: false,
                isSystem: false,
                quotedMessageId: nil,
                createdAt: nil,
                skipPush: false,
                skipEnrichUrl: false,
                poll: nil,
                location: nil,
                restrictedVisibility: [],
                extraData: [:]
            )
            messageId = messageDTO.id
        }

        // THEN
        let loadedChannel = try XCTUnwrap(database.viewContext.channel(cid: cid)).asModel()
        XCTAssertEqual(loadedChannel.latestMessages.first?.id, messageId)
    }

    func test_createNewMessage_whenThreadReplySentToChannelIsCreated_makesItChannelPreview() throws {
        // GIVEN
        let cid: ChannelId = .unique
        let channel: ChannelPayload = .dummy(channel: .dummy(cid: cid))

        let currentUserId: UserId = .unique
        let currentUser: CurrentUserPayload = .dummy(
            userId: currentUserId,
            role: .admin
        )

        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)
            try session.saveChannel(payload: channel)
        }

        // WHEN
        nonisolated(unsafe) var threadReplyId: MessageId!
        try database.writeSynchronously { session in
            let replyShownInChannelDTO = try session.createNewMessage(
                in: cid,
                messageId: .unique,
                text: .unique,
                pinning: nil,
                command: nil,
                arguments: nil,
                parentMessageId: .unique,
                attachments: [],
                mentionedUserIds: [],
                showReplyInChannel: true,
                isSilent: false,
                isSystem: false,
                quotedMessageId: nil,
                createdAt: nil,
                skipPush: false,
                skipEnrichUrl: false,
                poll: nil,
                location: nil,
                restrictedVisibility: [],
                extraData: [:]
            )
            threadReplyId = replyShownInChannelDTO.id
        }

        // THEN
        let loadedChannel = try XCTUnwrap(database.viewContext.channel(cid: cid)).asModel()
        XCTAssertEqual(loadedChannel.latestMessages.first?.id, threadReplyId)
    }

    func test_createNewMessage_whenThreadReplyIsCreated_doesNotMakeItChannelPreview() throws {
        // GIVEN
        let currentUserId: UserId = .unique
        let currentUser: CurrentUserPayload = .dummy(
            userId: currentUserId,
            role: .admin
        )

        let cid: ChannelId = .unique

        let previewMessage: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: currentUserId,
            cid: cid
        )

        let channel: ChannelPayload = .dummy(
            channel: .dummy(cid: cid),
            messages: [previewMessage]
        )

        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)
            try session.saveChannel(payload: channel)
        }

        var loadedChannel: ChatChannel? {
            try? database.viewContext.channel(cid: cid)?.asModel()
        }

        XCTAssertEqual(loadedChannel?.latestMessages.first?.id, previewMessage.id)

        // WHEN
        try database.writeSynchronously { session in
            try session.createNewMessage(
                in: cid,
                messageId: .unique,
                text: .unique,
                pinning: nil,
                command: nil,
                arguments: nil,
                parentMessageId: .unique,
                attachments: [],
                mentionedUserIds: [],
                showReplyInChannel: false,
                isSilent: false,
                isSystem: false,
                quotedMessageId: nil,
                createdAt: nil,
                skipPush: false,
                skipEnrichUrl: false,
                poll: nil,
                location: nil,
                restrictedVisibility: [],
                extraData: [:]
            )
        }

        // THEN
        XCTAssertEqual(loadedChannel?.latestMessages.first?.id, previewMessage.id)
        XCTAssertEqual(loadedChannel?.latestMessages.count, 1)
    }

    func test_createNewMessage_withoutExistingCurrentUser_throwsError() throws {
        let result = try waitFor { completion in
            database.write({ (session) in
                try session.createNewMessage(
                    in: .unique,
                    messageId: .unique,
                    text: .unique,
                    pinning: MessagePinning(expirationDate: .unique),
                    command: .unique,
                    arguments: .unique,
                    parentMessageId: .unique,
                    attachments: [],
                    mentionedUserIds: [.unique],
                    showReplyInChannel: true,
                    isSilent: false,
                    isSystem: false,
                    quotedMessageId: nil,
                    createdAt: nil,
                    skipPush: false,
                    skipEnrichUrl: false,
                    poll: nil,
                    location: nil,
                    restrictedVisibility: [],
                    extraData: [:]
                )
            }, completion: completion)
        }

        XCTAssert(result is ClientError.CurrentUserDoesNotExist)
    }

    func test_createNewMessage_withoutExistingChannel_throwsError() throws {
        // Save current user first
        _ = try waitFor {
            database.write({
                let currentUserPayload: CurrentUserPayload = .dummy(
                    userId: .unique,
                    role: .admin,
                    extraData: [:]
                )

                try $0.saveCurrentUser(payload: currentUserPayload)
            }, completion: $0)
        }

        // Try to create a new message
        let result = try waitFor { completion in
            database.write({ (session) in
                try session.createNewMessage(
                    in: .unique,
                    messageId: .unique,
                    text: .unique,
                    pinning: MessagePinning(expirationDate: .unique),
                    command: .unique,
                    arguments: .unique,
                    parentMessageId: .unique,
                    attachments: [],
                    mentionedUserIds: [.unique],
                    showReplyInChannel: true,
                    isSilent: false,
                    isSystem: false,
                    quotedMessageId: nil,
                    createdAt: nil,
                    skipPush: false,
                    skipEnrichUrl: false,
                    poll: nil,
                    location: nil,
                    restrictedVisibility: [],
                    extraData: [:]
                )
            }, completion: completion)
        }

        XCTAssert(result is ClientError.ChannelDoesNotExist)
    }

    func test_createNewMessage_updatesRelatedChannelFields() throws {
        // Prepare the current user and channel first
        let cid: ChannelId = .unique
        let currentUserId: UserId = .unique

        try database.writeSynchronously { session in
            let currentUserPayload: CurrentUserPayload = .dummy(
                userId: currentUserId,
                role: .admin,
                extraData: [:]
            )

            try session.saveCurrentUser(payload: currentUserPayload)

            try session.saveChannel(payload: self.dummyPayload(with: cid))
        }

        // Create a new message
        nonisolated(unsafe) var newMessageId: MessageId!
        let newMessageText: String = .unique

        try database.writeSynchronously { session in
            let messageDTO = try session.createNewMessage(
                in: cid,
                messageId: .unique,
                text: newMessageText,
                pinning: MessagePinning(expirationDate: .unique),
                quotedMessageId: nil,
                isSilent: false,
                isSystem: false,
                skipPush: false,
                skipEnrichUrl: false,
                extraData: [:]
            )
            newMessageId = messageDTO.id
        }

        let loadedMessage = try unwrapAsync(
            database.viewContext.message(id: newMessageId)
        )

        XCTAssertEqual(loadedMessage.channel!.lastMessageAt, loadedMessage.createdAt)
        XCTAssertEqual(loadedMessage.channel!.defaultSortingAt, loadedMessage.createdAt)
    }

    func test_createNewMessage_whenIsLiveLocation() throws {
        // Prepare the current user and channel first
        let cid: ChannelId = .unique
        let currentUserId: UserId = .unique
        let deviceId: DeviceId = .unique

        try database.writeSynchronously { session in
            let currentUserPayload: CurrentUserPayload = .dummy(
                userId: currentUserId,
                role: .admin,
                extraData: [:]
            )

            try session.saveCurrentUser(payload: currentUserPayload)
            try session.saveCurrentDevice(deviceId)
            try session.saveChannel(payload: self.dummyPayload(with: cid))
        }

        // Create a new message
        nonisolated(unsafe) var newMessageId: MessageId!
        let newMessageText: String = .unique
        try database.writeSynchronously { session in
            let messageDTO = try session.createNewMessage(
                in: cid,
                messageId: .unique,
                text: newMessageText,
                pinning: nil,
                command: nil,
                arguments: nil,
                parentMessageId: nil,
                attachments: [],
                mentionedUserIds: [],
                showReplyInChannel: true,
                isSilent: false,
                isSystem: true,
                quotedMessageId: nil,
                createdAt: nil,
                skipPush: true,
                skipEnrichUrl: true,
                poll: nil,
                location: .init(latitude: 10, longitude: 10, endAt: .distantFuture),
                restrictedVisibility: [],
                extraData: [:]
            )
            newMessageId = messageDTO.id
        }

        let messageDTO: MessageDTO = try XCTUnwrap(database.viewContext.message(id: newMessageId))
        XCTAssertEqual(messageDTO.isActiveLiveLocation, true)
        XCTAssertEqual(messageDTO.location?.latitude, 10)
        XCTAssertEqual(messageDTO.location?.longitude, 10)

        let loadedMessage: ChatMessage = try messageDTO.asModel()
        XCTAssertEqual(loadedMessage.sharedLocation?.isLiveSharingActive, true)
        XCTAssertEqual(loadedMessage.sharedLocation?.endAt, .distantFuture)
        XCTAssertEqual(loadedMessage.sharedLocation?.latitude, 10)
        XCTAssertEqual(loadedMessage.sharedLocation?.longitude, 10)
        XCTAssertEqual(loadedMessage.sharedLocation?.createdByDeviceId, deviceId)
    }

    func test_replies_linkedToParentMessage_onCreatingNewMessage() throws {
        // Create current user
        try database.createCurrentUser()

        let messageId: MessageId = .unique
        let cid: ChannelId = .unique

        // Create parent message
        try database.createMessage(id: messageId, cid: cid)

        // Get original reply count
        let originalReplyCount = database.viewContext.message(id: messageId)?.replyCount ?? 0

        // Reply messageId
        nonisolated(unsafe) var replyMessageId: MessageId?

        // Create new reply message
        try database.writeSynchronously { session in
            let replyDTO = try session.createNewMessage(
                in: cid,
                messageId: .unique,
                text: "Reply",
                pinning: nil,
                command: nil,
                arguments: nil,
                parentMessageId: messageId,
                attachments: [],
                mentionedUserIds: [],
                showReplyInChannel: false,
                isSilent: false,
                isSystem: false,
                quotedMessageId: nil,
                createdAt: nil,
                skipPush: false,
                skipEnrichUrl: false,
                poll: nil,
                location: nil,
                restrictedVisibility: [],
                extraData: [:]
            )
            // Get reply messageId
            replyMessageId = replyDTO.id
        }

        // Get parent message
        let parentMessage = database.viewContext.message(id: messageId)

        // Assert reply linked to parent message
        XCTAssert(parentMessage?.replies.first!.id == replyMessageId)
        XCTAssertEqual(parentMessage?.replyCount, originalReplyCount + 1)
    }

    func test_replies_linkedToParentMessage_onSavingMessagePayload() throws {
        // Create current user
        try database.createCurrentUser()

        let messageId: MessageId = .unique
        let cid: ChannelId = .unique

        // Create parent message
        try database.createMessage(id: messageId, cid: cid)

        // Reply messageId
        let replyMessageId: MessageId = .unique

        // Create payload for reply message
        let payload: MessagePayload = .dummy(
            messageId: replyMessageId,
            parentId: messageId,
            showReplyInChannel: false,
            authorUserId: .unique,
            text: "Reply",
            extraData: [:],
            cid: cid
        )

        // Save reply payload
        try database.writeSynchronously { session in
            try session.saveMessage(payload: payload, syncOwnReactions: true, cache: nil)
        }

        // Get parent message
        let parentMessage = database.viewContext.message(id: messageId)

        // Assert reply linked to parent message
        XCTAssert(parentMessage?.replies.first!.id == replyMessageId)
    }

    func test_attachmentsAreDeleted_whenMessageIsDeleted() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let attachmentIDs: [AttachmentId] = (0..<5).map {
            .init(cid: cid, messageId: messageId, index: $0)
        }

        // Create channel in the database.
        try database.createChannel(cid: cid)

        // Create message in the database.
        try database.createMessage(id: messageId, cid: cid)

        // Create message attachments in the database.
        try database.writeSynchronously { session in
            for id in attachmentIDs {
                try session.createNewAttachment(
                    attachment: [.mockFile, .mockImage, .init(payload: TestAttachmentPayload.unique)].randomElement()!,
                    id: id
                )
            }
        }

        var loadedAttachments: [AttachmentDTO] {
            attachmentIDs.compactMap {
                database.viewContext.attachment(id: $0)
            }
        }

        XCTAssertEqual(loadedAttachments.count, attachmentIDs.count)

        // Create message attachments in the database.
        try database.writeSynchronously { session in
            let message = try XCTUnwrap(session.message(id: messageId))
            session.delete(message: message)
        }

        XCTAssertEqual(loadedAttachments.count, 0)
    }

    func test_messageUpdateChannelsLastMessageAt_whenNewer() throws {
        let userId: UserId = .unique
        let messageId: MessageId = .unique
        let channelId: ChannelId = .unique
        // Save channel with some messages
        let channelPayload: ChannelPayload = dummyPayload(with: channelId, numberOfMessages: 5)
        let originalLastMessageAt: Date = channelPayload.channel.lastMessageAt ?? channelPayload.channel.createdAt
        try database.writeSynchronously {
            try $0.saveChannel(payload: channelPayload)
        }

        // Create a new message payload that's older than `channel.lastMessageAt`
        let olderMessagePayload: MessagePayload = .dummy(
            messageId: messageId,
            authorUserId: userId,
            createdAt: .unique(before: channelPayload.channel.lastMessageAt!),
            cid: channelId
        )
        assert(olderMessagePayload.createdAt < channelPayload.channel.lastMessageAt!)
        // Save the message payload and check `channel.lastMessageAt` is not updated by older message
        try database.writeSynchronously {
            try $0.saveMessage(payload: olderMessagePayload, syncOwnReactions: true, cache: nil)
        }
        var channel = try XCTUnwrap(database.viewContext.channel(cid: channelId))
        XCTAssertNearlySameDate(channel.lastMessageAt?.bridgeDate, originalLastMessageAt)

        // Create a new message payload that's newer than `channel.lastMessageAt`
        let newerMessagePayload: MessagePayload = .dummy(
            messageId: messageId,
            authorUserId: userId,
            createdAt: .unique(after: channelPayload.channel.lastMessageAt!),
            cid: channelId
        )
        assert(newerMessagePayload.createdAt > channelPayload.channel.lastMessageAt!)
        // Save the message payload and check `channel.lastMessageAt` is updated
        try database.writeSynchronously {
            try $0.saveMessage(payload: newerMessagePayload, syncOwnReactions: true, cache: nil)
        }
        channel = try XCTUnwrap(database.viewContext.channel(cid: channelId))
        XCTAssertEqual(channel.lastMessageAt?.bridgeDate, newerMessagePayload.createdAt)
    }

    func test_messageDoesNotUpdateChannelsLastMessageAt_whenSystemMessageAndSkipIsEnabled() throws {
        let userId: UserId = .unique
        let messageId: MessageId = .unique
        let channelId: ChannelId = .unique
        // Save channel with some messages
        let channelPayload: ChannelPayload = dummyPayload(
            with: channelId,
            numberOfMessages: 5,
            channelConfig: .mock(skipLastMsgAtUpdateForSystemMsg: true)
        )
        let originalLastMessageAt: Date = channelPayload.channel.lastMessageAt ?? channelPayload.channel.createdAt
        try database.writeSynchronously {
            try $0.saveChannel(payload: channelPayload)
        }

        // Create a new message payload that's older than `channel.lastMessageAt`
        let olderMessagePayload: MessagePayload = .dummy(
            messageId: messageId,
            authorUserId: userId,
            createdAt: .unique(before: channelPayload.channel.lastMessageAt!),
            cid: channelId
        )
        assert(olderMessagePayload.createdAt < channelPayload.channel.lastMessageAt!)
        // Save the message payload and check `channel.lastMessageAt` is not updated by older message
        try database.writeSynchronously {
            try $0.saveMessage(payload: olderMessagePayload, syncOwnReactions: true, cache: nil)
        }
        var channel = try XCTUnwrap(database.viewContext.channel(cid: channelId))
        XCTAssertNearlySameDate(channel.lastMessageAt?.bridgeDate, originalLastMessageAt)

        // Create a new message payload that's newer than `channel.lastMessageAt`
        let newerMessagePayload: MessagePayload = .dummy(
            type: .system,
            messageId: messageId,
            authorUserId: userId,
            createdAt: .unique(after: channelPayload.channel.lastMessageAt!),
            cid: channelId
        )
        assert(newerMessagePayload.createdAt > channelPayload.channel.lastMessageAt!)

        // Save the message payload and check `channel.lastMessageAt` is not updated.
        try database.writeSynchronously {
            try $0.saveMessage(payload: newerMessagePayload, syncOwnReactions: true, cache: nil)
        }
        channel = try XCTUnwrap(database.viewContext.channel(cid: channelId))
        XCTAssertNotEqual(channel.lastMessageAt?.bridgeDate, newerMessagePayload.createdAt)
    }

    func test_saveMultipleMessagesWithSameQuotedMessage() throws {
        // We check whether a message can be quoted by multiple other messages in the same channel
        // Here, secondMessage and thirdMessage quote the firstMessage

        let firstMessageId: MessageId = .unique
        let secondMessageId: MessageId = .unique
        let thirdMessageId: MessageId = .unique
        let currentUserId: UserId = .unique
        let messageAuthorId: UserId = .unique
        let channelId: ChannelId = .unique

        try database.createCurrentUser(id: currentUserId)
        try database.createChannel(cid: channelId, withMessages: false)

        var createdMessages: [MessagePayload] = []

        let messageIdToQuotedIdMapping = [
            secondMessageId: firstMessageId,
            thirdMessageId: firstMessageId
        ]

        let messageToBeQuoted: MessagePayload = .dummy(
            messageId: firstMessageId,
            quotedMessage: nil,
            attachments: [],
            authorUserId: messageAuthorId,
            latestReactions: [],
            ownReactions: [],
            cid: channelId,
            pinned: true,
            pinnedByUserId: .unique,
            pinnedAt: .unique,
            pinExpires: .unique
        )
        createdMessages.append(messageToBeQuoted)

        messageIdToQuotedIdMapping.forEach { (messageId, quotedMessageId) in
            let message: MessagePayload = .dummy(
                messageId: messageId,
                quotedMessage: .dummy(
                    messageId: quotedMessageId,
                    authorUserId: messageAuthorId,
                    cid: channelId
                ),
                attachments: [],
                authorUserId: messageAuthorId,
                latestReactions: [],
                ownReactions: [],
                cid: channelId,
                pinned: true,
                pinnedByUserId: .unique,
                pinnedAt: .unique,
                pinExpires: .unique
            )
            createdMessages.append(message)
        }

        try createdMessages.forEach { messagePayload in
            try database.writeSynchronously { session in
                // Save the message
                try session.saveMessage(payload: messagePayload, syncOwnReactions: true, cache: nil)
            }
        }

        var loadedMessages: [ChatMessage] = []
        try [firstMessageId, secondMessageId, thirdMessageId].forEach { messageId in
            // Load the messages one by one from the db and save them
            let loadedMessage: ChatMessage = try XCTUnwrap(
                database.viewContext.message(id: messageId)?.asModel()
            )
            loadedMessages.append(loadedMessage)
        }

        XCTAssertEqual(createdMessages.count, loadedMessages.count)

        // The very first message doesn't quote any message
        XCTAssertEqual(loadedMessages.first?.quotedMessage, nil)
        // The second message quotes the first message
        XCTAssertEqual(loadedMessages[1].quotedMessage?.id, createdMessages[0].id)
        // The third message also quotes the first message
        XCTAssertEqual(loadedMessages[2].quotedMessage?.id, createdMessages[0].id)
    }

    func test_saveMessagesWithNestedQuotedMessages() throws {
        // We check whether we can successfully nest quoted messages
        // i.e. A, B-quotes-A, C-quotes-B
        // Here, secondMessage and thirdMessage quote the firstMessage

        let firstMessageId: MessageId = .unique
        let secondMessageId: MessageId = .unique
        let thirdMessageId: MessageId = .unique
        let currentUserId: UserId = .unique
        let messageAuthorId: UserId = .unique
        let channelId: ChannelId = .unique

        try database.createCurrentUser(id: currentUserId)
        try database.createChannel(cid: channelId, withMessages: false)

        var createdMessages: [MessagePayload] = []

        let firstMessage: MessagePayload = .dummy(
            messageId: firstMessageId,
            quotedMessage: nil,
            attachments: [],
            authorUserId: messageAuthorId,
            latestReactions: [],
            ownReactions: [],
            cid: channelId,
            pinned: true,
            pinnedByUserId: .unique,
            pinnedAt: .unique,
            pinExpires: .unique
        )
        createdMessages.append(firstMessage)

        let secondMessage: MessagePayload = .dummy(
            messageId: secondMessageId,
            quotedMessage: firstMessage,
            attachments: [],
            authorUserId: messageAuthorId,
            latestReactions: [],
            ownReactions: [],
            cid: channelId,
            pinned: true,
            pinnedByUserId: .unique,
            pinnedAt: .unique,
            pinExpires: .unique
        )
        createdMessages.append(secondMessage)

        // Note that the third message contains a quotedMessageId instead of a quotedMessage
        let thirdMessage: MessagePayload = .dummy(
            messageId: thirdMessageId,
            quotedMessageId: secondMessageId,
            quotedMessage: nil,
            attachments: [],
            authorUserId: messageAuthorId,
            latestReactions: [],
            ownReactions: [],
            cid: channelId,
            pinned: true,
            pinnedByUserId: .unique,
            pinnedAt: .unique,
            pinExpires: .unique
        )
        createdMessages.append(thirdMessage)

        try createdMessages.forEach { messagePayload in
            try database.writeSynchronously { session in
                // Save the message
                try session.saveMessage(payload: messagePayload, syncOwnReactions: true, cache: nil)
            }
        }

        var loadedMessages: [ChatMessage] = []
        try [firstMessageId, secondMessageId, thirdMessageId].forEach { messageId in
            // Load the messages one by one from the db and save them
            let loadedMessage: ChatMessage = try XCTUnwrap(
                database.viewContext.message(id: messageId)?.asModel()
            )
            loadedMessages.append(loadedMessage)
        }

        XCTAssertEqual(createdMessages.count, loadedMessages.count)

        // The very first message doesn't quote any message
        XCTAssertEqual(loadedMessages.first?.quotedMessage, nil)
        // The second message quotes the first message
        XCTAssertEqual(loadedMessages[1].quotedMessage?.id, createdMessages[0].id)
        // The third message also quotes the first message
        XCTAssertEqual(loadedMessages[2].quotedMessage?.id, createdMessages[1].id)
    }

    func test_channelMessagesPredicate_shouldIncludeRepliesOnChannel() throws {
        let channelId: ChannelId = .unique
        try database.createChannel(cid: channelId, withMessages: false)

        let message: MessagePayload = .dummy(
            type: .regular,
            messageId: .unique,
            parentId: .unique,
            showReplyInChannel: true,
            attachments: [],
            authorUserId: .unique,
            createdAt: Date(timeIntervalSince1970: 1),
            cid: channelId
        )

        XCTAssertEqual(try checkChannelMessagesPredicateCount(channelId: channelId, message: message), 1)
    }

    func test_channelMessagesPredicate_shouldNotIncludeDeletedReplies() throws {
        let channelId: ChannelId = .unique
        try database.createChannel(cid: channelId, withMessages: false)
        let message: MessagePayload = .dummy(
            type: .deleted,
            messageId: .unique,
            parentId: .unique,
            attachments: [],
            authorUserId: .unique,
            createdAt: Date(timeIntervalSince1970: 1),
            cid: channelId
        )

        XCTAssertEqual(try checkChannelMessagesPredicateCount(channelId: channelId, message: message), 0)
    }

    func test_channelMessagesPredicate_shouldIncludeSystemMessages() throws {
        let channelId: ChannelId = .unique
        try database.createChannel(cid: channelId, withMessages: false)
        let message: MessagePayload = .dummy(
            type: .system,
            messageId: .unique,
            attachments: [],
            authorUserId: .unique,
            createdAt: Date(timeIntervalSince1970: 1),
            cid: channelId
        )

        XCTAssertEqual(try checkChannelMessagesPredicateCount(channelId: channelId, message: message), 1)
    }

    func test_channelMessagesPredicate_shouldIncludeEphemeralMessages() throws {
        let channelId: ChannelId = .unique
        try database.createChannel(cid: channelId, withMessages: false)
        let message: MessagePayload = .dummy(
            type: .ephemeral,
            messageId: .unique,
            attachments: [],
            authorUserId: .unique,
            createdAt: Date(timeIntervalSince1970: 1),
            cid: channelId
        )

        XCTAssertEqual(try checkChannelMessagesPredicateCount(channelId: channelId, message: message), 1)
    }

    func test_channelMessagesPredicate_shouldNotIncludeEphemeralMessagesOnThreads() throws {
        let channelId: ChannelId = .unique
        try database.createChannel(cid: channelId, withMessages: false)
        let message: MessagePayload = .dummy(
            type: .ephemeral,
            messageId: .unique,
            parentId: .unique,
            attachments: [],
            authorUserId: .unique,
            createdAt: Date(timeIntervalSince1970: 1),
            cid: channelId
        )

        XCTAssertEqual(try checkChannelMessagesPredicateCount(channelId: channelId, message: message), 0)
    }

    func test_channelMessagesPredicate_shouldIncludeRegularMessages() throws {
        let channelId: ChannelId = .unique
        try database.createChannel(cid: channelId, withMessages: false)
        let message: MessagePayload = .dummy(
            type: .regular,
            messageId: .unique,
            attachments: [],
            authorUserId: .unique,
            createdAt: Date(timeIntervalSince1970: 1),
            cid: channelId
        )

        XCTAssertEqual(try checkChannelMessagesPredicateCount(channelId: channelId, message: message), 1)
    }

    func test_channelMessagesPredicate_shouldIncludeDeletedMessages() throws {
        let channelId: ChannelId = .unique
        try database.createChannel(cid: channelId, withMessages: false)
        let message: MessagePayload = .dummy(
            type: .deleted,
            messageId: .unique,
            attachments: [],
            authorUserId: .unique,
            createdAt: Date(timeIntervalSince1970: 1),
            cid: channelId
        )

        XCTAssertEqual(try checkChannelMessagesPredicateCount(channelId: channelId, message: message), 1)
    }

    func test_channelMessagesPredicate_shouldIncludeDeletedRepliesInChannelMessages() throws {
        let channelId: ChannelId = .unique
        try database.createChannel(cid: channelId, withMessages: false)
        let message: MessagePayload = .dummy(
            type: .deleted,
            messageId: .unique,
            parentId: .unique,
            showReplyInChannel: true,
            attachments: [],
            authorUserId: .unique,
            createdAt: Date(timeIntervalSince1970: 1),
            cid: channelId
        )

        XCTAssertEqual(try checkChannelMessagesPredicateCount(channelId: channelId, message: message), 1)
    }

    func test_channelMessagesPredicate_shouldNotIncludeDeletedRepliesMessages() throws {
        let channelId: ChannelId = .unique
        try database.createChannel(cid: channelId, withMessages: false)
        let message: MessagePayload = .dummy(
            type: .deleted,
            messageId: .unique,
            parentId: .unique,
            showReplyInChannel: false,
            attachments: [],
            authorUserId: .unique,
            createdAt: Date(timeIntervalSince1970: 1),
            cid: channelId
        )

        XCTAssertEqual(try checkChannelMessagesPredicateCount(channelId: channelId, message: message), 0)
    }

    func test_channelMessagesPredicate_shouldNotIncludeHardDeletedMessages() throws {
        let channelId: ChannelId = .unique
        try database.createChannel(cid: channelId, withMessages: false)
        let message: MessagePayload = .dummy(
            type: .deleted,
            messageId: .unique,
            parentId: .unique,
            showReplyInChannel: true,
            attachments: [],
            authorUserId: .unique,
            createdAt: Date(timeIntervalSince1970: 1),
            cid: channelId
        )

        let predicateCount = try checkChannelMessagesPredicateCount(channelId: channelId, message: message, isHardDeleted: true)
        XCTAssertEqual(predicateCount, 0)
    }

    func test_channelMessagesPredicate_whenNewestMessageAt_shouldIgnoreNewerMessages() throws {
        let now = Date()
        let channelId: ChannelId = .unique
        let channelPayload = ChannelPayload.dummy(channel: .dummy(cid: channelId))
        try database.writeSynchronously { session in
            let channel = try session.saveChannel(payload: channelPayload)
            channel.newestMessageAt = now.bridgeDate
        }

        let message: MessagePayload = .dummy(createdAt: now.addingTimeInterval(10), cid: channelId)
        let predicateCount = try checkChannelMessagesPredicateCount(
            channelId: channelId,
            message: message
        )

        XCTAssertEqual(predicateCount, 0)
    }

    func test_channelMessagesPredicate_whenNewestMessageAtIsOlder_shouldNotIgnoreNewerMessages() throws {
        let now = Date()
        let channelId: ChannelId = .unique
        let channelPayload = ChannelPayload.dummy(channel: .dummy(cid: channelId))
        try database.writeSynchronously { session in
            let channel = try session.saveChannel(payload: channelPayload)
            channel.newestMessageAt = now.bridgeDate
        }

        let message: MessagePayload = .dummy(createdAt: now.addingTimeInterval(-10), cid: channelId)
        let predicateCount = try checkChannelMessagesPredicateCount(
            channelId: channelId,
            message: message
        )

        XCTAssertEqual(predicateCount, 1)
    }

    func test_channelMessagesPredicate_whenNewestMessageAt_whenFilterNewerMessagesIsFale_shouldNotIgnoreNewerMessages() throws {
        let now = Date()
        let channelId: ChannelId = .unique
        let channelPayload = ChannelPayload.dummy(channel: .dummy(cid: channelId))
        try database.writeSynchronously { session in
            let channel = try session.saveChannel(payload: channelPayload)
            channel.newestMessageAt = now.bridgeDate
        }

        let message: MessagePayload = .dummy(createdAt: now.addingTimeInterval(10), cid: channelId)
        let predicateCount = try checkChannelMessagesPredicateCount(
            channelId: channelId,
            message: message,
            filterNewerMessages: false
        )

        XCTAssertEqual(predicateCount, 1)
    }

    func test_channelMessagesPredicate_shouldNotIncludeDraftMessages() throws {
        // GIVEN
        let cid: ChannelId = .unique
        let currentUser: CurrentUserPayload = .dummy(userId: .unique, role: .user)
        let channelDetailPayload = ChannelDetailPayload.dummy(cid: cid)
        let channelPayload: ChannelPayload = .dummy(channel: channelDetailPayload)

        // Create a regular message
        let regularMessage = MessagePayload.dummy(
            messageId: .unique,
            text: "Regular message",
            cid: cid
        )

        // Create a draft message
        let draftPayload = DraftPayload.dummy(cid: cid, message: .dummy(text: "Draft message"))
        let threadDraftPayload = DraftPayload.dummy(cid: cid, message: .dummy(text: "Thread draft message"), parentId: regularMessage.id)

        // Save regular, draft message in the channel and draft message in the thread
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)
            let channel = try session.saveChannel(payload: channelPayload)
            try session.saveMessage(payload: regularMessage, channelDTO: channel, syncOwnReactions: false, cache: nil)
            try session.saveDraftMessage(payload: draftPayload, for: cid, cache: nil)
            try session.saveDraftMessage(payload: threadDraftPayload, for: cid, cache: nil)
        }

        // Create an observer with channelMessagesPredicate
        var receivedMessages: [ChatMessage] = []
        let observer = try createMessagesFRC(for: channelPayload) { _ in }
        receivedMessages = Array(observer.items)
        
        // Only the regular message should be included in the results
        XCTAssertEqual(receivedMessages.count, 1)
        XCTAssertEqual(receivedMessages.first?.id, regularMessage.id)
        XCTAssertEqual(receivedMessages.first?.text, regularMessage.text)
        XCTAssertEqual(database.viewContext.channel(cid: cid)?.draftMessage?.id, draftPayload.message.id)
    }

    func test_threadMessagesPredicate_shouldNotIncludeDraftMessages() throws {
        // GIVEN
        let cid: ChannelId = .unique
        let currentUser: CurrentUserPayload = .dummy(userId: .unique, role: .user)
        let channelDetailPayload = ChannelDetailPayload.dummy(cid: cid)
        let channelPayload: ChannelPayload = .dummy(channel: channelDetailPayload)
        let parentMessagePayload = MessagePayload.dummy(cid: cid)

        // Create a regular message
        let regularMessage = MessagePayload.dummy(
            type: .regular,
            messageId: .unique,
            parentId: parentMessagePayload.id,
            text: "Regular message",
            cid: cid
        )

        // Create a draft message
        let threadDraftPayload = DraftPayload.dummy(
            cid: cid, message: .dummy(text: "Thread draft message"), parentId: regularMessage.id
        )

        // Save regular, draft message in the channel and draft message in the thread
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)
            let channel = try session.saveChannel(payload: channelPayload)
            try session.saveMessage(payload: parentMessagePayload, channelDTO: channel, syncOwnReactions: false, cache: nil)
            let reply = try session.saveMessage(payload: regularMessage, syncOwnReactions: false, cache: nil)
            reply.showInsideThread = true
            try session.saveDraftMessage(payload: threadDraftPayload, for: cid, cache: nil)
        }

        // Create an observer with channelMessagesPredicate
        var receivedMessages: [ChatMessage] = []
        let observer = try createThreadMessagesFRC(for: parentMessagePayload) { _ in }
        receivedMessages = Array(observer.items)

        // Only the regular message should be included in the results
        XCTAssertEqual(receivedMessages.count, 1)
        XCTAssertEqual(receivedMessages.first?.id, regularMessage.id)
        XCTAssertEqual(receivedMessages.first?.text, regularMessage.text)
        XCTAssertEqual(database.viewContext.message(id: regularMessage.id)?.draftReply?.id, threadDraftPayload.message.id)
    }

    // MARK: - allAttachmentsAreUploadedOrEmptyPredicate()

    func test_allAttachmentsAreUploadedOrEmptyPredicate_whenEmpty_returnsMessages() throws {
        let request = NSFetchRequest<MessageDTO>(entityName: MessageDTO.entityName)
        request.sortDescriptors = [NSSortDescriptor(keyPath: \MessageDTO.defaultSortingKey, ascending: true)]
        request.predicate = MessageDTO.allAttachmentsAreUploadedOrEmptyPredicate()

        let cid = ChannelId.unique
        try database.createChannel(cid: cid, withMessages: false)
        let message: MessagePayload =
            .dummy(
                type: .regular,
                messageId: .unique,
                attachments: [],
                authorUserId: .unique,
                createdAt: Date(timeIntervalSince1970: 1),
                cid: cid
            )

        try database.writeSynchronously { session in
            try session.saveMessage(
                payload: message,
                syncOwnReactions: true,
                cache: nil
            )
        }

        var retrievedMessages: [MessageDTO] = []
        retrievedMessages = try database.viewContext.fetch(request)
        XCTAssertEqual(retrievedMessages.filter { msg in msg.id == message.id }.count, 1)
    }

    func test_allAttachmentsAreUploadedOrEmptyPredicate_whenAllUploaded_returnsMessages() throws {
        let request = NSFetchRequest<MessageDTO>(entityName: MessageDTO.entityName)
        request.sortDescriptors = [NSSortDescriptor(keyPath: \MessageDTO.defaultSortingKey, ascending: true)]
        request.predicate = MessageDTO.allAttachmentsAreUploadedOrEmptyPredicate()

        let cid = ChannelId.unique
        try database.createChannel(cid: cid, withMessages: false)
        let message: MessagePayload =
            .dummy(
                type: .regular,
                messageId: .unique,
                attachments: [],
                authorUserId: .unique,
                createdAt: Date(timeIntervalSince1970: 1),
                cid: cid
            )

        try database.writeSynchronously { session in
            let message = try session.saveMessage(
                payload: message,
                syncOwnReactions: true,
                cache: nil
            )

            let attachment1 = try session.saveAttachment(
                payload: .image(),
                id: .init(cid: cid, messageId: message.id, index: 1)
            )
            attachment1.localState = .uploaded

            let attachment2 = try session.saveAttachment(
                payload: .image(),
                id: .init(cid: cid, messageId: message.id, index: 2)
            )
            attachment2.localState = .uploaded

            message.attachments.insert(attachment1)
            message.attachments.insert(attachment2)
        }

        var retrievedMessages: [MessageDTO] = []
        retrievedMessages = try database.viewContext.fetch(request)
        XCTAssertEqual(retrievedMessages.filter { msg in msg.id == message.id }.count, 1)
    }

    func test_allAttachmentsAreUploadedOrEmptyPredicate_whenAllUploadedFromServer_returnsMessages() throws {
        let request = NSFetchRequest<MessageDTO>(entityName: MessageDTO.entityName)
        request.sortDescriptors = [NSSortDescriptor(keyPath: \MessageDTO.defaultSortingKey, ascending: true)]
        request.predicate = MessageDTO.allAttachmentsAreUploadedOrEmptyPredicate()

        let cid = ChannelId.unique
        try database.createChannel(cid: cid, withMessages: false)
        let message: MessagePayload =
            .dummy(
                type: .regular,
                messageId: .unique,
                attachments: [],
                authorUserId: .unique,
                createdAt: Date(timeIntervalSince1970: 1),
                cid: cid
            )

        try database.writeSynchronously { session in
            let message = try session.saveMessage(
                payload: message,
                syncOwnReactions: true,
                cache: nil
            )

            let attachment1 = try session.saveAttachment(
                payload: .image(),
                id: .init(cid: cid, messageId: message.id, index: 1)
            )
            attachment1.localState = nil

            let attachment2 = try session.saveAttachment(
                payload: .image(),
                id: .init(cid: cid, messageId: message.id, index: 2)
            )
            attachment2.localState = nil

            message.attachments.insert(attachment1)
            message.attachments.insert(attachment2)
        }

        var retrievedMessages: [MessageDTO] = []
        retrievedMessages = try database.viewContext.fetch(request)
        XCTAssertEqual(retrievedMessages.filter { msg in msg.id == message.id }.count, 1)
    }

    func test_allAttachmentsAreUploadedOrEmptyPredicate_whenSomeUploaded_shouldNotReturnMessages() throws {
        let request = NSFetchRequest<MessageDTO>(entityName: MessageDTO.entityName)
        request.sortDescriptors = [NSSortDescriptor(keyPath: \MessageDTO.defaultSortingKey, ascending: true)]
        request.predicate = MessageDTO.allAttachmentsAreUploadedOrEmptyPredicate()

        let cid = ChannelId.unique
        try database.createChannel(cid: cid, withMessages: false)
        let message: MessagePayload =
            .dummy(
                type: .regular,
                messageId: .unique,
                attachments: [],
                authorUserId: .unique,
                createdAt: Date(timeIntervalSince1970: 1),
                cid: cid
            )

        try database.writeSynchronously { session in
            let message = try session.saveMessage(
                payload: message,
                syncOwnReactions: true,
                cache: nil
            )

            let attachment1 = try session.saveAttachment(
                payload: .image(),
                id: .init(cid: cid, messageId: message.id, index: 1)
            )
            attachment1.localState = .uploaded

            let attachment2 = try session.saveAttachment(
                payload: .image(),
                id: .init(cid: cid, messageId: message.id, index: 2)
            )
            attachment2.localState = .pendingUpload

            message.attachments.insert(attachment1)
            message.attachments.insert(attachment2)
        }

        var retrievedMessages: [MessageDTO] = []
        retrievedMessages = try database.viewContext.fetch(request)
        XCTAssertEqual(retrievedMessages.filter { msg in msg.id == message.id }.count, 0)
    }

    // MARK: Count Other User Messages

    func test_countOtherUserMessages_whenThereAreNoMessages() {
        let cid = ChannelId.unique
        let createdAtFrom = Date()

        let count = MessageDTO.countOtherUserMessages(in: cid.rawValue, createdAtFrom: createdAtFrom, excludingMessageId: nil, context: database.viewContext)
        XCTAssertEqual(count, 0)
    }

    func test_countOtherUserMessages_whenThereAreOnlyOwnMessages() throws {
        let cid = ChannelId.unique
        let createdAtFrom = Date()
        let currentUserId = UserId.unique

        let channel = ChannelPayload.dummy(channel: .dummy(cid: cid))
        try database.writeSynchronously { session in
            try session.saveChannel(payload: channel)
            try session.saveCurrentUser(payload: .dummy(userId: currentUserId, role: .user))

            try (1...2).forEach { _ in
                let message = MessagePayload.dummy(
                    messageId: .unique,
                    authorUserId: currentUserId,
                    createdAt: createdAtFrom.addingTimeInterval(10),
                    cid: cid
                )
                try session.saveMessage(payload: message, syncOwnReactions: true, cache: nil)
            }
        }

        let count = MessageDTO.countOtherUserMessages(in: cid.rawValue, createdAtFrom: createdAtFrom, excludingMessageId: nil, context: database.viewContext)
        XCTAssertEqual(count, 0)
    }

    func test_countOtherUserMessages_whenThereAreOnlyOwnAndOtherMessages() throws {
        let cid = ChannelId.unique
        let createdAtFrom = Date()
        let currentUserId = UserId.unique

        let channel = ChannelPayload.dummy(channel: .dummy(cid: cid))
        try database.writeSynchronously { session in
            try session.saveChannel(payload: channel)
            try session.saveCurrentUser(payload: .dummy(userId: currentUserId, role: .user))

            try (1...2).forEach { _ in
                let message = MessagePayload.dummy(
                    messageId: .unique,
                    authorUserId: currentUserId,
                    createdAt: createdAtFrom.addingTimeInterval(10),
                    cid: cid
                )
                try session.saveMessage(payload: message, syncOwnReactions: true, cache: nil)
            }

            try (1...2).forEach { _ in
                let message = MessagePayload.dummy(
                    messageId: .unique,
                    authorUserId: .unique,
                    createdAt: createdAtFrom.addingTimeInterval(10),
                    cid: cid
                )
                try session.saveMessage(payload: message, syncOwnReactions: true, cache: nil)
            }
        }

        let count = MessageDTO.countOtherUserMessages(in: cid.rawValue, createdAtFrom: createdAtFrom, excludingMessageId: nil, context: database.viewContext)
        XCTAssertEqual(count, 2)
    }

    func test_countOtherUserMessages_whenThereAreMessagesWithVariousDates_onlyCountTheOnesEqualOrLater() throws {
        let cid = ChannelId.unique
        let createdAtFrom = Date()
        let currentUserId = UserId.unique

        let channel = ChannelPayload.dummy(channel: .dummy(cid: cid))
        try database.writeSynchronously { session in
            try session.saveChannel(payload: channel)
            try session.saveCurrentUser(payload: .dummy(userId: currentUserId, role: .user))

            try session.saveMessage(
                payload: .dummy(
                    messageId: .unique,
                    authorUserId: .unique,
                    createdAt: createdAtFrom.addingTimeInterval(-1),
                    cid: cid
                ),
                syncOwnReactions: false,
                cache: nil
            )

            try session.saveMessage(
                payload: .dummy(
                    messageId: .unique,
                    authorUserId: .unique,
                    createdAt: createdAtFrom,
                    cid: cid
                ),
                syncOwnReactions: false,
                cache: nil
            )

            try session.saveMessage(
                payload: .dummy(
                    messageId: .unique,
                    authorUserId: .unique,
                    createdAt: createdAtFrom.addingTimeInterval(1),
                    cid: cid
                ),
                syncOwnReactions: false,
                cache: nil
            )
        }

        let count = MessageDTO.countOtherUserMessages(in: cid.rawValue, createdAtFrom: createdAtFrom, excludingMessageId: nil, context: database.viewContext)
        XCTAssertEqual(count, 2)
    }

    // MARK: - Add Reaction

    func test_addReaction_noCurrentUser() {
        prepareEnvironment(createdUserId: nil, createdMessageId: nil)
        let result = runAddReaction(messageId: "message_id", type: "love")
        XCTAssertTrue(result.error is ClientError.CurrentUserDoesNotExist)
    }

    func test_addReaction_noExistingMessage() {
        prepareEnvironment(createdUserId: "an id", createdMessageId: nil)
        let result = runAddReaction(messageId: "message_id", type: "love")
        XCTAssertTrue(result.error is ClientError.MessageDoesNotExist)
    }

    func test_addReaction_messageContainsReaction() {
        let userId = "user_id"
        let messageId = "message_id"
        let reactionType: MessageReactionType = "reaction-type"
        // We create user and message
        prepareEnvironment(createdUserId: userId, createdMessageId: messageId)

        // We add the reaction to the message so that it already contains it
        let reactionId = makeReactionId(userId: userId, messageId: messageId, type: reactionType)
        addReactionToMessage(userId: userId, messageId: messageId, reactionId: reactionId)

        let result = runAddReaction(messageId: messageId, type: reactionType)
        XCTAssertNil(result.error)

        // Reaction ID should be returned
        XCTAssertEqual(result.value, reactionId)
        // The message should still contain those reactions
        let message = self.message(with: messageId)
        XCTAssertTrue(message?.latestReactions.contains { $0.type.rawValue == reactionType.rawValue } == true)
        XCTAssertTrue(message?.currentUserReactions.contains { $0.type.rawValue == reactionType.rawValue } == true)
        
        // Updates count, scores and groups optimistically
        XCTAssertEqual(message?.reactionCounts, [
            "other-id-1": 1,
            "other-id-2": 1,
            "reaction-type": 2
        ])
        XCTAssertEqual(message?.reactionScores, [
            "other-id-1": 1,
            "other-id-2": 1,
            "reaction-type": 2
        ])
        XCTAssertEqual(message?.reactionGroups["other-id-1"]?.count, 1)
        XCTAssertEqual(message?.reactionGroups["other-id-2"]?.count, 1)
        XCTAssertEqual(message?.reactionGroups["reaction-type"]?.count, 2)
        XCTAssertEqual(message?.reactionGroups["other-id-1"]?.sumScores, 1)
        XCTAssertEqual(message?.reactionGroups["other-id-2"]?.sumScores, 1)
        XCTAssertEqual(message?.reactionGroups["reaction-type"]?.sumScores, 2)
    }

    func test_addReaction_messageContainsReaction_updatesLocalState_pendingDelete() {
        let userId = "user_id"
        let messageId = "message_id"
        let reactionType: MessageReactionType = "reaction-type"
        // We create user and message
        prepareEnvironment(createdUserId: userId, createdMessageId: messageId)

        // We add the reaction to the message so that it already contains it
        let reactionId = makeReactionId(userId: userId, messageId: messageId, type: reactionType)
        addReactionToMessage(userId: userId, messageId: messageId, reactionId: reactionId)

        let result = runAddReaction(messageId: messageId, type: reactionType, localState: .pendingDelete)
        XCTAssertNil(result.error)

        // Reaction ID should be returned
        XCTAssertEqual(result.value, reactionId)
        // The message should still contain those reactions
        let message = self.message(with: messageId)
        XCTAssertEqual(reactionState(with: messageId, userId: userId, type: reactionType), .pendingDelete)
        // Reaction is NOT returned as part of the message model when it is .pendingDelete
        XCTAssertFalse(message?.latestReactions.contains { $0.type.rawValue == reactionType.rawValue } == true)
        XCTAssertFalse(message?.currentUserReactions.contains { $0.type.rawValue == reactionType.rawValue } == true)
    }

    func test_addReaction_messageContainsReaction_updatesLocalState_sending() {
        let userId = "user_id"
        let messageId = "message_id"
        let reactionType: MessageReactionType = "reaction-type"
        // We create user and message
        prepareEnvironment(createdUserId: userId, createdMessageId: messageId)

        // We add the reaction to the message so that it already contains it
        let reactionId = makeReactionId(userId: userId, messageId: messageId, type: reactionType)
        addReactionToMessage(userId: userId, messageId: messageId, reactionId: reactionId)

        let result = runAddReaction(messageId: messageId, type: reactionType, localState: .sending)
        XCTAssertNil(result.error)

        // Reaction ID should be returned
        XCTAssertEqual(result.value, reactionId)
        // The message should still contain those reactions
        let message = self.message(with: messageId)
        XCTAssertEqual(reactionState(with: messageId, userId: userId, type: reactionType), .sending)
        XCTAssertTrue(message?.latestReactions.contains { $0.type.rawValue == reactionType.rawValue } == true)
        XCTAssertTrue(message?.currentUserReactions.contains { $0.type.rawValue == reactionType.rawValue } == true)
    }

    func test_addReaction_messageDoesNotContainReaction() {
        let userId = "user_id"
        let messageId = "message_id"
        let reactionType: MessageReactionType = "reaction-type"
        // We create user and message
        prepareEnvironment(createdUserId: userId, createdMessageId: messageId)

        let result = runAddReaction(messageId: messageId, type: reactionType)
        XCTAssertNil(result.error)

        // Reaction ID should be returned
        let reactionId = makeReactionId(userId: userId, messageId: messageId, type: reactionType)
        XCTAssertEqual(result.value, reactionId)
        // The message should still contain those reactions
        let message = self.message(with: messageId)
        XCTAssertTrue(message?.latestReactions.contains { $0.type.rawValue == reactionType.rawValue } == true)
        XCTAssertTrue(message?.currentUserReactions.contains { $0.type.rawValue == reactionType.rawValue } == true)

        // Updates count, scores and groups optimistically
        XCTAssertEqual(message?.reactionCounts, [
            "reaction-type": 1
        ])
        XCTAssertEqual(message?.reactionScores, [
            "reaction-type": 1
        ])
        XCTAssertEqual(message?.reactionGroups["reaction-type"]?.count, 1)
        XCTAssertEqual(message?.reactionGroups["reaction-type"]?.sumScores, 1)
        XCTAssertNotNil(message?.reactionGroups["reaction-type"]?.firstReactionAt)
        XCTAssertNotNil(message?.reactionGroups["reaction-type"]?.lastReactionAt)
    }

    func test_addReaction_reactionDoesNotExistYet_updatesLocalState_pendingDelete() {
        let userId = "user_id"
        let messageId = "message_id"
        let reactionType: MessageReactionType = "reaction-type"
        // We create user and message
        prepareEnvironment(createdUserId: userId, createdMessageId: messageId)

        let result = runAddReaction(messageId: messageId, type: reactionType, localState: .pendingDelete)
        XCTAssertNil(result.error)

        // Reaction ID should be returned
        let reactionId = makeReactionId(userId: userId, messageId: messageId, type: reactionType)
        XCTAssertEqual(result.value, reactionId)
        // The message should still contain those reactions
        let message = self.message(with: messageId)
        XCTAssertEqual(reactionState(with: messageId, userId: userId, type: reactionType), .pendingDelete)
        // Reaction is NOT returned as part of the message model when it is .pendingDelete
        XCTAssertFalse(message?.latestReactions.contains { $0.type.rawValue == reactionType.rawValue } == true)
        XCTAssertFalse(message?.currentUserReactions.contains { $0.type.rawValue == reactionType.rawValue } == true)
    }

    func test_addReaction_reactionDoesNotExistYet_updatesLocalState_sending() {
        let userId = "user_id"
        let messageId = "message_id"
        let reactionType: MessageReactionType = "reaction-type"
        // We create user and message
        prepareEnvironment(createdUserId: userId, createdMessageId: messageId)

        let result = runAddReaction(messageId: messageId, type: reactionType, localState: .sending)
        XCTAssertNil(result.error)

        // Reaction ID should be returned
        let reactionId = makeReactionId(userId: userId, messageId: messageId, type: reactionType)
        XCTAssertEqual(result.value, reactionId)
        // The message should still contain those reactions
        let message = self.message(with: messageId)
        XCTAssertEqual(reactionState(with: messageId, userId: userId, type: reactionType), .sending)
        XCTAssertTrue(message?.latestReactions.contains { $0.type.rawValue == reactionType.rawValue } == true)
        XCTAssertTrue(message?.currentUserReactions.contains { $0.type.rawValue == reactionType.rawValue } == true)
    }

    func test_addReaction_whenEnforceUnique() throws {
        let userId = "user_id"
        let messageId = "message_id"
        prepareEnvironment(createdUserId: userId, createdMessageId: messageId)
        
        // Mock own reactions
        let ownReactions = [1, 2, 3]
        ownReactions.forEach {
            let reactionType = MessageReactionType(rawValue: "reaction-type-\($0)")
            let reactionId = makeReactionId(userId: userId, messageId: messageId, type: reactionType)
            try? database.writeSynchronously { session in
                let message = session.message(id: messageId)
                message?.ownReactions.append(reactionId)
                message?.latestReactions.append(reactionId)
            }
        }
        
        // Mock other user reactions
        let otherUserReactions = ["other1", "other2"]
        otherUserReactions.forEach { reactionId in
            try? database.writeSynchronously { session in
                let message = session.message(id: messageId)
                message?.latestReactions.append(reactionId)
            }
        }
        
        // Mock reaction scores and counts
        try? database.writeSynchronously { session in
            let message = session.message(id: messageId)
            message?.reactionScores = [
                "other-type": 3,
                "reaction-type-1": 3,
                "reaction-type-2": 3,
                "reaction-type-3": 3
            ]
            message?.reactionCounts = [
                "other-type": 3,
                "reaction-type-1": 4,
                "reaction-type-2": 4,
                "reaction-type-3": 4
            ]
            let context = self.database.writableContext
            message?.reactionGroups = [
                .init(type: "other-type", sumScores: 3, count: 3, firstReactionAt: .unique, lastReactionAt: .unique, context: context),
                .init(type: "reaction-type-1", sumScores: 3, count: 4, firstReactionAt: .unique, lastReactionAt: .unique, context: context),
                .init(type: "reaction-type-2", sumScores: 3, count: 4, firstReactionAt: .unique, lastReactionAt: .unique, context: context),
                .init(type: "reaction-type-3", sumScores: 3, count: 4, firstReactionAt: .unique, lastReactionAt: .unique, context: context)
            ]
        }
        
        var message: MessageDTO? { self.database.viewContext.message(id: messageId) }
        
        XCTAssertEqual(message?.ownReactions.count, 3)
        XCTAssertEqual(message?.latestReactions.count, 5)
        
        let reactionType: MessageReactionType = "reaction-type-4"
        let result = runAddReaction(messageId: messageId, type: reactionType, localState: .sending, enforceUnique: true)
        XCTAssertNil(result.error)
        let reactionAdded = try XCTUnwrap(result.value)
        
        XCTAssertEqual(message?.ownReactions, [reactionAdded])
        XCTAssertEqual(Set(message?.latestReactions ?? []), Set([reactionAdded, "other1", "other2"]))
        XCTAssertEqual(message?.reactionScores, [
            "other-type": 3,
            "reaction-type-1": 2,
            "reaction-type-2": 2,
            "reaction-type-3": 2,
            "reaction-type-4": 1
        ])
        XCTAssertEqual(message?.reactionCounts, [
            "other-type": 3,
            "reaction-type-1": 3,
            "reaction-type-2": 3,
            "reaction-type-3": 3,
            "reaction-type-4": 1
        ])

        XCTAssertEqual(message?.reactionGroups["other-type"]?.sumScores, 3)
        XCTAssertEqual(message?.reactionGroups["reaction-type-1"]?.sumScores, 2)
        XCTAssertEqual(message?.reactionGroups["reaction-type-2"]?.sumScores, 2)
        XCTAssertEqual(message?.reactionGroups["reaction-type-3"]?.sumScores, 2)
        XCTAssertEqual(message?.reactionGroups["reaction-type-4"]?.sumScores, 1)

        XCTAssertEqual(message?.reactionGroups["other-type"]?.count, 3)
        XCTAssertEqual(message?.reactionGroups["reaction-type-1"]?.count, 3)
        XCTAssertEqual(message?.reactionGroups["reaction-type-2"]?.count, 3)
        XCTAssertEqual(message?.reactionGroups["reaction-type-3"]?.count, 3)
        XCTAssertEqual(message?.reactionGroups["reaction-type-4"]?.count, 1)
    }

    // MARK: - removeReaction

    func test_removeReaction_whenOnlyOneReactionExists() throws {
        let userId = "user_id"
        let messageId = "message_id"
        let reactionType: MessageReactionType = "reaction-type"
        // We create user and message
        prepareEnvironment(createdUserId: userId, createdMessageId: messageId)

        // We add the reaction to the message so that it already contains it
        let reactionId = makeReactionId(userId: userId, messageId: messageId, type: reactionType)
        addReactionToMessage(userId: userId, messageId: messageId, reactionId: reactionId)

        let error = runRemoveReaction(messageId: messageId, type: reactionType)
        XCTAssertNil(error)

        // The message should not contain those reactions
        let message = try XCTUnwrap(self.message(with: messageId))
        XCTAssertTrue(message.latestReactions.contains { $0.type.rawValue == reactionType.rawValue } == false)
        XCTAssertTrue(message.currentUserReactions.contains { $0.type.rawValue == reactionType.rawValue } == false)

        // Updates count, scores and groups optimistically
        XCTAssertEqual(2, message.reactionCounts.count)
        XCTAssertEqual(1, message.reactionCounts["other-id-1"])
        XCTAssertEqual(1, message.reactionCounts["other-id-2"])
        
        XCTAssertEqual(2, message.reactionScores.count)
        XCTAssertEqual(1, message.reactionScores["other-id-1"])
        XCTAssertEqual(1, message.reactionScores["other-id-2"])
        
        XCTAssertEqual(message.reactionGroups["other-id-1"]?.count, 1)
        XCTAssertEqual(message.reactionGroups["other-id-2"]?.count, 1)
        XCTAssertEqual(message.reactionGroups[reactionType]?.count, nil)
        XCTAssertEqual(message.reactionGroups["other-id-1"]?.sumScores, 1)
        XCTAssertEqual(message.reactionGroups["other-id-2"]?.sumScores, 1)
        XCTAssertEqual(message.reactionGroups[reactionType]?.sumScores, nil)
    }

    func test_removeReaction_whenMultipleReactionsExist() {
        let userId = "user_id"
        let messageId = "message_id"
        let reactionType: MessageReactionType = "reaction-type"
        // We create user and message
        prepareEnvironment(createdUserId: userId, createdMessageId: messageId)

        // We add the reaction to the message so that it already contains it
        _ = runAddReaction(messageId: messageId, type: reactionType)
        // Add reaction twice
        _ = runAddReaction(messageId: messageId, type: reactionType)

        XCTAssertEqual(self.message(with: messageId)?.reactionCounts, [
            "reaction-type": 2
        ])
        XCTAssertEqual(self.message(with: messageId)?.reactionScores, [
            "reaction-type": 2
        ])

        let error = runRemoveReaction(messageId: messageId, type: reactionType)
        XCTAssertNil(error)

        // The message should not contain those reactions
        let message = self.message(with: messageId)
        XCTAssertTrue(message?.latestReactions.contains { $0.type.rawValue == reactionType.rawValue } == false)
        XCTAssertTrue(message?.currentUserReactions.contains { $0.type.rawValue == reactionType.rawValue } == false)

        // Updates count, scores and groups optimistically
        XCTAssertEqual(message?.reactionCounts, [
            "reaction-type": 1
        ])
        XCTAssertEqual(message?.reactionScores, [
            "reaction-type": 1
        ])

        XCTAssertEqual(message?.reactionGroups["reaction-type"]?.count, 1)
        XCTAssertEqual(message?.reactionGroups["reaction-type"]?.sumScores, 1)
    }

    // MARK: - ReactionString

    func test_reactionStringExtensions_reactionType_reactionUserId() {
        let userId = "user_id"
        let messageId = "message_id"
        let type: MessageReactionType = "fake"
        prepareEnvironment(createdUserId: userId, createdMessageId: messageId)

        let result = runAddReaction(messageId: messageId, type: type, localState: .sending)

        XCTAssertEqual(result.value?.reactionType, "fake")
        XCTAssertEqual(result.value?.reactionUserId, "user_id")
    }

    // MARK: - loadCurrentUserMessages

    func test_loadCurrentUserMessages_returnsMatch() {
        XCTAssertTrue(
            saveMessageAndCheckLoadCurrentUserMessagesReturnsIt(
                .dummy(
                    messageId: .unique,
                    authorUserId: .unique,
                    cid: .unique
                )
            )
        )
    }

    func test_loadCurrentUserMessages_doesNotReturnDeletedMessage() {
        XCTAssertFalse(
            saveMessageAndCheckLoadCurrentUserMessagesReturnsIt(
                .dummy(
                    type: .deleted,
                    messageId: .unique,
                    authorUserId: .unique,
                    deletedAt: .init(),
                    cid: .unique
                )
            )
        )
    }

    func test_loadCurrentUserMessages_doesNotReturnMessageAuthoredByAnotherUser() {
        XCTAssertFalse(
            saveMessageAndCheckLoadCurrentUserMessagesReturnsIt(
                .dummy(
                    messageId: .unique,
                    authorUserId: .unique,
                    cid: .unique
                ),
                saveAuthorAsCurrentUser: false
            )
        )
    }

    func test_loadCurrentUserMessages_doesNotReturnMessageFromAnotherChannel() {
        XCTAssertFalse(
            saveMessageAndCheckLoadCurrentUserMessagesReturnsIt(
                .dummy(
                    messageId: .unique,
                    authorUserId: .unique,
                    cid: .unique
                ),
                lookInAnotherChannel: true
            )
        )
    }

    func test_loadCurrentUserMessages_doesNotReturnMessageBeforeTimewindow() {
        let message: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique
        )

        XCTAssertFalse(
            saveMessageAndCheckLoadCurrentUserMessagesReturnsIt(
                message,
                createdAtFrom: message.createdAt.addingTimeInterval(1),
                createdAtThrough: message.createdAt.addingTimeInterval(2)
            )
        )
    }

    func test_loadCurrentUserMessages_doesNotReturnMessageAtTimewindowLowerBound() {
        let message: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique
        )

        XCTAssertFalse(
            saveMessageAndCheckLoadCurrentUserMessagesReturnsIt(
                message,
                createdAtFrom: message.createdAt,
                createdAtThrough: message.createdAt.addingTimeInterval(10)
            )
        )
    }

    func test_loadCurrentUserMessages_returnsMessageAtTimewindowUpperBound() {
        let message: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique
        )

        XCTAssertTrue(
            saveMessageAndCheckLoadCurrentUserMessagesReturnsIt(
                message,
                createdAtFrom: message.createdAt.addingTimeInterval(-10),
                createdAtThrough: message.createdAt
            )
        )
    }

    func test_loadCurrentUserMessages_doesNotReturnsMessageAfterTimewindow() {
        let message: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique
        )

        XCTAssertFalse(
            saveMessageAndCheckLoadCurrentUserMessagesReturnsIt(
                message,
                createdAtFrom: message.createdAt.addingTimeInterval(-20),
                createdAtThrough: message.createdAt.addingTimeInterval(-10)
            )
        )
    }

    func test_loadCurrentUserMessages_doesNotReturnsMessageWithLocalState() {
        let message: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique
        )

        for localState: LocalMessageState in [
            .pendingSend, .sending, .sendingFailed,
            .deleting, .deletingFailed,
            .pendingSync, .syncing, .syncingFailed
        ] {
            XCTAssertFalse(
                saveMessageAndCheckLoadCurrentUserMessagesReturnsIt(
                    message,
                    messageLocalState: localState
                )
            )
        }
    }

    func test_loadCurrentUserMessages_doesNotReturnsTruncatedMessage() {
        let truncatedAt = Date()

        let message: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique,
            createdAt: truncatedAt.addingTimeInterval(-10)
        )

        XCTAssertFalse(
            saveMessageAndCheckLoadCurrentUserMessagesReturnsIt(message, channelTruncatedAt: truncatedAt)
        )
    }

    // MARK: - loadCurrentUserMessages

    func test_load_sortsMessagesByCreationDateDescending() throws {
        // GIVEN
        let cid = ChannelId.unique
        try database.createChannel(cid: cid, withMessages: false)

        let earlierMessage: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique,
            createdAt: .init(),
            cid: cid
        )

        let laterMessage: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique,
            createdAt: earlierMessage.createdAt.addingTimeInterval(10),
            cid: cid
        )

        try database.writeSynchronously { session in
            for message in [earlierMessage, laterMessage] {
                try session.saveMessage(
                    payload: message,
                    syncOwnReactions: false,
                    cache: nil
                )
            }
        }

        let earlierMessageDTO = try XCTUnwrap(database.viewContext.message(id: earlierMessage.id))
        let laterMessageDTO = try XCTUnwrap(database.viewContext.message(id: laterMessage.id))

        // WHEN
        let results = MessageDTO.load(
            for: cid.rawValue,
            limit: 10,
            offset: 0,
            shouldShowShadowedMessages: true,
            context: database.viewContext
        )

        // THEN
        XCTAssertEqual(results.first, laterMessageDTO)
        XCTAssertEqual(results.last, earlierMessageDTO)
        XCTAssertEqual(results.count, 2)
    }

    func test_load_respectsChannelID() throws {
        // GIVEN
        let cid = ChannelId.unique
        let anotherCid = ChannelId.unique
        try database.createChannel(cid: cid, withMessages: false)
        try database.createChannel(cid: anotherCid, withMessages: false)

        let channelMessage: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique,
            cid: cid
        )

        let anotherChannelMessage: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique,
            cid: anotherCid
        )

        try database.writeSynchronously { session in
            try session.saveMessage(
                payload: channelMessage,
                syncOwnReactions: false,
                cache: nil
            )
            try session.saveMessage(
                payload: anotherChannelMessage,
                syncOwnReactions: false,
                cache: nil
            )
        }

        let channelMessageDTO = try XCTUnwrap(database.viewContext.message(id: channelMessage.id))

        // WHEN
        let results = MessageDTO.load(
            for: cid.rawValue,
            limit: 10,
            offset: 0,
            shouldShowShadowedMessages: true,
            context: database.viewContext
        )

        // THEN
        XCTAssertEqual(Set(results), [channelMessageDTO])
    }

    func test_load_respectsLimit() throws {
        // GIVEN
        let limit = 1
        let channel: ChannelDetailPayload = .dummy()
        try database.createChannel(cid: channel.cid, withMessages: false)

        try database.writeSynchronously { session in
            for _ in 0..<5 {
                try session.saveMessage(
                    payload: .dummy(
                        messageId: .unique,
                        authorUserId: .unique,
                        cid: channel.cid
                    ),
                    syncOwnReactions: false,
                    cache: nil
                )
            }
        }

        // WHEN
        let results = MessageDTO.load(
            for: channel.cid.rawValue,
            limit: limit,
            offset: 0,
            shouldShowShadowedMessages: true,
            context: database.viewContext
        )

        // THEN
        XCTAssertEqual(results.count, limit)
    }

    func test_load_respectsOffset() throws {
        // GIVEN
        let offset = 5
        let channel: ChannelDetailPayload = .dummy()

        let targetMessage: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique,
            createdAt: .init(),
            cid: channel.cid
        )

        try database.writeSynchronously { session in
            try session.saveChannel(payload: channel, query: nil, cache: nil)
            try session.saveMessage(
                payload: targetMessage,
                syncOwnReactions: false,
                cache: nil
            )

            for i in 1...offset {
                try session.saveMessage(
                    payload: .dummy(
                        messageId: .unique,
                        authorUserId: .unique,
                        createdAt: targetMessage.createdAt.addingTimeInterval(Double(i)),
                        cid: channel.cid
                    ),
                    syncOwnReactions: false,
                    cache: nil
                )
            }
        }

        let targetMessageDTO = try XCTUnwrap(database.viewContext.message(id: targetMessage.id))

        // WHEN
        let results = MessageDTO.load(
            for: channel.cid.rawValue,
            limit: 10,
            offset: offset,
            shouldShowShadowedMessages: true,
            context: database.viewContext
        )

        // THEN
        XCTAssertEqual(Set(results), [targetMessageDTO])
    }

    func test_load_showShadowedMessagesIsTrue() throws {
        // GIVEN
        let channel: ChannelDetailPayload = .dummy()

        let shadowedMessage: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique,
            createdAt: .init(),
            cid: channel.cid,
            isShadowed: true
        )

        try database.writeSynchronously { session in
            try session.saveChannel(payload: channel, query: nil, cache: nil)
            try session.saveMessage(
                payload: shadowedMessage,
                syncOwnReactions: false,
                cache: nil
            )
        }

        let shadowedMessageDTO = try XCTUnwrap(database.viewContext.message(id: shadowedMessage.id))

        // WHEN
        let results = MessageDTO.load(
            for: channel.cid.rawValue,
            limit: 10,
            offset: 0,
            shouldShowShadowedMessages: true,
            context: database.viewContext
        )

        // THEN
        XCTAssertEqual(Set(results), [shadowedMessageDTO])
    }

    func test_load_showShadowedMessagesIsFalse() throws {
        // GIVEN
        let channel: ChannelDetailPayload = .dummy()

        let shadowedMessage: MessagePayload = .dummy(
            messageId: .unique,
            authorUserId: .unique,
            createdAt: .init(),
            cid: channel.cid,
            isShadowed: true
        )

        try database.writeSynchronously { session in
            try session.saveChannel(payload: channel, query: nil, cache: nil)
            try session.saveMessage(
                payload: shadowedMessage,
                syncOwnReactions: false,
                cache: nil
            )
        }

        // WHEN
        let results = MessageDTO.load(
            for: channel.cid.rawValue,
            limit: 10,
            offset: 0,
            shouldShowShadowedMessages: false,
            context: database.viewContext
        )

        // THEN
        XCTAssertTrue(results.isEmpty)
    }

    // MARK: - fetchLimit and batchSzie

    func test_messagesFetchRequest_shouldHaveFetchLimitAndBatchSize() {
        let fetchRequest = MessageDTO.messagesFetchRequest(
            for: .unique,
            pageSize: 20,
            shouldShowShadowedMessages: false
        )

        XCTAssertEqual(fetchRequest.fetchBatchSize, 20)
        XCTAssertEqual(fetchRequest.fetchLimit, 20)
    }

    func test_repliesFetchRequest_shouldHaveFetchLimitAndBatchSize() {
        let fetchRequest = MessageDTO.repliesFetchRequest(
            for: .unique,
            pageSize: 20,
            shouldShowShadowedMessages: false
        )

        XCTAssertEqual(fetchRequest.fetchBatchSize, 20)
        XCTAssertEqual(fetchRequest.fetchLimit, 20)
    }

    // MARK: Rescue messages stuck in .sending

    func test_rescueMessagesStuckInSending_setsStateToPendingSend_whenNeeded() throws {
        // Given
        let channelId = ChannelId.unique
        let deletingMessageId = MessageId.unique
        let pendingSendMessageId = MessageId.unique
        let sendingMessageId = MessageId.unique
        let sendingMessageIdWithAttachments = MessageId.unique

        let pairs: [(MessageId, LocalMessageState, [MessageAttachmentPayload])] = [
            (deletingMessageId, .deleting, []),
            (pendingSendMessageId, .pendingSend, []),
            (sendingMessageId, .sending, []),
            (sendingMessageIdWithAttachments, .sending, [.dummy(), .dummy()])
        ]

        try database.writeSynchronously { session in
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: channelId)))

            try pairs.forEach { id, state, attachments in
                let message = try session.saveMessage(
                    payload: .dummy(messageId: id, attachments: attachments, cid: channelId),
                    syncOwnReactions: false,
                    cache: nil
                )
                message.localMessageState = state
            }
        }

        let sendingMessages = MessageDTO.loadSendingMessages(context: database.viewContext)
        XCTAssertEqual(sendingMessages.count, 2)
        XCTAssertNotNil(sendingMessages.first(where: { $0.id == sendingMessageId }))
        XCTAssertNotNil(sendingMessages.first(where: { $0.id == sendingMessageIdWithAttachments }))

        // When
        try database.writeSynchronously {
            $0.rescueMessagesStuckInSending()
        }

        // Then
        XCTAssertEqual(MessageDTO.loadSendingMessages(context: database.viewContext).count, 0)
        XCTAssertEqual(database.viewContext.message(id: sendingMessageId)?.localMessageState, .pendingSend)
        XCTAssertEqual(database.viewContext.message(id: sendingMessageIdWithAttachments)?.localMessageState, .pendingSend)
        XCTAssertEqual(database.viewContext.message(id: pendingSendMessageId)?.localMessageState, .pendingSend)
        XCTAssertEqual(database.viewContext.message(id: deletingMessageId)?.localMessageState, .deleting)
    }

    func test_rescueMessagesStuckInSending_restartsInProgressAttachments() throws {
        // Given
        let channelId = ChannelId.unique
        let messageId = MessageId.unique

        try database.writeSynchronously { session in
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: channelId)))

            let message = try session.saveMessage(
                payload: .dummy(messageId: messageId, attachments: [], cid: channelId),
                syncOwnReactions: false,
                cache: nil
            )
            message.localMessageState = .sending

            let attachment1 = try session.saveAttachment(
                payload: .audio(), id: .init(cid: channelId, messageId: messageId, index: 1)
            )
            let attachment2 = try session.saveAttachment(
                payload: .audio(), id: .init(cid: channelId, messageId: messageId, index: 2)
            )
            let attachment3 = try session.saveAttachment(
                payload: .audio(), id: .init(cid: channelId, messageId: messageId, index: 3)
            )
            let attachment4 = try session.saveAttachment(
                payload: .audio(), id: .init(cid: channelId, messageId: messageId, index: 4)
            )

            attachment1.localState = .uploading(progress: 0)
            attachment2.localState = .uploading(progress: 0)
            attachment3.localState = .uploaded
            attachment4.localState = nil
        }

        let message = try XCTUnwrap(database.viewContext.message(id: messageId))
        XCTAssertEqual(message.attachments.count, 4)

        var inProgressAttachments: [AttachmentDTO] {
            AttachmentDTO.loadInProgressAttachments(context: database.viewContext)
        }
        XCTAssertEqual(inProgressAttachments.count, 2)

        // When
        try database.writeSynchronously {
            $0.rescueMessagesStuckInSending()
        }

        // Then
        XCTAssertEqual(inProgressAttachments.count, 0)
        XCTAssertEqual(message.attachments.filter { $0.localState == .pendingUpload }.count, 2)
    }

    // MARK: - isLocalOnly

    func test_isLocalOnly_whenLocalMessageStateIsLocalOnly_returnsTrue() throws {
        let message = try createMessage(with: .dummy(cid: .unique))
        message.localMessageState = .pendingSend

        XCTAssertEqual(message.isLocalOnly, true)
    }

    func test_isLocalOnly_whenLocalMessageStateIsNil_whenTypeIsEphemeral_returnsTrue() throws {
        let message = try createMessage(with: .dummy(cid: .unique))
        message.localMessageState = nil
        message.type = MessageType.ephemeral.rawValue

        XCTAssertEqual(message.isLocalOnly, true)
    }

    func test_isLocalOnly_whenLocalMessageStateIsNil_whenTypeIsError_returnsTrue() throws {
        let message = try createMessage(with: .dummy(cid: .unique))
        message.localMessageState = nil
        message.type = MessageType.error.rawValue

        XCTAssertEqual(message.isLocalOnly, true)
    }

    func test_isLocalOnly_whenLocalMessageStateIsNil_whenTypeNotEphemeralOrError_returnsFalse() throws {
        let message = try createMessage(with: .dummy(cid: .unique))
        message.localMessageState = nil
        message.type = MessageType.regular.rawValue

        XCTAssertEqual(message.isLocalOnly, false)
    }

    // MARK: - message.cid

    func test_cid_whenChannelIsDeleted_thenCidNotNil() throws {
        // GIVEN
        let messagePayload = MessagePayload.dummy(cid: .unique)
        let channelId = ChannelId.unique
        try database.writeSynchronously { session in
            let channelDTO = try session.saveChannel(payload: .dummy(channel: .dummy(cid: channelId)))
            try session.saveMessage(payload: messagePayload, channelDTO: channelDTO, syncOwnReactions: false, cache: nil)
        }

        // WHEN
        try database.writeSynchronously { session in
            session.removeChannels(cids: Set([channelId]))
        }

        // THEN
        let messageDTO = try XCTUnwrap(database.viewContext.message(id: messagePayload.id))
        let messageModel = try messageDTO.asModel()
        XCTAssertNotNil(messageDTO.cid)
        XCTAssertNotNil(messageModel.cid)
    }

    // MARK: Max depth

    func test_asModel_onlyFetchesUntilCertainRelationship() throws {
        let cid = ChannelId.unique

        // GIVEN
        let quoted3MessagePayload: MessagePayload = .dummy(messageId: .unique, cid: cid)
        let quoted2MessagePayload: MessagePayload = .dummy(
            messageId: .unique,
            quotedMessageId: quoted3MessagePayload.id,
            quotedMessage: quoted3MessagePayload,
            cid: cid
        )

        let quoted1MessagePayload: MessagePayload = .dummy(
            messageId: .unique,
            quotedMessageId: quoted2MessagePayload.id,
            quotedMessage: quoted2MessagePayload,
            cid: cid
        )

        let messagePayload: MessagePayload = .dummy(
            messageId: .unique,
            quotedMessageId: quoted1MessagePayload.id,
            quotedMessage: quoted1MessagePayload,
            cid: cid
        )

        let channelPayload: ChannelPayload = .dummy(
            channel: .dummy(cid: cid),
            messages: [
                messagePayload
            ]
        )
        let userId = UserId.unique

        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: .dummy(userId: userId, role: .user))
            try session.saveChannel(payload: channelPayload)
        }

        // WHEN
        let message = try XCTUnwrap(
            database.viewContext.message(id: messagePayload.id)?.asModel()
        )

        // THEN
        let quoted1Message = try XCTUnwrap(message.quotedMessage)
        XCTAssertEqual(quoted1Message.id, quoted1MessagePayload.id)
        let quoted2Message = try XCTUnwrap(quoted1Message.quotedMessage)
        XCTAssertEqual(quoted2Message.id, quoted2MessagePayload.id)

        let quoted3Message = quoted2Message.quotedMessage
        // 3rd level of depth is not mapped
        XCTAssertNil(quoted3Message)
    }

    // MARK: - loadActiveLiveLocationMessages

    func test_loadActiveLiveLocationMessages() throws {
        // GIVEN
        let currentUserId: UserId = .unique
        let otherUserId: UserId = .unique
        let channel1Id: ChannelId = .unique
        let channel2Id: ChannelId = .unique

        let currentUser: CurrentUserPayload = .dummy(userId: currentUserId)
        let otherUser: UserPayload = .dummy(userId: otherUserId)
        let channel1Payload: ChannelPayload = .dummy(channel: .dummy(cid: channel1Id))
        let channel2Payload: ChannelPayload = .dummy(channel: .dummy(cid: channel2Id))

        // Create messages with different combinations:
        // - Current user's active live location in channel 1
        // - Current user's inactive live location in channel 1
        // - Current user's active live location in channel 2
        // - Other user's active live location in channel 1
        // - Current user's non-location message in channel 1
        let messages: [(MessageId, UserId, ChannelId, Bool)] = [
            (.unique, currentUserId, channel1Id, true), // Current user, channel 1, active
            (.unique, currentUserId, channel1Id, false), // Current user, channel 1, inactive
            (.unique, currentUserId, channel2Id, true), // Current user, channel 2, active
            (.unique, otherUserId, channel1Id, true), // Other user, channel 1, active
            (.unique, currentUserId, channel1Id, false) // Current user, channel 1, no location
        ]

        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)
            try session.saveUser(payload: otherUser)
            try session.saveChannel(payload: channel1Payload)
            try session.saveChannel(payload: channel2Payload)

            // Save all test messages
            for (id, userId, channelId, isActive) in messages {
                let messagePayload: MessagePayload = .dummy(
                    messageId: id,
                    authorUserId: userId,
                    cid: channelId,
                    sharedLocation: .dummy(
                        channelId: channelId,
                        endAt: isActive ? .distantFuture : .distantPast,
                        latitude: 50,
                        longitude: 10,
                        messageId: id
                    )
                )

                try session.saveMessage(
                    payload: messagePayload,
                    syncOwnReactions: false,
                    cache: nil
                )
            }
        }

        // Test 1: Load all active live location messages for current user
        do {
            let loadedMessages = try MessageDTO.loadCurrentUserActiveLiveLocationMessages(
                currentUserId: currentUserId,
                channelId: nil,
                context: database.viewContext
            )
            XCTAssertEqual(loadedMessages.count, 2) // Should get both active messages from channel 1 and 2
        }

        // Test 2: Load active live location messages for current user in channel 1
        do {
            let loadedMessages = try MessageDTO.loadCurrentUserActiveLiveLocationMessages(
                currentUserId: currentUserId,
                channelId: channel1Id,
                context: database.viewContext
            )
            XCTAssertEqual(loadedMessages.count, 1) // Should only get the active message from channel 1
        }
    }

    func test_loadActiveLiveLocationMessages_excludesMessagesWithLocalState() throws {
        // GIVEN
        let currentUserId: UserId = .unique
        let channelId: ChannelId = .unique

        let currentUser: CurrentUserPayload = .dummy(userId: currentUserId)
        let channelPayload: ChannelPayload = .dummy(channel: .dummy(cid: channelId))

        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)
            try session.saveChannel(payload: channelPayload)

            // Create test messages with different local states:
            // 1. Message with no local state (successfully sent) - should be included
            let sentMessagePayload: MessagePayload = .dummy(
                messageId: .unique,
                authorUserId: currentUserId,
                cid: channelId,
                sharedLocation: .dummy(
                    channelId: channelId,
                    endAt: .distantFuture, // Active location
                    latitude: 50,
                    longitude: 10
                )
            )

            let sentMessage = try session.saveMessage(
                payload: sentMessagePayload,
                syncOwnReactions: false,
                cache: nil
            )
            // Successfully sent message has no local state
            sentMessage.localMessageState = nil

            // 2. Message with pendingSend state - should be excluded
            let pendingSendMessagePayload: MessagePayload = .dummy(
                messageId: .unique,
                authorUserId: currentUserId,
                cid: channelId,
                sharedLocation: .dummy(
                    channelId: channelId,
                    endAt: .distantFuture,
                    latitude: 51,
                    longitude: 11
                )
            )

            let pendingSendMessage = try session.saveMessage(
                payload: pendingSendMessagePayload,
                syncOwnReactions: false,
                cache: nil
            )
            pendingSendMessage.localMessageState = .pendingSend

            // 3. Message with sendingFailed state - should be excluded
            let sendingFailedMessagePayload: MessagePayload = .dummy(
                messageId: .unique,
                authorUserId: currentUserId,
                cid: channelId,
                sharedLocation: .dummy(
                    channelId: channelId,
                    endAt: .distantFuture,
                    latitude: 52,
                    longitude: 12
                )
            )

            let sendingFailedMessage = try session.saveMessage(
                payload: sendingFailedMessagePayload,
                syncOwnReactions: false,
                cache: nil
            )
            sendingFailedMessage.localMessageState = .sendingFailed

            // 4. Message with pendingSync state - should be excluded
            let pendingSyncMessagePayload: MessagePayload = .dummy(
                messageId: .unique,
                authorUserId: currentUserId,
                cid: channelId,
                sharedLocation: .dummy(
                    channelId: channelId,
                    endAt: .distantFuture,
                    latitude: 53,
                    longitude: 13
                )
            )

            let pendingSyncMessage = try session.saveMessage(
                payload: pendingSyncMessagePayload,
                syncOwnReactions: false,
                cache: nil
            )
            pendingSyncMessage.localMessageState = .pendingSync
        }

        // WHEN
        let loadedMessages = try MessageDTO.loadCurrentUserActiveLiveLocationMessages(
            currentUserId: currentUserId,
            channelId: channelId,
            context: database.viewContext
        )

        // THEN
        // Only the successfully sent message (with no local state) should be loaded
        XCTAssertEqual(loadedMessages.count, 1, "Only messages with no local state should be included")
        XCTAssertNil(loadedMessages.first?.localMessageState, "Loaded message should have no local state")
    }

    func test_asModel_whenModelTransformerProvided_transformsValues() throws {
        class CustomMessageTransformer: StreamModelsTransformer, @unchecked Sendable {
            var mockTransformedMessage: ChatMessage = .mock(
                id: .unique,
                text: "transformed message"
            )

            func transform(message: ChatMessage) -> ChatMessage {
                mockTransformedMessage
            }
        }

        // GIVEN
        let channelId: ChannelId = .unique
        let messageId: MessageId = .unique
        let messagePayload: MessagePayload = .dummy(messageId: messageId, cid: channelId)

        let transformer = CustomMessageTransformer()
        var config = ChatClientConfig(apiKeyString: .unique)
        config.modelsTransformer = transformer
        database = DatabaseContainer_Spy(
            kind: .inMemory,
            chatClientConfig: config
        )

        try database.writeSynchronously { session in
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: channelId)))
            try session.saveMessage(payload: messagePayload, syncOwnReactions: false, cache: nil)
        }

        // WHEN
        let message = try XCTUnwrap(database.viewContext.message(id: messageId)?.asModel())

        // THEN
        XCTAssertEqual(message.text, "transformed message")
    }

    // MARK: - Helpers:

    private func message(with id: MessageId) -> ChatMessage? {
        nonisolated(unsafe) var message: ChatMessage?
        try? database.writeSynchronously { session in
            message = try session.message(id: id)?.asModel()
        }
        return message
    }

    private func reactionState(with messageId: String, userId: UserId, type: MessageReactionType) -> LocalReactionState? {
        nonisolated(unsafe) var reactionState: LocalReactionState?
        try? database.writeSynchronously { session in
            reactionState = session.reaction(messageId: messageId, userId: userId, type: type)?.localState
        }
        return reactionState
    }

    private func makeReactionId(userId: String, messageId: String, type: MessageReactionType) -> String {
        [userId, messageId, type.rawValue].joined(separator: "/")
    }

    private func addReactionToMessage(userId: UserId, messageId: MessageId, reactionId: ReactionString) {
        try? database.writeSynchronously { session in
            let reactionScore = 1
            try session.saveReaction(
                payload: .dummy(
                    type: .init(rawValue: reactionId.reactionType),
                    score: reactionScore,
                    messageId: messageId,
                    user: .dummy(userId: userId)
                ),
                query: nil,
                cache: nil
            )

            let message = session.message(id: messageId)
            message?.latestReactions = [reactionId, "other-id-1"]
            message?.ownReactions = [reactionId, "other-id-2"]
            message?.reactionScores = [reactionId.reactionType: reactionScore, "other-id-1": 1, "other-id-2": 1]
            message?.reactionCounts = [reactionId.reactionType: 1, "other-id-1": 1, "other-id-2": 1]
            message?.reactionGroups = Set([
                .init(
                    type: .init(rawValue: reactionId.reactionType),
                    sumScores: reactionScore,
                    count: 1,
                    firstReactionAt: .unique,
                    lastReactionAt: .unique,
                    context: self.database.writableContext
                ),
                .init(
                    type: "other-id-1",
                    sumScores: 1,
                    count: 1,
                    firstReactionAt: .unique,
                    lastReactionAt: .unique,
                    context: self.database.writableContext
                ),
                .init(
                    type: "other-id-2",
                    sumScores: 1,
                    count: 1,
                    firstReactionAt: .unique,
                    lastReactionAt: .unique,
                    context: self.database.writableContext
                )
            ])
            XCTAssertNil(message?.localMessageState)
        }
    }

    private func prepareEnvironment(createdUserId: String?, createdMessageId: MessageId?) {
        if let userId = createdUserId {
            try? database.createCurrentUser(id: userId)
        }
        if let messageId = createdMessageId {
            try? database.createMessage(id: messageId)
        }
    }

    private func runAddReaction(
        messageId: MessageId,
        type: MessageReactionType,
        localState: LocalReactionState? = nil,
        enforceUnique: Bool = false
    ) -> Result<String, ClientError> {
        do {
            nonisolated(unsafe) var reactionId: String!
            try database.writeSynchronously { database in
                let reaction = try database.addReaction(
                    to: messageId,
                    type: type,
                    score: 1,
                    enforceUnique: enforceUnique,
                    extraData: [:],
                    localState: localState
                )
                reactionId = reaction.id
            }
            return .success(reactionId)
        } catch {
            guard let error = error as? ClientError else {
                XCTFail("Should receive a ClientError")
                return .failure(ClientError())
            }
            return .failure(error)
        }
    }

    private func runRemoveReaction(
        messageId: MessageId,
        type: MessageReactionType,
        localState: LocalReactionState? = nil,
        enforceUnique: Bool = false
    ) -> ClientError? {
        do {
            try database.writeSynchronously { database in
                _ = try database.removeReaction(
                    from: messageId,
                    type: type,
                    on: nil
                )
            }
            return nil
        } catch {
            guard let error = error as? ClientError else {
                XCTFail("Should receive a ClientError")
                return ClientError()
            }
            return error
        }
    }

    private func createMessage(with message: MessagePayload) throws -> MessageDTO {
        let context = database.viewContext
        let cid = try ChannelId(cid: message.cid)
        _ = try context.saveChannel(payload: .dummy(cid: cid), query: nil, cache: nil)
        _ = try context.saveCurrentUser(payload: .dummy(userPayload: message.user))
        return try XCTUnwrap(
            context.saveMessage(payload: message, cache: nil)
        )
    }

    private func checkChannelMessagesPredicateCount(
        channelId: ChannelId,
        message: MessagePayload,
        isHardDeleted: Bool = false,
        filterNewerMessages: Bool = true
    ) throws -> Int {
        let request = NSFetchRequest<MessageDTO>(entityName: MessageDTO.entityName)
        request.sortDescriptors = [NSSortDescriptor(keyPath: \MessageDTO.defaultSortingKey, ascending: true)]
        request.predicate = MessageDTO.channelMessagesPredicate(
            for: channelId.rawValue,
            shouldShowShadowedMessages: false,
            filterNewerMessages: filterNewerMessages
        )

        try database.writeSynchronously { session in
            let savedMessage = try session.saveMessage(payload: message, syncOwnReactions: true, cache: nil)
            if isHardDeleted {
                savedMessage.isHardDeleted = isHardDeleted
            }
        }

        var retrievedMessages: [MessageDTO] = []
        retrievedMessages = try database.viewContext.fetch(request)
        return retrievedMessages.filter { $0.id == message.id }.count
    }

    private func saveMessageAndCheckLoadCurrentUserMessagesReturnsIt(
        _ message: MessagePayload,
        lookInAnotherChannel: Bool = false,
        createdAtFrom: Date? = nil,
        createdAtThrough: Date? = nil,
        saveAuthorAsCurrentUser: Bool = true,
        messageLocalState: LocalMessageState? = nil,
        channelTruncatedAt: Date? = nil
    ) -> Bool {
        let context = database.viewContext
        let cid = try! ChannelId(cid: message.cid)
        _ = try! context.saveChannel(payload: .dummy(cid: cid, truncatedAt: channelTruncatedAt), query: nil, cache: nil)

        if saveAuthorAsCurrentUser {
            _ = try! context.saveCurrentUser(payload: .dummy(userPayload: message.user))
        }

        let messageDTO = try! XCTUnwrap(
            context.saveMessage(payload: message, cache: nil)
        )
        messageDTO.localMessageState = messageLocalState

        let results = MessageDTO.loadCurrentUserMessages(
            in: lookInAnotherChannel ? .unique : cid.rawValue,
            createdAtFrom: createdAtFrom ?? messageDTO.createdAt.bridgeDate.addingTimeInterval(-10),
            createdAtThrough: createdAtThrough ?? messageDTO.createdAt.bridgeDate.addingTimeInterval(10),
            context: context
        )

        return results.contains(messageDTO)
    }

    // Creates a messages observer (FRC wrapper)
    private func createMessagesFRC(
        for channelPayload: ChannelPayload,
        onChange: @escaping ([ListChange<ChatMessage>]) -> Void
    ) throws -> StateLayerDatabaseObserver<ListResult, ChatMessage, MessageDTO> {
        let observer = StateLayerDatabaseObserver(
            database: database,
            fetchRequest: MessageDTO.messagesFetchRequest(
                for: channelPayload.channel.cid,
                pageSize: 25,
                sortAscending: true,
                shouldShowShadowedMessages: false
            ),
            itemCreator: { try $0.asModel() as ChatMessage },
            itemReuseKeyPaths: (\ChatMessage.id, \MessageDTO.id)
        )
        try observer.startObserving(onContextDidChange: { _, changes in onChange(changes) })
        return observer
    }

    // Creates a messages observer (FRC wrapper)
    private func createThreadMessagesFRC(
        for payload: MessagePayload,
        onChange: @escaping ([ListChange<ChatMessage>]) -> Void
    ) throws -> StateLayerDatabaseObserver<ListResult, ChatMessage, MessageDTO> {
        let observer = StateLayerDatabaseObserver(
            database: database,
            fetchRequest: MessageDTO.repliesFetchRequest(
                for: payload.id,
                pageSize: 25,
                shouldShowShadowedMessages: false
            ),
            itemCreator: { try $0.asModel() as ChatMessage },
            itemReuseKeyPaths: (\ChatMessage.id, \MessageDTO.id)
        )
        try observer.startObserving(onContextDidChange: { _, changes in onChange(changes) })
        return observer
    }

    // MARK: - Draft Messages Tests

    func test_saveDraftMessage_inChannel() throws {
        // GIVEN
        let cid: ChannelId = .unique
        let currentUser: CurrentUserPayload = .dummy(userId: .unique, role: .user)
        let channelDetailPayload = ChannelDetailPayload.dummy(cid: cid)
        let channelPayload: ChannelPayload = .dummy(channel: channelDetailPayload)
        let draftPayload = DraftPayload.dummy(
            cid: cid,
            channelPayload: channelDetailPayload,
            createdAt: .init(),
            message: .init(
                id: .unique,
                text: "Draft message",
                command: nil,
                args: nil,
                showReplyInChannel: false,
                mentionedUsers: nil,
                extraData: [:],
                attachments: nil,
                isSilent: false
            ),
            quotedMessage: nil,
            parentId: nil,
            parentMessage: nil
        )

        // WHEN
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)
            try session.saveChannel(payload: channelPayload)
            try session.saveDraftMessage(payload: draftPayload, for: cid, cache: nil)
        }

        // THEN
        let channelDTO = try XCTUnwrap(database.viewContext.channel(cid: cid))
        let draftMessage = try XCTUnwrap(channelDTO.draftMessage)
        XCTAssertEqual(draftMessage.text, "Draft message")
        XCTAssertEqual(draftMessage.type, MessageType.regular.rawValue)
        XCTAssertTrue(draftMessage.isDraft)
        XCTAssertNil(draftMessage.parentMessageId)
    }

    func test_saveDraftMessage_whenCommandAndArgsInCustomData() throws {
        // GIVEN
        let cid: ChannelId = .unique
        let currentUser: CurrentUserPayload = .dummy(userId: .unique, role: .user)
        let channelDetailPayload = ChannelDetailPayload.dummy(cid: cid)
        let channelPayload: ChannelPayload = .dummy(channel: channelDetailPayload)
        let draftPayload = DraftPayload.dummy(
            cid: cid,
            channelPayload: channelDetailPayload,
            message: .dummy(
                text: "/giphy hello",
                command: "giphy",
                args: "hello",
                extraData: ["key": .string("value")]
            )
        )

        // WHEN
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)
            try session.saveChannel(payload: channelPayload)
            try session.saveDraftMessage(payload: draftPayload, for: cid, cache: nil)
        }

        // THEN
        let channelDTO = try XCTUnwrap(database.viewContext.channel(cid: cid))
        let draftMessage = try XCTUnwrap(channelDTO.draftMessage)
        XCTAssertEqual(draftMessage.command, "giphy")
        XCTAssertEqual(draftMessage.args, "hello")
        XCTAssertEqual(try draftMessage.asModel().extraData, ["key": .string("value")])
    }

    func test_saveDraftMessage_inThread() throws {
        // GIVEN
        let cid: ChannelId = .unique
        let currentUser: CurrentUserPayload = .dummy(userId: .unique, role: .user)
        let channelDetailPayload = ChannelDetailPayload.dummy(cid: cid)
        let channelPayload: ChannelPayload = .dummy(channel: channelDetailPayload)
        let parentMessageId = MessageId.unique
        let parentMessage = MessagePayload.dummy(messageId: parentMessageId, cid: cid)
        
        let draftPayload = DraftPayload.dummy(
            cid: cid,
            channelPayload: channelDetailPayload,
            createdAt: .init(),
            message: .init(
                id: .unique,
                text: "Draft reply",
                command: nil,
                args: nil,
                showReplyInChannel: false,
                mentionedUsers: nil,
                extraData: [:],
                attachments: nil,
                isSilent: false
            ),
            quotedMessage: nil,
            parentId: parentMessageId,
            parentMessage: parentMessage
        )

        // WHEN
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)
            let channel = try session.saveChannel(payload: channelPayload)
            _ = try session.saveMessage(payload: parentMessage, channelDTO: channel, syncOwnReactions: false, cache: nil)
            try session.saveDraftMessage(payload: draftPayload, for: cid, cache: nil)
        }

        // THEN
        let parentMessageDTO = try XCTUnwrap(database.viewContext.message(id: parentMessageId))
        let draftReply = try XCTUnwrap(parentMessageDTO.draftReply)
        XCTAssertEqual(draftReply.text, "Draft reply")
        XCTAssertEqual(draftReply.type, MessageType.regular.rawValue)
        XCTAssertTrue(draftReply.isDraft)
        XCTAssertEqual(draftReply.parentMessageId, parentMessageId)
    }

    func test_saveDraftMessage_whenParentOrQuotedMessageContainsDraft_shouldNotCrash() throws {
        // GIVEN
        let cid: ChannelId = .unique
        let currentUser: CurrentUserPayload = .dummy(userId: .unique, role: .user)
        let channelDetailPayload = ChannelDetailPayload.dummy(cid: cid)
        let channelPayload: ChannelPayload = .dummy(channel: channelDetailPayload)
        let draftMessage = DraftMessagePayload.dummy(text: "Draft Reply")
        let parentMessageId = MessageId.unique
        let parentMessage = MessagePayload.dummy(
            messageId: parentMessageId,
            cid: cid,
            draft: .dummy(cid: cid, message: draftMessage)
        )
        let draftPayload = DraftPayload.dummy(
            cid: cid,
            channelPayload: channelDetailPayload,
            message: draftMessage,
            quotedMessage: .dummy(cid: cid, draft: .dummy(cid: cid, message: draftMessage)),
            parentId: parentMessageId,
            parentMessage: parentMessage
        )

        // WHEN
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)
            let channel = try session.saveChannel(payload: channelPayload)
            _ = try session.saveMessage(payload: parentMessage, channelDTO: channel, syncOwnReactions: false, cache: nil)
            try session.saveDraftMessage(payload: draftPayload, for: cid, cache: nil)
        }

        // THEN
        let parentMessageDTO = try XCTUnwrap(database.viewContext.message(id: parentMessageId))
        let draftReply = try XCTUnwrap(parentMessageDTO.draftReply)
        XCTAssertEqual(draftReply.text, "Draft Reply")
        XCTAssertEqual(draftReply.type, MessageType.regular.rawValue)
        XCTAssertTrue(draftReply.isDraft)
        XCTAssertEqual(draftReply.parentMessageId, parentMessageId)
    }

    func test_saveDraftMessage_whenOneAlreadyExists_shouldNotEraseAttachments() throws {
        // At the moment, attachments are not saved in to the server, so we should not delete them
        // if the draft from the server does not contain attachments.

        // GIVEN
        let cid: ChannelId = .unique
        let currentUser: CurrentUserPayload = .dummy(userId: .unique, role: .user)
        let channelDetailPayload = ChannelDetailPayload.dummy(cid: cid)
        let channelPayload: ChannelPayload = .dummy(channel: channelDetailPayload)
        let draftId = MessageId.unique
        let draftPayload = DraftPayload.dummy(
            cid: cid,
            channelPayload: channelDetailPayload,
            createdAt: .init(),
            message: .init(
                id: draftId,
                text: "Draft message",
                command: nil,
                args: nil,
                showReplyInChannel: false,
                mentionedUsers: nil,
                extraData: [:],
                attachments: [.audio()],
                isSilent: false
            ),
            quotedMessage: nil,
            parentId: nil,
            parentMessage: nil
        )

        // First save draft with attachment.
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)
            try session.saveChannel(payload: channelPayload)
            try session.saveDraftMessage(payload: draftPayload, for: cid, cache: nil)
        }

        // Then save it without attachment.
        let draftPayloadWithoutAttachment = DraftPayload.dummy(
            cid: cid,
            channelPayload: channelDetailPayload,
            createdAt: .init(),
            message: .init(
                id: draftId,
                text: "Draft message",
                command: nil,
                args: nil,
                showReplyInChannel: false,
                mentionedUsers: nil,
                extraData: [:],
                attachments: nil,
                isSilent: false
            ),
            quotedMessage: nil,
            parentId: nil,
            parentMessage: nil
        )

        try database.writeSynchronously { session in
            try session.saveDraftMessage(payload: draftPayloadWithoutAttachment, for: cid, cache: nil)
        }

        // THEN
        let channelDTO = try XCTUnwrap(database.viewContext.channel(cid: cid))
        let draftMessage = try XCTUnwrap(channelDTO.draftMessage)
        XCTAssertEqual(draftMessage.text, "Draft message")
        XCTAssertEqual(draftMessage.type, MessageType.regular.rawValue)
        XCTAssertTrue(draftMessage.isDraft)
        XCTAssertNil(draftMessage.parentMessageId)
        XCTAssertEqual(draftMessage.attachments.count, 1)
    }

    func test_saveDraftMessage_whenLocalAndRemoteAttachmentsExist_preservesPendingUploadAttachments() throws {
        let cid: ChannelId = .unique
        let currentUser: CurrentUserPayload = .dummy(userId: .unique, role: .user)
        let channelDetailPayload = ChannelDetailPayload.dummy(cid: cid)
        let channelPayload: ChannelPayload = .dummy(channel: channelDetailPayload)
        let remoteURL = URL(string: "https://getstream.io/remote.pdf")!
        let remotePayload = AnyAttachmentPayload(
            payload: FileAttachmentPayload(
                title: "remote.pdf",
                assetRemoteURL: remoteURL,
                file: .init(type: .pdf, size: 1024, mimeType: "application/pdf"),
                extraData: nil
            )
        )
        let localAttachments: [AnyAttachmentPayload] = [.mockImage, .mockFile]

        nonisolated(unsafe) var draftId: MessageId!
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)
            try session.saveChannel(payload: channelPayload)
            let draft = try session.createNewDraftMessage(
                in: cid,
                text: "Draft with mixed attachments",
                command: nil,
                arguments: nil,
                parentMessageId: nil,
                attachments: localAttachments + [remotePayload],
                mentionedUserIds: [],
                showReplyInChannel: false,
                isSilent: false,
                quotedMessageId: nil,
                extraData: [:]
            )
            draftId = draft.id
        }

        let serverDraftPayload = DraftPayload.dummy(
            cid: cid,
            channelPayload: channelDetailPayload,
            createdAt: .init(),
            message: .init(
                id: draftId,
                text: "Draft with mixed attachments",
                command: nil,
                args: nil,
                showReplyInChannel: false,
                mentionedUsers: nil,
                extraData: [:],
                attachments: [.file(title: "remote.pdf", assetURL: remoteURL)],
                isSilent: false
            ),
            quotedMessage: nil,
            parentId: nil,
            parentMessage: nil
        )

        try database.writeSynchronously { session in
            try session.saveDraftMessage(payload: serverDraftPayload, for: cid, cache: nil)
        }
        // Saving a second time (e.g. draft.updated event) must be idempotent.
        try database.writeSynchronously { session in
            try session.saveDraftMessage(payload: serverDraftPayload, for: cid, cache: nil)
        }

        let draftModel = try database.readSynchronously { session -> ChatMessage in
            let channelDTO = try XCTUnwrap(session.channel(cid: cid))
            let draftDTO = try XCTUnwrap(channelDTO.draftMessage)
            return try draftDTO.asModel()
        }

        XCTAssertEqual(draftModel.allAttachments.count, 3)
        XCTAssertEqual(
            draftModel.allAttachments.compactMap { $0.uploadingState?.localFileURL },
            localAttachments.compactMap(\.localFileURL)
        )
        XCTAssertEqual(
            draftModel.allAttachments.compactMap { $0.uploadingState?.state },
            [.pendingUpload, .pendingUpload]
        )
        let restoredRemote = try XCTUnwrap(
            draftModel.allAttachments.last?.attachment(payloadType: FileAttachmentPayload.self)
        )
        XCTAssertEqual(restoredRemote.assetURL, remoteURL)
        XCTAssertNil(restoredRemote.uploadingState)
    }

    func test_saveDraftMessage_whenRemotePrecedesLocalAttachment_preservesLocalAndDeletesObsolete() throws {
        let cid: ChannelId = .unique
        let currentUser: CurrentUserPayload = .dummy(userId: .unique, role: .user)
        let channelDetailPayload = ChannelDetailPayload.dummy(cid: cid)
        let channelPayload: ChannelPayload = .dummy(channel: channelDetailPayload)
        let remoteURL = URL(string: "https://getstream.io/remote.pdf")!
        let remotePayload = AnyAttachmentPayload(
            payload: FileAttachmentPayload(
                title: "remote.pdf",
                assetRemoteURL: remoteURL,
                file: .init(type: .pdf, size: 1024, mimeType: "application/pdf"),
                extraData: nil
            )
        )

        nonisolated(unsafe) var draftId: MessageId!
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)
            try session.saveChannel(payload: channelPayload)
            let draft = try session.createNewDraftMessage(
                in: cid,
                text: "Draft",
                command: nil,
                arguments: nil,
                parentMessageId: nil,
                attachments: [remotePayload, .mockImage],
                mentionedUserIds: [],
                showReplyInChannel: false,
                isSilent: false,
                quotedMessageId: nil,
                extraData: [:]
            )
            draftId = draft.id
        }

        let serverDraftPayload = DraftPayload.dummy(
            cid: cid,
            channelPayload: channelDetailPayload,
            createdAt: .init(),
            message: .init(
                id: draftId,
                text: "Draft",
                command: nil,
                args: nil,
                showReplyInChannel: false,
                mentionedUsers: nil,
                extraData: [:],
                attachments: [.file(title: "remote.pdf", assetURL: remoteURL)],
                isSilent: false
            ),
            quotedMessage: nil,
            parentId: nil,
            parentMessage: nil
        )

        try database.writeSynchronously { session in
            try session.saveDraftMessage(payload: serverDraftPayload, for: cid, cache: nil)
        }

        let (draftModel, obsoleteAttachmentExists) = try database.readSynchronously { session -> (ChatMessage, Bool) in
            let channelDTO = try XCTUnwrap(session.channel(cid: cid))
            let draftDTO = try XCTUnwrap(channelDTO.draftMessage)
            let obsolete = session.attachment(id: AttachmentId(cid: cid, messageId: draftId, index: 0))
            return (try draftDTO.asModel(), obsolete != nil)
        }

        XCTAssertEqual(draftModel.allAttachments.count, 2)
        XCTAssertFalse(obsoleteAttachmentExists)
        XCTAssertEqual(
            draftModel.allAttachments.compactMap { $0.uploadingState?.localFileURL },
            [AnyAttachmentPayload.mockImage.localFileURL]
        )
        let restoredRemote = try XCTUnwrap(
            draftModel.allAttachments.last?.attachment(payloadType: FileAttachmentPayload.self)
        )
        XCTAssertEqual(restoredRemote.assetURL, remoteURL)
    }

    func test_saveDraftMessage_inThread_whenLocalAndRemoteAttachmentsExist_preservesPendingUploadAttachments() throws {
        let cid: ChannelId = .unique
        let currentUser: CurrentUserPayload = .dummy(userId: .unique, role: .user)
        let channelDetailPayload = ChannelDetailPayload.dummy(cid: cid)
        let channelPayload: ChannelPayload = .dummy(channel: channelDetailPayload)
        let parentMessageId: MessageId = .unique
        let parentMessage = MessagePayload.dummy(messageId: parentMessageId, cid: cid)
        let remoteURL = URL(string: "https://getstream.io/thread-remote.pdf")!
        let remotePayload = AnyAttachmentPayload(
            payload: FileAttachmentPayload(
                title: "thread-remote.pdf",
                assetRemoteURL: remoteURL,
                file: .init(type: .pdf, size: 512, mimeType: "application/pdf"),
                extraData: nil
            )
        )

        nonisolated(unsafe) var draftId: MessageId!
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)
            let channel = try session.saveChannel(payload: channelPayload)
            _ = try session.saveMessage(payload: parentMessage, channelDTO: channel, syncOwnReactions: false, cache: nil)
            let draft = try session.createNewDraftMessage(
                in: cid,
                text: "Thread draft",
                command: nil,
                arguments: nil,
                parentMessageId: parentMessageId,
                attachments: [.mockImage, .mockFile, remotePayload],
                mentionedUserIds: [],
                showReplyInChannel: false,
                isSilent: false,
                quotedMessageId: nil,
                extraData: [:]
            )
            draftId = draft.id
        }

        let serverDraftPayload = DraftPayload.dummy(
            cid: cid,
            channelPayload: channelDetailPayload,
            createdAt: .init(),
            message: .init(
                id: draftId,
                text: "Thread draft",
                command: nil,
                args: nil,
                showReplyInChannel: false,
                mentionedUsers: nil,
                extraData: [:],
                attachments: [.file(title: "thread-remote.pdf", assetURL: remoteURL)],
                isSilent: false
            ),
            quotedMessage: nil,
            parentId: parentMessageId,
            parentMessage: parentMessage
        )

        try database.writeSynchronously { session in
            try session.saveDraftMessage(payload: serverDraftPayload, for: cid, cache: nil)
        }

        let draftModel = try database.readSynchronously { session -> ChatMessage in
            let parentDTO = try XCTUnwrap(session.message(id: parentMessageId))
            let draftDTO = try XCTUnwrap(parentDTO.draftReply)
            return try draftDTO.asModel()
        }

        XCTAssertEqual(draftModel.allAttachments.count, 3)
        XCTAssertEqual(
            draftModel.allAttachments.compactMap { $0.uploadingState?.localFileURL },
            [AnyAttachmentPayload.mockImage.localFileURL, AnyAttachmentPayload.mockFile.localFileURL]
        )
        let restoredRemote = try XCTUnwrap(
            draftModel.allAttachments.last?.attachment(payloadType: FileAttachmentPayload.self)
        )
        XCTAssertEqual(restoredRemote.assetURL, remoteURL)
    }

    func test_saveDraftMessage_whenServerReturnsEmptyAttachments_preservesPendingUploadAndRemovesOldRemote() throws {
        let cid: ChannelId = .unique
        let currentUser: CurrentUserPayload = .dummy(userId: .unique, role: .user)
        let channelDetailPayload = ChannelDetailPayload.dummy(cid: cid)
        let channelPayload: ChannelPayload = .dummy(channel: channelDetailPayload)
        let remoteURL = URL(string: "https://getstream.io/remote.pdf")!
        let remotePayload = AnyAttachmentPayload(
            payload: FileAttachmentPayload(
                title: "remote.pdf",
                assetRemoteURL: remoteURL,
                file: .init(type: .pdf, size: 1024, mimeType: "application/pdf"),
                extraData: nil
            )
        )

        nonisolated(unsafe) var draftId: MessageId!
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)
            try session.saveChannel(payload: channelPayload)
            let draft = try session.createNewDraftMessage(
                in: cid,
                text: "Draft",
                command: nil,
                arguments: nil,
                parentMessageId: nil,
                attachments: [.mockImage, remotePayload],
                mentionedUserIds: [],
                showReplyInChannel: false,
                isSilent: false,
                quotedMessageId: nil,
                extraData: [:]
            )
            draftId = draft.id
        }

        let serverDraftPayload = DraftPayload.dummy(
            cid: cid,
            channelPayload: channelDetailPayload,
            createdAt: .init(),
            message: .init(
                id: draftId,
                text: "Draft",
                command: nil,
                args: nil,
                showReplyInChannel: false,
                mentionedUsers: nil,
                extraData: [:],
                attachments: [],
                isSilent: false
            ),
            quotedMessage: nil,
            parentId: nil,
            parentMessage: nil
        )

        try database.writeSynchronously { session in
            try session.saveDraftMessage(payload: serverDraftPayload, for: cid, cache: nil)
        }

        let draftModel = try database.readSynchronously { session -> ChatMessage in
            let channelDTO = try XCTUnwrap(session.channel(cid: cid))
            let draftDTO = try XCTUnwrap(channelDTO.draftMessage)
            return try draftDTO.asModel()
        }

        XCTAssertEqual(draftModel.allAttachments.count, 1)
        XCTAssertEqual(
            draftModel.allAttachments.first?.uploadingState?.localFileURL,
            AnyAttachmentPayload.mockImage.localFileURL
        )
    }

    func test_deleteDraftMessage_fromChannel() throws {
        // GIVEN
        let cid: ChannelId = .unique
        let currentUser: CurrentUserPayload = .dummy(userId: .unique, role: .user)
        let channelDetailPayload = ChannelDetailPayload.dummy(cid: cid)
        let channelPayload: ChannelPayload = .dummy(channel: channelDetailPayload)
        let draftPayload = DraftPayload.dummy(
            cid: cid,
            channelPayload: channelDetailPayload,
            createdAt: .init(),
            message: .init(
                id: .unique,
                text: "Draft message",
                command: nil,
                args: nil,
                showReplyInChannel: false,
                mentionedUsers: nil,
                extraData: [:],
                attachments: nil,
                isSilent: false
            ),
            quotedMessage: nil,
            parentId: nil,
            parentMessage: nil
        )

        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)
            try session.saveChannel(payload: channelPayload)
            try session.saveDraftMessage(payload: draftPayload, for: cid, cache: nil)
        }

        // WHEN
        try database.writeSynchronously { session in
            session.deleteDraftMessage(in: cid, threadId: nil)
        }

        // THEN
        let channelDTO = try XCTUnwrap(database.viewContext.channel(cid: cid))
        XCTAssertNil(channelDTO.draftMessage)
    }

    func test_deleteDraftMessage_fromThread() throws {
        // GIVEN
        let cid: ChannelId = .unique
        let currentUser: CurrentUserPayload = .dummy(userId: .unique, role: .user)
        let channelDetailPayload = ChannelDetailPayload.dummy(cid: cid)
        let channelPayload: ChannelPayload = .dummy(channel: channelDetailPayload)
        let parentMessageId = MessageId.unique
        let parentMessage = MessagePayload.dummy(messageId: parentMessageId, cid: cid)
        
        let draftPayload = DraftPayload.dummy(
            cid: cid,
            channelPayload: channelDetailPayload,
            createdAt: .init(),
            message: .init(
                id: .unique,
                text: "Draft reply",
                command: nil,
                args: nil,
                showReplyInChannel: false,
                mentionedUsers: nil,
                extraData: [:],
                attachments: nil,
                isSilent: false
            ),
            quotedMessage: nil,
            parentId: parentMessageId,
            parentMessage: parentMessage
        )

        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: currentUser)
            let channel = try session.saveChannel(payload: channelPayload)
            _ = try session.saveMessage(payload: parentMessage, channelDTO: channel, syncOwnReactions: false, cache: nil)
            try session.saveDraftMessage(payload: draftPayload, for: cid, cache: nil)
        }

        // WHEN
        try database.writeSynchronously { session in
            session.deleteDraftMessage(in: cid, threadId: parentMessageId)
        }

        // THEN
        let parentMessageDTO = try XCTUnwrap(database.viewContext.message(id: parentMessageId))
        XCTAssertNil(parentMessageDTO.draftReply)
    }

    func test_saveMessage_savesAndLoadsDraftReply() throws {
        // GIVEN
        let cid: ChannelId = .unique
        let draftMessagePayload = DraftMessagePayload.dummy(
            text: "Draft message text"
        )
        let messagePayload = MessagePayload.dummy(
            cid: cid,
            draft: .dummy(
                cid: cid,
                message: draftMessagePayload
            )
        )

        // WHEN
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: .dummy(userId: .unique, role: .admin))
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: cid)))
            try session.saveMessage(payload: messagePayload, syncOwnReactions: false, cache: nil)
        }

        // THEN
        let message = try XCTUnwrap(database.viewContext.message(id: messagePayload.id)?.asModel())
        let draftReply = try XCTUnwrap(message.draftReply)
        XCTAssertEqual(draftReply.id, draftMessagePayload.id)
        XCTAssertEqual(draftReply.text, draftMessagePayload.text)
        XCTAssertEqual(draftReply.extraData, draftMessagePayload.custom)
    }

    func test_saveMessage_whenDraftReplyIsNil_removesExistingDraft() throws {
        // GIVEN
        let cid: ChannelId = .unique
        let draftMessagePayload = DraftMessagePayload.dummy(
            text: "Draft message text"
        )
        let messagePayload = MessagePayload.dummy(
            cid: cid,
            draft: .dummy(
                cid: cid,
                message: draftMessagePayload
            )
        )

        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: .dummy(userId: .unique, role: .admin))
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: cid)))
            try session.saveMessage(payload: messagePayload, syncOwnReactions: false, cache: nil)
        }

        // Verify draft exists
        var message = try XCTUnwrap(database.viewContext.message(id: messagePayload.id)?.asModel())
        XCTAssertNotNil(message.draftReply)

        // WHEN
        // Save channel without draft
        let payloadWithoutDraft = MessagePayload.dummy(
            messageId: messagePayload.id,
            cid: cid,
            draft: nil
        )

        try database.writeSynchronously { session in
            try session.saveMessage(payload: payloadWithoutDraft, syncOwnReactions: false, cache: nil)
        }

        // THEN
        message = try XCTUnwrap(database.viewContext.message(id: messagePayload.id)?.asModel())
        XCTAssertNil(message.draftReply)
    }

    func test_saveMessage_whenSkipsDraftUpdate_shouldNotSaveDraft() throws {
        // GIVEN
        let cid: ChannelId = .unique
        let draftMessagePayload = DraftMessagePayload.dummy(
            text: "Draft message text"
        )
        let messagePayload = MessagePayload.dummy(
            cid: cid,
            draft: .dummy(
                cid: cid,
                message: draftMessagePayload
            )
        )

        // WHEN
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: .dummy(userId: .unique, role: .admin))
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: cid)))
            try session.saveMessage(payload: messagePayload, syncOwnReactions: false, skipDraftUpdate: true, cache: nil)
        }

        // THEN
        let message = try XCTUnwrap(database.viewContext.message(id: messagePayload.id)?.asModel())
        XCTAssertNil(message.draftReply)
    }
    
    // MARK: - deletedForMe Tests
    
    func test_saveMessage_savesDeletedForMe_whenTrue() throws {
        // GIVEN
        let cid: ChannelId = .unique
        let messagePayload = MessagePayload.dummy(
            messageId: .unique,
            cid: cid,
            deletedForMe: true
        )
        
        // WHEN
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: .dummy(userId: .unique, role: .admin))
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: cid)))
            try session.saveMessage(payload: messagePayload, syncOwnReactions: false, cache: nil)
        }
        
        // THEN
        let messageDTO = try XCTUnwrap(database.viewContext.message(id: messagePayload.id))
        XCTAssertEqual(messageDTO.deletedForMe, true)
        
        let message = try XCTUnwrap(messageDTO.asModel())
        XCTAssertEqual(message.deletedForMe, true)
    }
    
    func test_saveMessage_savesDeletedForMe_whenFalse() throws {
        // GIVEN
        let cid: ChannelId = .unique
        let messagePayload = MessagePayload.dummy(
            messageId: .unique,
            cid: cid,
            deletedForMe: false
        )
        
        // WHEN
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: .dummy(userId: .unique, role: .admin))
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: cid)))
            try session.saveMessage(payload: messagePayload, syncOwnReactions: false, cache: nil)
        }
        
        // THEN
        let messageDTO = try XCTUnwrap(database.viewContext.message(id: messagePayload.id))
        XCTAssertEqual(messageDTO.deletedForMe, false)
        
        let message = try XCTUnwrap(messageDTO.asModel())
        XCTAssertEqual(message.deletedForMe, false)
    }
    
    func test_saveMessage_savesDeletedForMe_whenNil_defaultsToFalse() throws {
        // GIVEN
        let cid: ChannelId = .unique
        let messagePayload = MessagePayload.dummy(
            messageId: .unique,
            cid: cid,
            deletedForMe: nil
        )
        
        // WHEN
        try database.writeSynchronously { session in
            try session.saveCurrentUser(payload: .dummy(userId: .unique, role: .admin))
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: cid)))
            try session.saveMessage(payload: messagePayload, syncOwnReactions: false, cache: nil)
        }
        
        // THEN
        let messageDTO = try XCTUnwrap(database.viewContext.message(id: messagePayload.id))
        XCTAssertEqual(messageDTO.deletedForMe, false)
        
        let message = try XCTUnwrap(messageDTO.asModel())
        XCTAssertEqual(message.deletedForMe, false)
    }

    func test_saveMessage_whenStoredTextUpdatedAtIsSameInstantDecodedLater_thenAppliesPayload() throws {
        let textUpdatedAt = Date(timeIntervalSince1970: 1_791_995_869.351_796)
        let reloaded = try saveMessageAfterChannelReset(
            storedTextUpdatedAt: textUpdatedAt.addingTimeInterval(0.000_000_238),
            payloadTextUpdatedAt: textUpdatedAt
        )

        XCTAssertEqual(reloaded.text, "Server text")
        XCTAssertNotNil(reloaded.channel)
    }

    func test_saveMessage_whenStoredTextUpdatedAtIsLater_thenKeepsLocalTextAndLinksChannel() throws {
        let textUpdatedAt = Date(timeIntervalSince1970: 1_791_995_869.351_796)
        let reloaded = try saveMessageAfterChannelReset(
            storedTextUpdatedAt: textUpdatedAt.addingTimeInterval(1),
            payloadTextUpdatedAt: textUpdatedAt
        )

        XCTAssertEqual(reloaded.text, "Local text")
        XCTAssertNotNil(reloaded.channel)
    }

    func test_isLaterAtServerPrecision_whenAdjacentMicroseconds_thenDatesAreDistinct() {
        let seconds: TimeInterval = 1_791_995_869
        for microseconds in stride(from: 0, to: 999_999, by: 997) {
            let earlier = Date(timeIntervalSince1970: seconds + TimeInterval(microseconds) / 1_000_000)
            let later = Date(timeIntervalSince1970: seconds + TimeInterval(microseconds + 1) / 1_000_000)
            XCTAssertTrue(later.isLaterAtServerPrecision(than: earlier), "\(microseconds)")
            XCTAssertFalse(earlier.isLaterAtServerPrecision(than: later), "\(microseconds)")
            XCTAssertFalse(earlier.addingTimeInterval(0.000_000_238).isLaterAtServerPrecision(than: earlier), "\(microseconds)")
        }
    }

    // MARK: - Marks

    func test_saveMessage_withOwnReactionsSync_savesMarks() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let currentUserId: UserId = .unique
        let playedAt = Date(timeIntervalSince1970: 100)
        let payload: MessagePayload = .dummy(
            messageId: messageId,
            cid: cid,
            markGroups: ["played": MarkGroupResponse(count: 3, latestBy: [MessageMarkerResponse(createdAt: playedAt, userId: "u1")])],
            ownMarks: [OwnMarkResponse(createdAt: playedAt, type: "played")]
        )
        try database.createCurrentUser(id: currentUserId)

        try saveMessage(payload, cid: cid, syncOwnReactions: true)

        let message = try XCTUnwrap(database.viewContext.message(id: messageId)?.asModel())
        XCTAssertEqual(
            message.markGroups,
            [
                .played: MessageMarkGroup(
                    count: 3,
                    latestMarks: [MessageMark(type: .played, messageId: messageId, userId: "u1", createdAt: playedAt)]
                )
            ]
        )
        XCTAssertEqual(
            message.currentUserMarks,
            [MessageMark(type: .played, messageId: messageId, userId: currentUserId, createdAt: playedAt)]
        )
    }

    func test_saveMessage_withoutOwnReactionsSync_keepsMarks() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        try database.createCurrentUser()
        try saveMessage(markedPayload(messageId: messageId, cid: cid), cid: cid, syncOwnReactions: true)

        try saveMessage(.dummy(messageId: messageId, cid: cid), cid: cid, syncOwnReactions: false)

        let message = try XCTUnwrap(database.viewContext.message(id: messageId)?.asModel())
        XCTAssertEqual(message.markGroups[.played]?.count, 1)
        XCTAssertEqual(message.currentUserMarks.map(\.type), [.played])
    }

    func test_saveMessage_withoutOwnReactionsSync_whenMessageIsDeleted_removesMarks() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        try database.createCurrentUser()
        try saveMessage(markedPayload(messageId: messageId, cid: cid), cid: cid, syncOwnReactions: true)

        try saveMessage(.dummy(messageId: messageId, deletedAt: .unique, cid: cid), cid: cid, syncOwnReactions: false)

        let message = try XCTUnwrap(database.viewContext.message(id: messageId)?.asModel())
        XCTAssertEqual(message.markGroups, [:])
        XCTAssertEqual(message.currentUserMarks, [])
    }

    func test_saveSearchResultMessage_keepsMarksAndSyncsOwnReactions() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let currentUserId: UserId = .unique
        try database.createCurrentUser(id: currentUserId)
        try saveMessage(markedPayload(messageId: messageId, cid: cid), cid: cid, syncOwnReactions: true)

        let ownReaction = MessageReactionPayload.dummy(
            type: "like",
            messageId: messageId,
            user: .dummy(userId: currentUserId)
        )
        let searchResult = SearchResultMessage.dummy(
            messageId: messageId,
            cid: cid,
            ownReactions: [ownReaction]
        )
        try database.writeSynchronously { session in
            try session.saveMessage(
                payload: searchResult,
                for: MessageSearchQuery(channelFilter: .containMembers(userIds: [currentUserId]), messageFilter: .autocomplete(.text, text: "")),
                cache: nil
            )
        }

        let message = try XCTUnwrap(database.readSynchronously { try $0.message(id: messageId)?.asModel() })
        XCTAssertEqual(message.markGroups[.played]?.count, 1)
        XCTAssertEqual(message.currentUserMarks.map(\.type), [.played])
        XCTAssertEqual(message.currentUserReactions.map(\.type), ["like"])
    }

    func test_addMark_whenMessageIsSentByCurrentUser_addsEachUserOnce() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let currentUserId: UserId = .unique
        try database.createCurrentUser(id: currentUserId)
        try saveMessage(.dummy(messageId: messageId, authorUserId: currentUserId, cid: cid), cid: cid, syncOwnReactions: true)
        let first = MessageMark(type: .played, messageId: messageId, userId: "u1", createdAt: Date(timeIntervalSince1970: 1))
        let second = MessageMark(type: .played, messageId: messageId, userId: "u2", createdAt: Date(timeIntervalSince1970: 2))

        try database.writeSynchronously { session in
            let dto = try XCTUnwrap(session.message(id: messageId))
            dto.addMark(first, currentUserId: currentUserId)
            dto.addMark(second, currentUserId: currentUserId)
            dto.addMark(first, currentUserId: currentUserId)
        }

        let message = try XCTUnwrap(database.viewContext.message(id: messageId)?.asModel())
        XCTAssertEqual(message.markGroups, [.played: MessageMarkGroup(count: 2, latestMarks: [second, first])])
        XCTAssertEqual(message.currentUserMarks, [])
    }

    func test_addMark_whenMessageIsSentByCurrentUser_keepsTheLatestMarksWithinTheLimit() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let currentUserId: UserId = .unique
        let limit = MessageMarkGroup.latestMarksLimit
        try database.createCurrentUser(id: currentUserId)
        try saveMessage(.dummy(messageId: messageId, authorUserId: currentUserId, cid: cid), cid: cid, syncOwnReactions: true)

        try database.writeSynchronously { session in
            let dto = try XCTUnwrap(session.message(id: messageId))
            for index in 0...limit {
                let mark = MessageMark(
                    type: .played,
                    messageId: messageId,
                    userId: "u\(index)",
                    createdAt: Date(timeIntervalSince1970: TimeInterval(index))
                )
                dto.addMark(mark, currentUserId: currentUserId)
            }
        }

        let group = try XCTUnwrap(database.viewContext.message(id: messageId)?.asModel().markGroups[.played])
        XCTAssertEqual(group.count, limit + 1)
        XCTAssertEqual(group.latestMarks.count, limit)
        XCTAssertEqual(group.latestMarks.first?.userId, "u\(limit)")
        XCTAssertEqual(group.latestMarks.last?.userId, "u1")
    }

    func test_addMark_whenMarkIsByCurrentUser_addsEachTypeOnce() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let currentUserId: UserId = .unique
        try database.createCurrentUser(id: currentUserId)
        try saveMessage(.dummy(messageId: messageId, cid: cid), cid: cid, syncOwnReactions: true)
        let mark = MessageMark(type: .played, messageId: messageId, userId: currentUserId, createdAt: Date(timeIntervalSince1970: 1))
        let repeated = MessageMark(type: .played, messageId: messageId, userId: currentUserId, createdAt: Date(timeIntervalSince1970: 2))

        try database.writeSynchronously { session in
            let dto = try XCTUnwrap(session.message(id: messageId))
            dto.addMark(mark, currentUserId: currentUserId)
            dto.addMark(repeated, currentUserId: currentUserId)
        }

        let message = try XCTUnwrap(database.viewContext.message(id: messageId)?.asModel())
        XCTAssertEqual(message.currentUserMarks, [mark])
        XCTAssertEqual(message.markGroups, [:])
    }

    func test_addMark_whenNeitherAuthorNorMarkerIsCurrentUser_addsNothing() throws {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let currentUserId: UserId = .unique
        try database.createCurrentUser(id: currentUserId)
        try saveMessage(.dummy(messageId: messageId, cid: cid), cid: cid, syncOwnReactions: true)

        try database.writeSynchronously { session in
            let dto = try XCTUnwrap(session.message(id: messageId))
            dto.addMark(
                MessageMark(type: .played, messageId: messageId, userId: "u1", createdAt: .unique),
                currentUserId: currentUserId
            )
        }

        let message = try XCTUnwrap(database.viewContext.message(id: messageId)?.asModel())
        XCTAssertEqual(message.currentUserMarks, [])
        XCTAssertEqual(message.markGroups, [:])
    }
}

private extension MessageDTO_Tests {
    func saveMessageAfterChannelReset(storedTextUpdatedAt: Date, payloadTextUpdatedAt: Date) throws -> MessageDTO {
        let cid: ChannelId = .unique
        let messageId: MessageId = .unique
        let channelPayload: ChannelPayload = .dummy(channel: .dummy(cid: cid))

        try database.writeSynchronously { session in
            let channel = try session.saveChannel(payload: channelPayload)
            try session.saveMessage(
                payload: .dummy(messageId: messageId, text: "Local text", cid: cid, messageTextUpdatedAt: storedTextUpdatedAt),
                channelDTO: channel,
                syncOwnReactions: false,
                cache: nil
            )
        }

        try database.writeSynchronously { session in
            let channel = try XCTUnwrap(session.channel(cid: cid))
            channel.cleanAllMessagesExcludingLocalOnly()
            try session.saveMessage(
                payload: .dummy(messageId: messageId, text: "Server text", cid: cid, messageTextUpdatedAt: payloadTextUpdatedAt),
                channelDTO: channel,
                syncOwnReactions: false,
                cache: nil
            )
        }

        return try XCTUnwrap(database.viewContext.message(id: messageId))
    }

    func markedPayload(messageId: MessageId, cid: ChannelId) -> MessagePayload {
        .dummy(
            messageId: messageId,
            cid: cid,
            markGroups: ["played": MarkGroupResponse(count: 1, latestBy: [MessageMarkerResponse(createdAt: .unique, userId: "u1")])],
            ownMarks: [OwnMarkResponse(createdAt: .unique, type: "played")]
        )
    }

    func saveMessage(_ payload: MessagePayload, cid: ChannelId, syncOwnReactions: Bool) throws {
        try database.writeSynchronously { session in
            let channel = try session.saveChannel(payload: .dummy(channel: .dummy(cid: cid)))
            try session.saveMessage(payload: payload, channelDTO: channel, syncOwnReactions: syncOwnReactions, cache: nil)
        }
    }
}
