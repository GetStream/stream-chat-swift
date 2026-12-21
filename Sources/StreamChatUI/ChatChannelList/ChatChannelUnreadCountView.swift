//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import StreamChat
import UIKit

/// A view that shows a number of unread messages in channel, or an unread dot when marked as soft unread.
open class ChatChannelUnreadCountView: _View, ThemeProvider {
    /// The badge view that displays the unread count.
    open private(set) lazy var badgeView = components.badgeView.init()
        .withoutAutoresizingMaskConstraints
        .withAccessibilityIdentifier(identifier: "badgeView")

    /// The dot view shown when the channel is marked as soft unread (`isSoftUnread == true` and `content.messages == 0`).
    open private(set) lazy var softUnreadDotView: UIView = {
        let view = UIView()
            .withoutAutoresizingMaskConstraints
            .withAccessibilityIdentifier(identifier: "softUnreadDotView")
        view.layer.masksToBounds = true
        view.layer.cornerRadius = 5
        view.isAccessibilityElement = true
        view.accessibilityLabel = L10n.Channel.Item.unread
        return view
    }()

    /// The `UILabel` instance that holds number of unread messages.
    open private(set) lazy var unreadCountLabel = badgeView.textLabel
        .withAccessibilityIdentifier(identifier: "unreadCountLabel")

    /// The data this view component shows.
    open var content: ChannelUnreadCount = .noUnread {
        didSet { updateContentIfNeeded() }
    }

    /// Whether the channel is marked as unread without a numeric message count.
    open var isSoftUnread: Bool = false {
        didSet { updateContentIfNeeded() }
    }

    private var badgeViewConstraints: [NSLayoutConstraint] = []
    private var softUnreadDotConstraints: [NSLayoutConstraint] = []

    override open func setUpAppearance() {
        super.setUpAppearance()
        softUnreadDotView.backgroundColor = appearance.colorPalette.accentError
    }

    override open func setUpLayout() {
        super.setUpLayout()

        addSubview(badgeView)
        addSubview(softUnreadDotView)

        badgeViewConstraints = [
            badgeView.leadingAnchor.pin(equalTo: leadingAnchor),
            badgeView.trailingAnchor.pin(equalTo: trailingAnchor),
            badgeView.topAnchor.pin(equalTo: topAnchor),
            badgeView.bottomAnchor.pin(equalTo: bottomAnchor)
        ]

        softUnreadDotConstraints = [
            softUnreadDotView.widthAnchor.pin(equalToConstant: 10),
            softUnreadDotView.heightAnchor.pin(equalToConstant: 10),
            softUnreadDotView.leadingAnchor.pin(equalTo: leadingAnchor),
            softUnreadDotView.trailingAnchor.pin(equalTo: trailingAnchor),
            softUnreadDotView.centerYAnchor.pin(equalTo: centerYAnchor),
            heightAnchor.pin(greaterThanOrEqualTo: softUnreadDotView.heightAnchor)
        ]

        NSLayoutConstraint.activate(badgeViewConstraints)
    }

    override open func updateContent() {
        let showSoftUnreadDot = content.messages == 0 && isSoftUnread

        isHidden = content.messages == 0 && !isSoftUnread
        badgeView.isHidden = showSoftUnreadDot
        softUnreadDotView.isHidden = !showSoftUnreadDot
        softUnreadDotView.isAccessibilityElement = showSoftUnreadDot
        softUnreadDotView.accessibilityLabel = showSoftUnreadDot ? L10n.Channel.Item.unread : nil

        if showSoftUnreadDot {
            NSLayoutConstraint.deactivate(badgeViewConstraints)
            NSLayoutConstraint.activate(softUnreadDotConstraints)
            softUnreadDotView.backgroundColor = badgeView.backgroundColor ?? appearance.colorPalette.accentError
            unreadCountLabel.text = nil
        } else {
            NSLayoutConstraint.deactivate(softUnreadDotConstraints)
            NSLayoutConstraint.activate(badgeViewConstraints)
            unreadCountLabel.text = String(content.messages)
        }
    }
}
