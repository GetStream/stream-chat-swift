//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import StreamCore
import SwiftUI

/// The chat option picked for the next message, with a button that removes it.
@available(iOS 15.0, macOS 12.0, *)
struct SelectedChatOptionChip: View {
    let option: ChatOption
    let onRemove: () -> Void

    @Injected(\.aiAppearance.colors) private var colors
    @Injected(\.aiAppearance.images) private var images
    @Injected(\.aiAppearance.fonts) private var fonts
    @Injected(\.aiAppearance.tokens.layout) private var layout

    var body: some View {
        HStack {
            HStack(spacing: layout.spacingXxs) {
                Image(systemName: option.icon)
                Text(option.shortTitle)
                    .lineLimit(1)
                Button {
                    onRemove()
                } label: {
                    images.composerRemove
                }
                .buttonStyle(.plain)
            }
            .font(fonts.composerChatOption)
            .foregroundStyle(Color(colors.composerChatOptionText))
            .padding(.horizontal, layout.spacingXs)
            .padding(.vertical, layout.spacingXxs)
            .background(Capsule().fill(Color(colors.composerChatOptionBackground)))
            
            Spacer()
        }
    }
}
