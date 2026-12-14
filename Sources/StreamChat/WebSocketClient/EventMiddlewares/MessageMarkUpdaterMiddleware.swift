//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// Applies the marks other users put on the current user's messages, and the marks the current user puts
/// from other devices.
struct MessageMarkUpdaterMiddleware: EventMiddleware {
    func handle(event: Event, session: DatabaseSession) -> Event? {
        guard
            let event = event as? MessageMarkAddedEventDTO,
            let currentUserId = session.currentUser?.user.id,
            let messageDTO = session.message(id: event.messageId)
        else { return event }

        messageDTO.addMark(event.mark.asModel(), currentUserId: currentUserId)
        return event
    }
}
