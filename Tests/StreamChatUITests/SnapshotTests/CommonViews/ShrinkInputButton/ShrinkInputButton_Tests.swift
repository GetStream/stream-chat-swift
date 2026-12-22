//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChatUI
import StreamSwiftTestHelpers
import XCTest

@MainActor final class ShrinkInputButton_Tests: XCTestCase {
    func test_rightToLeft_flipsArrow() {
        let container = UIView().withoutAutoresizingMaskConstraints
        let view = ShrinkInputButton().withoutAutoresizingMaskConstraints
        // The right-to-left snapshot variant does not flip button images.
        view.semanticContentAttribute = .forceRightToLeft
        container.embed(view)

        AssertSnapshot(container)
    }
}
