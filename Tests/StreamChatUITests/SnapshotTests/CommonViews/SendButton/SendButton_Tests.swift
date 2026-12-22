//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import StreamChat
@testable import StreamChatTestTools
@testable import StreamChatUI
import StreamSwiftTestHelpers
import SwiftUI
import XCTest

@MainActor final class SendButton_Tests: XCTestCase {
    private lazy var container = UIView().withoutAutoresizingMaskConstraints

    override func setUp() {
        super.setUp()
        container.subviews.forEach { $0.removeFromSuperview() }
    }

    func test_defaultAppearance() {
        let view = SendButton().withoutAutoresizingMaskConstraints
        container.embed(view)

        view.isEnabled = true
        AssertSnapshot(container, variants: .onlyUserInterfaceStyles, suffix: "new-enabled")

        view.isEnabled = false
        AssertSnapshot(container, variants: .onlyUserInterfaceStyles, suffix: "new-disabled")
    }

    func test_isEnabled_whenLeftToRight_thenRotatesArrowCounterclockwise() {
        let view = SendButton()
        view.semanticContentAttribute = .forceLeftToRight

        view.isEnabled = true

        XCTAssertEqual(view.transform, CGAffineTransform(rotationAngle: -.pi / 2))
    }

    func test_isEnabled_whenRightToLeft_thenRotatesFlippedArrowClockwise() {
        let view = SendButton()
        view.semanticContentAttribute = .forceRightToLeft
        let container = UIView()
        container.addSubview(view)

        view.isEnabled = true

        XCTAssertEqual(view.transform, CGAffineTransform(rotationAngle: .pi / 2))
    }

    func test_isEnabled_whenRightToLeftWithUnflippedImage_thenRotatesArrowCounterclockwise() {
        let view = SendButton()
        view.semanticContentAttribute = .forceRightToLeft
        view.setImage(TestImages.vader.image, for: .normal)

        view.isEnabled = true

        XCTAssertEqual(view.transform, CGAffineTransform(rotationAngle: -.pi / 2))
    }

    func test_appearanceCustomization_usingAppearance() {
        let appearance = Appearance()
        appearance.images.sendArrow = TestImages.vader.image.tinted(with: .systemPink)!
        appearance.colorPalette.accentNeutral = .black

        let view = SendButton().withoutAutoresizingMaskConstraints
        view.appearance = appearance

        container.embed(view)

        view.isEnabled = true
        AssertSnapshot(container, variants: .onlyUserInterfaceStyles, suffix: "new-enabled")

        view.isEnabled = false
        AssertSnapshot(container, variants: .onlyUserInterfaceStyles, suffix: "new-disabled")
    }

    func test_appearanceCustomization_usingSubclassing() {
        class TestView: SendButton {
            override func setUpAppearance() {
                setTitle("🥪", for: .normal)
                setTitle("🤷🏻‍♂️", for: .disabled)
            }
        }

        let view = TestView().withoutAutoresizingMaskConstraints

        container.embed(view)
        view.isEnabled = true
        AssertSnapshot(container, variants: .onlyUserInterfaceStyles, suffix: "new-enabled")

        view.isEnabled = false
        AssertSnapshot(container, variants: .onlyUserInterfaceStyles, suffix: "new-disabled")
    }
}
