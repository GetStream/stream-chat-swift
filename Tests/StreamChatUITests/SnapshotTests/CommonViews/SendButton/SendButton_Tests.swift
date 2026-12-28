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

    func test_arrowDirection() {
        for variant in SnapshotVariant.all {
            let container = UIView().withoutAutoresizingMaskConstraints
            let disabledButton = SendButton()
            let enabledButton = SendButton()
            // Button images flip only with the semantic content attribute, not with the layout direction trait of the variant.
            let isRightToLeft = variant.traits.layoutDirection == .rightToLeft
            disabledButton.semanticContentAttribute = isRightToLeft ? .forceRightToLeft : .forceLeftToRight
            enabledButton.semanticContentAttribute = disabledButton.semanticContentAttribute
            let stackView = UIStackView(arrangedSubviews: [disabledButton, enabledButton]).withoutAutoresizingMaskConstraints
            container.embed(stackView)

            disabledButton.isEnabled = false
            enabledButton.isEnabled = true
            AssertSnapshot(container, variants: [variant])
        }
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
