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
        // The arrow is flipped in right-to-left layouts, so it needs the opposite rotation to point up.
        let rotationAngle: CGFloat = effectiveUserInterfaceLayoutDirection == .rightToLeft ? .pi / 2.0 : -.pi / 2.0
        Animate {
            self.transform = isEnabled
                ? CGAffineTransform(rotationAngle: rotationAngle)
                : .identity
        }
    }
}
