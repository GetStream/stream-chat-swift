//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

import Combine
@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class PollListController_Combine_Tests: iOS13TestCase {
    private var controller: PollListController!
    private var cancellables: Set<AnyCancellable>!
    private var client: ChatClient_Mock!

    override func setUp() {
        super.setUp()
        client = ChatClient_Mock.mock
        controller = client.pollListController()
        cancellables = []
    }

    override func tearDown() {
        cancellables = nil
        AssertAsync.canBeReleased(&controller)
        controller = nil
        client = nil
        super.tearDown()
    }

    func test_statePublisher() {
        var states = [DataController.State]()
        controller.statePublisher.sink { states.append($0) }.store(in: &cancellables)

        // The publisher keeps the controller alive.
        weak var controller = controller
        self.controller = nil
        controller?.state = .remoteDataFetched

        XCTAssertEqual(states, [.localDataFetched, .remoteDataFetched])
    }

    func test_pollsChangesPublisher() {
        var receivedChanges = [[ListChange<Poll>]]()
        controller.pollsChangesPublisher.sink { receivedChanges.append($0) }.store(in: &cancellables)

        // The publisher keeps the controller alive.
        weak var controller = controller
        self.controller = nil
        let changes: [ListChange<Poll>] = [.insert(.unique, index: IndexPath(item: 0, section: 0))]
        controller?.delegateCallback { [controller] in $0.controller(controller!, didChangePolls: changes) }

        XCTAssertEqual(receivedChanges, [changes])
    }
}
