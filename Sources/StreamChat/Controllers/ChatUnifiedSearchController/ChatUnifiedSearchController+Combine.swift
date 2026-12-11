//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Combine
import Foundation

extension ChatUnifiedSearchController {
    /// A publisher emitting a new value every time the state of the controller changes.
    public var statePublisher: AnyPublisher<DataController.State, Never> {
        basePublishers.state.keepAlive(self)
    }

    /// A publisher emitting a new value every time the results change.
    public var resultsChangesPublisher: AnyPublisher<UnifiedSearchResults, Never> {
        basePublishers.resultsChanges.keepAlive(self)
    }

    class BasePublishers {
        unowned let controller: ChatUnifiedSearchController

        let state: CurrentValueSubject<DataController.State, Never>
        let resultsChanges: PassthroughSubject<UnifiedSearchResults, Never> = .init()

        init(controller: ChatUnifiedSearchController) {
            self.controller = controller
            state = .init(controller.state)
            controller.multicastDelegate.add(additionalDelegate: self)
        }
    }
}

extension ChatUnifiedSearchController.BasePublishers: ChatUnifiedSearchControllerDelegate {
    func controller(_ controller: DataController, didChangeState state: DataController.State) {
        self.state.send(state)
    }

    func controller(
        _ controller: ChatUnifiedSearchController,
        didChangeResults results: UnifiedSearchResults
    ) {
        resultsChanges.send(results)
    }
}
