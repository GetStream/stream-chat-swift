//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Combine
import Foundation

extension PollListController {
    /// A publisher emitting a new value every time the state of the controller changes.
    public var statePublisher: AnyPublisher<DataController.State, Never> {
        basePublishers.state.keepAlive(self)
    }

    /// A publisher emitting a new value every time the polls change.
    public var pollsChangesPublisher: AnyPublisher<[ListChange<Poll>], Never> {
        basePublishers.pollsChanges.keepAlive(self)
    }

    class BasePublishers {
        let state: CurrentValueSubject<DataController.State, Never>
        let pollsChanges: PassthroughSubject<[ListChange<Poll>], Never>

        init(controller: PollListController) {
            state = .init(controller.state)
            pollsChanges = .init()

            controller.multicastDelegate.add(additionalDelegate: self)
        }
    }
}

extension PollListController.BasePublishers: PollListControllerDelegate {
    func controller(_ controller: DataController, didChangeState state: DataController.State) {
        self.state.send(state)
    }

    func controller(_ controller: PollListController, didChangePolls changes: [ListChange<Poll>]) {
        pollsChanges.send(changes)
    }
}
