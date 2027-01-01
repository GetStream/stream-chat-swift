//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

import Foundation

struct ActiveLiveLocationItem: Sendable {
    let messageId: MessageId
    let endAt: Date?
}

/// An observer type that observes all active live locations in the database.
typealias ActiveLiveLocationsObserver = StateLayerDatabaseObserver<ListResult, ActiveLiveLocationItem, MessageDTO>

/// A worker that is responsible for tracking when the end time of active locations is reached.
class ActiveLiveLocationsEndTimeTracker: Worker, @unchecked Sendable {
    private let activeLiveLocationsObserver: ActiveLiveLocationsObserver
    private let _workItems = AllocatedUnfairLock([String: DispatchWorkItem]())
    internal var workItems: [String: DispatchWorkItem] {
        _workItems.value
    }

    private let queue = DispatchQueue(label: "io.getstream.ActiveLiveLocationsEndTimeTracker")

    override init(
        database: DatabaseContainer,
        apiClient: APIClient
    ) {
        activeLiveLocationsObserver = ActiveLiveLocationsObserver(
            database: database,
            fetchRequest: MessageDTO.activeLiveLocationMessagesFetchRequest(),
            itemCreator: { ActiveLiveLocationItem(messageId: $0.id, endAt: $0.location?.endAt?.bridgeDate) },
            itemReuseKeyPaths: (\ActiveLiveLocationItem.messageId, \MessageDTO.id)
        )
        super.init(database: database, apiClient: apiClient)
        startObserving()
    }

    private func startObserving() {
        activeLiveLocationsObserver.startObserving(waitForInitialFetch: false) { [weak self] _, changes in
            self?.handle(changes: changes)
        }
    }

    private func handle(changes: [ListChange<ActiveLiveLocationItem>]) {
        guard !changes.isEmpty else {
            return
        }

        for change in changes {
            switch change {
            case let .insert(item, _):
                guard let endAt = item.endAt else { continue }
                scheduleInactiveLocation(for: item.messageId, at: endAt)
            case let .remove(item, _):
                setInactiveLocation(for: item.messageId)
                cancelWorkItem(for: item.messageId)
            case .move, .update:
                break
            }
        }
    }

    private func scheduleInactiveLocation(for messageId: String, at endAt: Date) {
        let workItem = DispatchWorkItem { [weak self] in
            self?.setInactiveLocation(for: messageId)
        }
        _workItems.withLock { items in
            items[messageId]?.cancel()
            items[messageId] = workItem
        }

        let endAtTime = endAt.timeIntervalSinceNow
        queue.asyncAfter(deadline: .now() + endAtTime, execute: workItem)
    }

    /// It sets the location as inactive in the database and removes it from the active live locations.
    ///
    /// The update of `updatedAt` is needed for the UI to be updated.
    /// The reason is because otherwise the `Equatable` of `SharedLocation` won't have any effect.
    /// Since the `endAt` is not changed, and the `isLiveSharingActive` property is a computed one.
    /// Which means, that when the `Equatable` is checked, it will return `true` and the UI won't update.
    private func setInactiveLocation(for messageId: String) {
        database.write { session in
            let message = session.message(id: messageId)
            message?.isActiveLiveLocation = false
            message?.location?.updatedAt = DBDate() // This is need for the UI to be updated.
            if let location = message?.location {
                message?.channel?.activeLiveLocations.remove(location)
            }
        }
        cancelWorkItem(for: messageId)
    }

    private func cancelWorkItem(for messageId: String) {
        _workItems.withLock { items in
            items[messageId]?.cancel()
            items.removeValue(forKey: messageId)
        }
    }
}
