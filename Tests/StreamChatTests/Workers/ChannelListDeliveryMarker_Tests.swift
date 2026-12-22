//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class ChannelListDeliveryMarker_Tests: XCTestCase {
    private var database: DatabaseContainer_Spy!
    private var currentUserUpdater: CurrentUserUpdater_Mock!
    private var validator: MessageDeliveryCriteriaValidator_Mock!
    private var marker: ChannelListDeliveryMarker!

    override func setUpWithError() throws {
        try super.setUpWithError()
        database = DatabaseContainer_Spy(kind: .inMemory)
        currentUserUpdater = CurrentUserUpdater_Mock(database: database, apiClient: APIClient_Spy())
        validator = MessageDeliveryCriteriaValidator_Mock()
        validator.canMarkMessageAsDeliveredClosure = { _, _, _ in true }
        marker = ChannelListDeliveryMarker(
            database: database,
            currentUserUpdater: currentUserUpdater,
            validator: validator
        )
        try database.createCurrentUser()
    }

    override func tearDown() {
        currentUserUpdater.cleanUp()
        marker = nil
        validator = nil
        currentUserUpdater = nil
        database = nil
        super.tearDown()
    }

    func test_markLatestMessagesAsDelivered_sendsOneRequestForChannelsMeetingCriteria() async {
        let message1 = ChatMessage.mock()
        let message2 = ChatMessage.mock()
        let message3 = ChatMessage.mock()
        let channel1 = ChatChannel.mock(cid: .unique, latestMessages: [message1])
        let channel2 = ChatChannel.mock(cid: .unique, latestMessages: [message2])
        let channel3 = ChatChannel.mock(cid: .unique, latestMessages: [message3])
        let channelWithoutMessages = ChatChannel.mock(cid: .unique, latestMessages: [])
        validator.canMarkMessageAsDeliveredClosure = { _, _, channel in channel.cid != channel2.cid }

        await marker.markLatestMessagesAsDelivered(in: [channel1, channel2, channel3, channelWithoutMessages])

        XCTAssertEqual(1, currentUserUpdater.markChannelsDelivered_callCount)
        XCTAssertEqual(
            [
                MessageDeliveryInfo(channelId: channel1.cid, messageId: message1.id),
                MessageDeliveryInfo(channelId: channel3.cid, messageId: message3.id)
            ],
            currentUserUpdater.markChannelsDelivered_deliveredMessages
        )
    }

    func test_markLatestMessagesAsDelivered_whenNoChannelMeetsCriteria_sendsNoRequest() async {
        validator.canMarkMessageAsDeliveredClosure = { _, _, _ in false }

        await marker.markLatestMessagesAsDelivered(in: [ChatChannel.mock(cid: .unique, latestMessages: [.mock()])])

        XCTAssertEqual(0, currentUserUpdater.markChannelsDelivered_callCount)
    }

    func test_markLatestMessagesAsDelivered_whenNoCurrentUser_sendsNoRequest() async throws {
        try database.writeSynchronously { session in
            session.deleteCurrentUser()
        }

        await marker.markLatestMessagesAsDelivered(in: [ChatChannel.mock(cid: .unique, latestMessages: [.mock()])])

        XCTAssertEqual(0, currentUserUpdater.markChannelsDelivered_callCount)
    }

    func test_markLatestMessagesAsDelivered_whenChannelIsRepeated_sendsItOnce() async {
        let message = ChatMessage.mock()
        let channel = ChatChannel.mock(cid: .unique, latestMessages: [message])

        await marker.markLatestMessagesAsDelivered(in: [channel, channel])

        XCTAssertEqual(
            [MessageDeliveryInfo(channelId: channel.cid, messageId: message.id)],
            currentUserUpdater.markChannelsDelivered_deliveredMessages
        )
    }
}
