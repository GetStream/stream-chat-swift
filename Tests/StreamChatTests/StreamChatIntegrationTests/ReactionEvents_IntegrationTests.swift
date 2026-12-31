//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation
@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class ReactionEvents_IntegrationTests: XCTestCase {
    var client: ChatClient!
    var currentUserId: UserId!

    let eventDecoder = EventDecoder()

    override func setUp() {
        super.setUp()

        var config = ChatClientConfig(apiKeyString: "Integration_Tests_Key")
        config.isLocalStorageEnabled = false
        config.isClientInActiveMode = false

        currentUserId = .unique
        client = ChatClient(
            config: config,
            environment: .withZeroEventBatchingPeriod
        )
        try! client.databaseContainer.createCurrentUser(id: currentUserId)
        client.connectUser(userInfo: .init(id: currentUserId), token: .development(userId: currentUserId))
    }

    func test_ReactionNewEventPayload_isHandled() throws {
        let json = XCTestCase.mockData(fromJSONFile: "ReactionNew")
        let event = try eventDecoder.decode(from: json) as? WSEvent
        XCTAssertTrue(event?.rawValue is ReactionNewEventDTO)

        // For message to be received, we need to have channel:
        try client.databaseContainer.createChannel(
            cid: .init(type: .messaging, id: "general"),
            withMessages: true,
            withQuery: false
        )

        try client.databaseContainer.createMessage(
            id: "0e042a9c-d648-4a28-8ed6-dbdb2b7b4779", cid: .init(type: .messaging, id: "general")
        )

        XCTAssertTrue(
            client.databaseContainer.viewContext.message(id: "0e042a9c-d648-4a28-8ed6-dbdb2b7b4779")?.latestReactions
                .isEmpty ?? false
        )

        let unwrappedEvent = try XCTUnwrap(event)
        client.eventNotificationCenter.process(unwrappedEvent)

        AssertAsync {
            Assert.willBeFalse(
                self.client.databaseContainer.viewContext.message(
                    id: "0e042a9c-d648-4a28-8ed6-dbdb2b7b4779"
                )?.latestReactions.isEmpty ?? true
            )
        }
    }

    func test_ReactionUpdatedEventPayload_isHandled() throws {
        let json = XCTestCase.mockData(fromJSONFile: "ReactionUpdated")
        let event = try eventDecoder.decode(from: json) as? WSEvent
        XCTAssertTrue(event?.rawValue is ReactionUpdatedEventDTO)

        let newReactionJSON = XCTestCase.mockData(fromJSONFile: "ReactionNew")
        let newReactionEvent = (try eventDecoder.decode(from: newReactionJSON) as? WSEvent)?.rawValue as? ReactionNewEventDTO
        let newReactionPayload = try XCTUnwrap(newReactionEvent?.reaction)

        // For message to be received, we need to have channel:
        try client.databaseContainer.createChannel(
            cid: .init(type: .messaging, id: "general"),
            withMessages: true,
            withQuery: false
        )

        let lastUpdateMessageTime = "2020-06-20 17:09:56 +0000"

        try client.databaseContainer.createMessage(
            id: "0e042a9c-d648-4a28-8ed6-dbdb2b7b4779",
            latestReactions: [newReactionPayload],
            type: .regular
        )

        XCTAssertEqual(
            try client.databaseContainer.viewContext.message(
                id: "0e042a9c-d648-4a28-8ed6-dbdb2b7b4779"
            )?.asModel().latestReactions.first?.updatedAt.description,
            lastUpdateMessageTime
        )

        let unwrappedUpdate = try XCTUnwrap(event)
        client.eventNotificationCenter.process(unwrappedUpdate)

        AssertAsync {
            Assert.willBeEqual(
                try? self.client.databaseContainer.viewContext.message(
                    id: "0e042a9c-d648-4a28-8ed6-dbdb2b7b4779"
                )?.asModel().latestReactions.first?.updatedAt.description,
                "2020-07-20 17:09:56 +0000"
            )
        }
    }

    func test_ReactionDeletedEventPayload_isHandled() throws {
        let json = XCTestCase.mockData(fromJSONFile: "ReactionDeleted")
        let event = try eventDecoder.decode(from: json) as? WSEvent
        XCTAssertTrue(event?.rawValue is ReactionDeletedEventDTO)

        // For message to be received, we need to have channel:
        try client.databaseContainer.createChannel(
            cid: .init(type: .messaging, id: "general"),
            withMessages: true,
            withQuery: false
        )

        try client.databaseContainer.createMessage(
            id: "0e042a9c-d648-4a28-8ed6-dbdb2b7b4779", cid: .init(type: .messaging, id: "general")
        )

        XCTAssertTrue(
            client.databaseContainer.viewContext.message(id: "0e042a9c-d648-4a28-8ed6-dbdb2b7b4779")?.latestReactions
                .isEmpty ?? false
        )

        let unwrappedEvent = try XCTUnwrap(event)
        client.eventNotificationCenter.process(unwrappedEvent)

        AssertAsync {
            Assert.willBeFalse(
                self.client.databaseContainer.viewContext.message(
                    id: "0e042a9c-d648-4a28-8ed6-dbdb2b7b4779"
                )?.latestReactions.isEmpty ?? true
            )
        }
    }

    // MARK: DTO -> Event

    func test_reactionNewEventDTO_toDomainEvent() throws {
        // Create database session
        let session = DatabaseContainer_Spy(kind: .inMemory).viewContext

        // Create event payload
        let channel: ChannelDetailPayload = .dummy(cid: .unique)
        let message: MessagePayload = .dummy(messageId: .unique, authorUserId: .unique, cid: channel.cid)
        let user: UserPayload = .dummy(userId: .unique)
        let reaction: MessageReactionPayload = .dummy(messageId: message.id, user: user)

        let eventPayload = ReactionNewEventDTO(
            channel: channel,
            cid: channel.cid,
            createdAt: .unique,
            message: message,
            reaction: reaction,
            user: user
        )

        // Assert event creation fails due to missing dependencies in database
        XCTAssertNil(eventPayload.toDomainEvent(session: session))

        // Save event to database
        try session.saveUser(payload: user)
        _ = try session.saveChannel(payload: channel, query: nil, cache: nil)
        _ = try session.saveMessage(payload: message, cache: nil)
        try session.saveReaction(payload: reaction, query: nil, cache: nil)

        // Assert event can be created and has correct fields
        let event = try XCTUnwrap(eventPayload.toDomainEvent(session: session) as? ReactionNewEvent)
        XCTAssertEqual(event.cid, eventPayload.cid)
        XCTAssertEqual(event.message.id, eventPayload.message?.id)
        XCTAssertEqual(event.user.id, eventPayload.user?.id)
        XCTAssertEqual(event.reaction.type, eventPayload.reaction?.type)
        XCTAssertEqual(event.reaction.score, eventPayload.reaction?.score)
        XCTAssertEqual(event.createdAt, eventPayload.createdAt)
    }

    func test_reactionUpdatedEventDTO_toDomainEvent() throws {
        // Create database session
        let session = DatabaseContainer_Spy(kind: .inMemory).viewContext

        // Create event payload
        let channel: ChannelDetailPayload = .dummy(cid: .unique)
        let message: MessagePayload = .dummy(messageId: .unique, authorUserId: .unique, cid: channel.cid)
        let user: UserPayload = .dummy(userId: .unique)
        let reaction: MessageReactionPayload = .dummy(messageId: message.id, user: user)

        let eventPayload = ReactionUpdatedEventDTO(
            channel: channel,
            cid: channel.cid,
            createdAt: .unique,
            message: message,
            reaction: reaction,
            user: user
        )

        // Assert event creation fails due to missing dependencies in database
        XCTAssertNil(eventPayload.toDomainEvent(session: session))

        // Save event to database
        try session.saveUser(payload: user)
        _ = try session.saveChannel(payload: channel, query: nil, cache: nil)
        _ = try session.saveMessage(payload: message, cache: nil)
        try session.saveReaction(payload: reaction, query: nil, cache: nil)

        // Assert event can be created and has correct fields
        let event = try XCTUnwrap(eventPayload.toDomainEvent(session: session) as? ReactionUpdatedEvent)
        XCTAssertEqual(event.cid, eventPayload.cid)
        XCTAssertEqual(event.message.id, eventPayload.message.id)
        XCTAssertEqual(event.user.id, eventPayload.user?.id)
        XCTAssertEqual(event.reaction.type, eventPayload.reaction?.type)
        XCTAssertEqual(event.reaction.score, eventPayload.reaction?.score)
        XCTAssertEqual(event.createdAt, eventPayload.createdAt)
    }

    func test_reactionDeletedEventDTO_toDomainEvent() throws {
        // Create database session
        let session = DatabaseContainer_Spy(kind: .inMemory).viewContext

        // Create event payload
        let channel: ChannelDetailPayload = .dummy(cid: .unique)
        let message: MessagePayload = .dummy(messageId: .unique, authorUserId: .unique, cid: channel.cid)
        let user: UserPayload = .dummy(userId: .unique)
        let reaction: MessageReactionPayload = .dummy(messageId: message.id, user: user)

        let eventPayload = ReactionDeletedEventDTO(
            channel: channel,
            cid: channel.cid,
            createdAt: .unique,
            message: message,
            reaction: reaction,
            user: user
        )

        // Assert event creation fails due to missing dependencies in database
        XCTAssertNil(eventPayload.toDomainEvent(session: session))

        // Save event to database
        try session.saveUser(payload: user)
        _ = try session.saveChannel(payload: channel, query: nil, cache: nil)
        _ = try session.saveMessage(payload: message, cache: nil)
        try session.saveReaction(payload: reaction, query: nil, cache: nil)

        // Assert event can be created and has correct fields
        let event = try XCTUnwrap(eventPayload.toDomainEvent(session: session) as? ReactionDeletedEvent)
        XCTAssertEqual(event.cid, eventPayload.cid)
        XCTAssertEqual(event.message.id, eventPayload.message?.id)
        XCTAssertEqual(event.user.id, eventPayload.user?.id)
        XCTAssertEqual(event.reaction.type, eventPayload.reaction?.type)
        XCTAssertEqual(event.reaction.score, eventPayload.reaction?.score)
        XCTAssertEqual(event.createdAt, eventPayload.createdAt)
    }

    func test_reactionDeletedEventDTO_toDomainEvent_whenReactionAlreadyDeletedFromDatabase() throws {
        let session = DatabaseContainer_Spy(kind: .inMemory).viewContext

        let channel: ChannelDetailPayload = .dummy(cid: .unique)
        let message: MessagePayload = .dummy(messageId: .unique, authorUserId: .unique, cid: channel.cid)
        let user: UserPayload = .dummy(userId: .unique)
        let reaction: MessageReactionPayload = .dummy(type: "love", messageId: message.id, user: user)

        let eventPayload = ReactionDeletedEventDTO(
            channel: channel,
            cid: channel.cid,
            createdAt: .unique,
            message: message,
            reaction: reaction,
            user: user
        )

        try session.saveUser(payload: user)
        _ = try session.saveChannel(payload: channel, query: nil, cache: nil)
        _ = try session.saveMessage(payload: message, cache: nil)

        let event = try XCTUnwrap(eventPayload.toDomainEvent(session: session) as? ReactionDeletedEvent)
        XCTAssertEqual(event.cid, eventPayload.cid)
        XCTAssertEqual(event.message.id, message.id)
        XCTAssertEqual(event.user.id, user.id)
        XCTAssertEqual(event.reaction.type, reaction.type)
        XCTAssertEqual(event.reaction.author.id, user.id)
        XCTAssertEqual(event.createdAt, eventPayload.createdAt)
    }

    @MainActor
    func test_ReactionDeletedEvent_fromAnotherUser_removesReactionFromReactionListControllerAndEmitsEvent() throws {
        let channel: ChannelDetailPayload = .dummy(cid: .unique)
        let messageId: MessageId = .unique
        let currentUser: UserPayload = .dummy(userId: currentUserId)
        let anotherUser: UserPayload = .dummy(userId: .unique)
        let currentUserReaction: MessageReactionPayload = .dummy(type: "wow", messageId: messageId, user: currentUser)
        let anotherUserReaction: MessageReactionPayload = .dummy(type: "love", messageId: messageId, user: anotherUser)

        try client.databaseContainer.writeSynchronously { session in
            try session.saveChannel(payload: channel, query: nil, cache: nil)
            try session.saveMessage(
                payload: .dummy(
                    messageId: messageId,
                    latestReactions: [currentUserReaction, anotherUserReaction],
                    ownReactions: [currentUserReaction],
                    cid: channel.cid
                ),
                syncOwnReactions: true,
                skipDraftUpdate: false,
                cache: nil
            )
        }

        let reactionListController = client.reactionListController(for: messageId)
        let reactionListChanged = expectation(description: "reaction list controller updated")
        let reactionListDelegate = ReactionListDelegateStub { controller, _ in
            if controller.reactions.map(\.author.id) == [self.currentUserId] {
                reactionListChanged.fulfill()
            }
        }
        reactionListController.delegate = reactionListDelegate
        XCTAssertEqual(Set(reactionListController.reactions.map(\.author.id)), [currentUserId, anotherUser.id])

        let eventsController = client.eventsController()
        let eventReceived = expectation(description: "ReactionDeletedEvent received")
        let eventsDelegate = EventsDelegateStub { event in
            if let deletedEvent = event as? ReactionDeletedEvent {
                XCTAssertEqual(deletedEvent.message.id, messageId)
                XCTAssertEqual(deletedEvent.user.id, anotherUser.id)
                XCTAssertEqual(deletedEvent.reaction.type, "love")
                eventReceived.fulfill()
            }
        }
        eventsController.delegate = eventsDelegate

        let eventDTO = ReactionDeletedEventDTO(
            channel: channel,
            cid: channel.cid,
            createdAt: .unique,
            message: .dummy(messageId: messageId, latestReactions: [currentUserReaction], cid: channel.cid),
            reaction: anotherUserReaction,
            user: anotherUser
        )

        client.eventNotificationCenter.process(WSEvent.typeReactionDeletedEvent(eventDTO))

        wait(for: [reactionListChanged, eventReceived], timeout: defaultTimeout)
        XCTAssertEqual(reactionListController.reactions.map(\.author.id), [currentUserId])
    }
}

@MainActor
private final class ReactionListDelegateStub: ChatReactionListControllerDelegate {
    private let onDidChange: (ChatReactionListController, [ListChange<ChatMessageReaction>]) -> Void

    init(onDidChange: @escaping (ChatReactionListController, [ListChange<ChatMessageReaction>]) -> Void) {
        self.onDidChange = onDidChange
    }

    func controller(
        _ controller: ChatReactionListController,
        didChangeReactions changes: [ListChange<ChatMessageReaction>]
    ) {
        onDidChange(controller, changes)
    }
}

@MainActor
private final class EventsDelegateStub: EventsControllerDelegate {
    private let onReceive: (Event) -> Void

    init(onReceive: @escaping (Event) -> Void) {
        self.onReceive = onReceive
    }

    func eventsController(_ controller: EventsController, didReceiveEvent event: Event) {
        onReceive(event)
    }
}
