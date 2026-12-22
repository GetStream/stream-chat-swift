//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import StreamChat
import UIKit

/// Button used for sending a message, or any type of content.
open class SendButton: _Button, AppearanceProvider {
    /// Override this variable to enable custom behavior upon button enabled.
    override open var isEnabled: Bool {
        didSet {
            isEnabledChangeAnimation(isEnabled)
        }
    }

    override open func setUpAppearance() {
        super.setUpAppearance()

        let normalStateImage = appearance.images.sendArrow
        setImage(normalStateImage, for: .normal)

        let buttonColor: UIColor = appearance.colorPalette.inputSendIconDisabled
        let disabledStateImage = appearance.images.sendArrow.withTintColor(buttonColor, renderingMode: .alwaysOriginal)
        setImage(disabledStateImage, for: .disabled)
    }

    /// The animation when the `isEnabled` state changes.
    open func isEnabledChangeAnimation(_ isEnabled: Bool) {
        // A flipped arrow points the other way in right-to-left layouts, so it needs the opposite rotation to point up.
        let isArrowFlipped = effectiveUserInterfaceLayoutDirection == .rightToLeft
            && image(for: .normal)?.flipsForRightToLeftLayoutDirection == true
        let rotationAngle: CGFloat = isArrowFlipped ? .pi / 2.0 : -.pi / 2.0
        Animate {
            self.transform = isEnabled
                ? CGAffineTransform(rotationAngle: rotationAngle)
                : .identity
        }
    }
}
