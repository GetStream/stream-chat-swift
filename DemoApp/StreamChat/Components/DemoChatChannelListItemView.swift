//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import StreamChatUI
import UIKit

final class DemoChatChannelListItemView: ChatChannelListItemView {
    override var subtitleText: String? {
        guard let previewMessage else {
            return super.subtitleText
        }

        if let location = previewMessage.sharedLocation {
            let text = location.isLive ? "Live location" : "Static location"
            return previewMessage.isSentByCurrentUser
                ? previewMessageTextForCurrentUser(messageText: text)
                : previewMessageTextFromAnotherUser(previewMessage.author, messageText: text)
        }

        return super.subtitleText
    }

    override var contentBackgroundColor: UIColor {
        // In case it is a message search, we want to ignore the pinning behaviour.
        if content?.searchResult?.message != nil {
            return super.contentBackgroundColor
        }
        if content?.channel.isPinned == true {
            return appearance.colorPalette.backgroundCoreHighlight
        }
        return super.contentBackgroundColor
    }

    override func updateContent() {
        super.updateContent()

        backgroundColor = contentBackgroundColor

        if let demoUnreadCountView = unreadCountView as? DemoChatChannelUnreadCountView {
            demoUnreadCountView.isSoftUnread = content?.searchResult?.message == nil && (content?.channel.isSoftUnread ?? false)
            demoUnreadCountView.invalidateIntrinsicContentSize()
        }
    }
}

final class DemoChatChannelUnreadCountView: ChatChannelUnreadCountView {
    private(set) lazy var softUnreadDotView: UIView = {
        let view = UIView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.accessibilityIdentifier = "softUnreadDotView"
        view.layer.masksToBounds = true
        view.layer.cornerRadius = 5
        return view
    }()

    var isSoftUnread: Bool = false {
        didSet { updateContentIfNeeded() }
    }

    private var badgeViewConstraints: [NSLayoutConstraint] = []
    private var softUnreadDotConstraints: [NSLayoutConstraint] = []

    override func setUpAppearance() {
        super.setUpAppearance()
        softUnreadDotView.backgroundColor = appearance.colorPalette.accentError
    }

    override func setUpLayout() {
        setNeedsLayout()

        addSubview(badgeView)
        addSubview(softUnreadDotView)

        badgeViewConstraints = [
            badgeView.leadingAnchor.constraint(equalTo: leadingAnchor),
            badgeView.trailingAnchor.constraint(equalTo: trailingAnchor),
            badgeView.topAnchor.constraint(equalTo: topAnchor),
            badgeView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ]

        softUnreadDotConstraints = [
            softUnreadDotView.widthAnchor.constraint(equalToConstant: 10),
            softUnreadDotView.heightAnchor.constraint(equalToConstant: 10),
            softUnreadDotView.leadingAnchor.constraint(equalTo: leadingAnchor),
            softUnreadDotView.trailingAnchor.constraint(equalTo: trailingAnchor),
            softUnreadDotView.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(greaterThanOrEqualTo: softUnreadDotView.heightAnchor)
        ]

        NSLayoutConstraint.activate(badgeViewConstraints)
    }

    override func updateContent() {
        let showSoftUnreadDot = content.messages == 0 && isSoftUnread

        isHidden = content.messages == 0 && !isSoftUnread
        badgeView.isHidden = showSoftUnreadDot
        softUnreadDotView.isHidden = !showSoftUnreadDot

        if showSoftUnreadDot {
            NSLayoutConstraint.deactivate(badgeViewConstraints)
            NSLayoutConstraint.activate(softUnreadDotConstraints)
            softUnreadDotView.backgroundColor = badgeView.backgroundColor ?? appearance.colorPalette.accentError
            unreadCountLabel.text = nil
            isAccessibilityElement = true
            accessibilityLabel = "Unread"
        } else {
            NSLayoutConstraint.deactivate(softUnreadDotConstraints)
            NSLayoutConstraint.activate(badgeViewConstraints)
            unreadCountLabel.text = String(content.messages)
            isAccessibilityElement = false
            accessibilityLabel = nil
        }
    }
}
