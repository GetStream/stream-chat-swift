//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChatCommonUI
import UIKit
import XCTest

@MainActor
final class StreamAnimatedImage_Tests: XCTestCase {
    func test_apply_loadsNewDataOnceAndUnloadsForNil() {
        let engine = AnimatedImageEngine_Mock()
        let view = StreamAnimatedImage(data: nil).makeView()
        view.engine = engine
        let sut = StreamAnimatedImage(data: GIFFixtures.gifData(frameDelays: [0.1, 0.1]))

        sut.apply(to: view)
        sut.apply(to: view)
        XCTAssertEqual(engine.loadCallCount, 1)
        StreamAnimatedImage(data: nil).apply(to: view)

        XCTAssertNil(view.animatedImageData)
        XCTAssertNil(view.image)
        XCTAssertEqual(engine.unloadCallCount, 1)
    }
}
