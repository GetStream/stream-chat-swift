//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import StreamChat
@testable import StreamChatTestTools
@testable import StreamChatUI
import StreamSwiftTestHelpers
import XCTest

@MainActor final class ChatChannelUnreadCountView_Tests: XCTestCase {
    func test_emptyAppearance() {
        let view = ChatChannelUnreadCountView().withoutAutoresizingMaskConstraints
        AssertSnapshot(view)
    }

    func test_defaultAppearance() {
        let view = ChatChannelUnreadCountView().withoutAutoresizingMaskConstraints

        view.content = .mock(messages: 10)
        AssertSnapshot(view, suffix: "2digits")

        view.content = .mock(messages: 100)
        AssertSnapshot(view, suffix: "3digits")
    }

    func test_appearanceCustomization_usingComponents() {
        let appearance = Appearance()
        appearance.colorPalette.accentError = .green

        let view = ChatChannelUnreadCountView().withoutAutoresizingMaskConstraints
        view.appearance = appearance

        view.content = .mock(messages: 10)
        AssertSnapshot(view)
    }

    func test_appearanceCustomization_usingSubclassing() {
        class TestView: ChatChannelUnreadCountView {
            override func setUpAppearance() {
                super.setUpAppearance()
                badgeView.backgroundColor = .blue
            }

            override func setUpLayout() {
                super.setUpLayout()
                NSLayoutConstraint.activate([
                    heightAnchor.constraint(equalToConstant: 50),
                    widthAnchor.constraint(equalToConstant: 50)
                ])
            }
        }

        let view = TestView().withoutAutoresizingMaskConstraints
        view.content = .mock(messages: 1000)
        AssertSnapshot(view)
    }

    func test_softUnread_displaysDotAndAccessibilityLabel() {
        let container = UIView()
        let view = ChatChannelUnreadCountView().withoutAutoresizingMaskConstraints
        container.addSubview(view)

        view.content = .noUnread
        view.isSoftUnread = true

        XCTAssertFalse(view.isHidden)
        XCTAssertTrue(view.badgeView.isHidden)
        XCTAssertFalse(view.softUnreadDotView.isHidden)
        XCTAssertFalse(view.isAccessibilityElement)
        XCTAssertTrue(view.softUnreadDotView.isAccessibilityElement)
        XCTAssertEqual(view.softUnreadDotView.accessibilityLabel, L10n.Channel.Item.unread)

        view.content = .mock(messages: 3)

        XCTAssertFalse(view.isHidden)
        XCTAssertFalse(view.badgeView.isHidden)
        XCTAssertTrue(view.softUnreadDotView.isHidden)
        XCTAssertEqual(view.unreadCountLabel.text, "3")
        XCTAssertFalse(view.isAccessibilityElement)
        XCTAssertFalse(view.softUnreadDotView.isAccessibilityElement)
        XCTAssertNil(view.softUnreadDotView.accessibilityLabel)

        view.content = .noUnread
        view.isSoftUnread = false

        XCTAssertTrue(view.isHidden)
        XCTAssertTrue(view.softUnreadDotView.isHidden)
        XCTAssertFalse(view.softUnreadDotView.isAccessibilityElement)
    }
}
