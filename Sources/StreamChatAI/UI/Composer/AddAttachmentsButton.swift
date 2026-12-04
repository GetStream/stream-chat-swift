//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import StreamCore
import SwiftUI

/// The default leading button for ``AIComposerView``.
///
/// Renders a circular `+` icon that, when tapped, opens the attachment picker sheet.
/// The ``AIComposerViewFactory/makeLeadingComposerView(options:)`` default implementation
/// returns this view. Supply your own factory method to replace it.
@available(iOS 15.0, macOS 12.0, *)
public struct AddAttachmentsButton: View {
    @Injected(\.aiAppearance.colors) private var colors
    @Injected(\.aiAppearance.fonts) private var fonts
    @Injected(\.aiAppearance.images) private var images
    @Injected(\.aiAppearance.tokens.layout) private var layout

    var onTap: () -> Void
    
    public init(onTap: @escaping () -> Void) {
        self.onTap = onTap
    }
    
    public var body: some View {
        Button {
            onTap()
        } label: {
            images.composerAddAttachment
                .font(fonts.composerIcon)
                .foregroundStyle(Color(colors.composerAttachmentButtonIcon))
                .frame(width: layout.iconSizeMd, height: layout.iconSizeMd)
                .padding(layout.buttonPaddingYLg)
                .background(
                    Circle()
                        .fill(Color(colors.composerAttachmentButtonBackground))
                        .elevation(light: layout.lightElevation1, dark: layout.darkElevation1)
                )
                .overlay(Circle().strokeBorder(Color(colors.composerBorder)))
                .contentShape(Circle())
        }
        .accessibilityLabel(L10n.Composer.addAttachments)
    }
}
