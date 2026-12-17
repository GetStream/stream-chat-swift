//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Combine
@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class ChatUnifiedSearchController_Combine_Tests: iOS13TestCase {
    var unifiedSearchController: ChatUnifiedSearchController!
    var cancellables: Set<AnyCancellable>!

    override func setUp() {
        super.setUp()
        unifiedSearchController = .init(client: .mock)
        cancellables = []
    }

    override func tearDown() {
        cancellables = nil
        AssertAsync.canBeReleased(&unifiedSearchController)
        unifiedSearchController = nil
        super.tearDown()
    }

    func test_statePublisher() {
        var recording = Record<DataController.State, Never>.Recording()

        unifiedSearchController
            .statePublisher
            .sink(receiveValue: { recording.receive($0) })
            .store(in: &cancellables)

        // Keep only the weak reference to the controller. The existing publisher should keep it alive.
        let controller = { [weak unifiedSearchController] in unifiedSearchController }
        unifiedSearchController = nil

        controller()?.delegateCallback { [controller = controller()] in
            $0.controller(controller!, didChangeState: .remoteDataFetched)
        }

        XCTAssertEqual(recording.output, [.initialized, .remoteDataFetched])
    }

    func test_resultsChangesPublisher() {
        var recording = Record<UnifiedSearchResults, Never>.Recording()

        unifiedSearchController
            .resultsChangesPublisher
            .sink(receiveValue: { recording.receive($0) })
            .store(in: &cancellables)

        // Keep only the weak reference to the controller. The existing publisher should keep it alive.
        let controller = { [weak unifiedSearchController] in unifiedSearchController }
        unifiedSearchController = nil

        let results = UnifiedSearchResults.mock(users: .mock(items: [.mock(id: "u1")]))
        controller()?.delegateCallback { [controller = controller()] in
            $0.controller(controller!, didChangeResults: results)
        }

        XCTAssertEqual(recording.output, [results])
    }
}
