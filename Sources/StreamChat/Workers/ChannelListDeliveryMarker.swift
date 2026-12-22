//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

final class ChannelListDeliveryMarker: Sendable {
    let database: DatabaseContainer
    let currentUserUpdater: CurrentUserUpdater
    let validator: MessageDeliveryCriteriaValidating

    init(
        database: DatabaseContainer,
        currentUserUpdater: CurrentUserUpdater,
        validator: MessageDeliveryCriteriaValidating = MessageDeliveryCriteriaValidator()
    ) {
        self.database = database
        self.currentUserUpdater = currentUserUpdater
        self.validator = validator
    }

    // Returns once the request is sent, without waiting for the response.
    func markLatestMessagesAsDelivered(in channels: [ChatChannel]) async {
        guard !channels.isEmpty else { return }
        guard let currentUser = try? await database.read({ try $0.currentUser?.asModel() }) else { return }

        var markedChannelIds = Set<ChannelId>()
        let deliveries: [MessageDeliveryInfo] = channels.compactMap { channel in
            guard markedChannelIds.insert(channel.cid).inserted else { return nil }
            guard let message = channel.latestMessages.first else { return nil }
            guard validator.canMarkMessageAsDelivered(message, for: currentUser, in: channel) else { return nil }
            return MessageDeliveryInfo(channelId: channel.cid, messageId: message.id)
        }
        guard !deliveries.isEmpty else { return }

        currentUserUpdater.markMessagesAsDelivered(deliveries) { error in
            if let error {
                log.error("Failed to mark channels as delivered: \(error)")
            }
        }
    }
}
