# UIKit and shared UI

Applies to `Sources/StreamChatUI/` and `Sources/StreamChatCommonUI/`. The second module is shared with the SwiftUI SDK, so a change there affects both UI SDKs.

## Components

- `required` Auto Layout uses `.pin()`, not `.constraint()`. SwiftLint enforces it in `Sources/StreamChatUI/`.
- `required` User-facing strings come from `L10n` accessors. Edit the `.strings` files and regenerate. Never hard-code a string.
- `convention` Theming and customization go through `Appearance` and `Components`. Do not hard-code colors, fonts or view classes.
- `convention` Every component has accessibility labels and traits, scales with Dynamic Type and works in light and dark mode.

## Accessibility

These rules apply to new and changed UI. Many existing components do not follow them yet, so do not copy a neighbour that lacks a label.

- `required` An icon-only button has an `accessibilityLabel` from `L10n`. Name a key that only VoiceOver uses with `.accessibility`, such as `gallery.close.accessibility`. Update the label when the button's action changes, as `VideoPlaybackControlView` does for play and pause.
- `required` A custom control, such as a tappable view or a slider, is an accessibility element with the matching trait. Its `accessibilityValue` follows its state.
- `convention` Announce a change the user did not cause directly, such as an error that replaces a loading indicator, with `UIAccessibility.post`. `GalleryVC` has an example.
- `convention` Do not show state through color or an icon alone. Add text, a label or a value.
- `convention` Text can grow. Do not give a label or its container a fixed height.
- `convention` Animate with `Animate` from `Utils/Animation.swift`, which respects Reduce Motion.
- `pitfall` `accessibilityIdentifier` is for UI tests. VoiceOver does not read it.

## Right-to-left layout

- `required` Pin with leading and trailing anchors. Use left and right only for a layout that must not mirror.
- `convention` A directional image, such as an arrow or a chevron, is declared in `Appearance+Images.swift` with `imageFlippedForRightToLeftLayoutDirection()`.
- `pitfall` Rotating a flipped image by a fixed angle points it the wrong way. Choose the angle from `effectiveUserInterfaceLayoutDirection` and the image's `flipsForRightToLeftLayoutDirection`.
- `pitfall` In an app that runs right to left, redrawing a flipped image with `draw(in:)`, as `tinted(with:)` does, already paints the mirrored pixels. Flipping the result again points it the wrong way.
- `pitfall` Custom drawing in `draw(_:)` does not mirror by itself. Mirror the context, as `AudioVisualizationView` does.

## Dynamic Type

- `pitfall` Fonts from `preferredFont(forTextStyle:)` are already scaled. Passing one through `UIFontMetrics` scales it twice. Use `UIFontMetrics` only for fonts with a fixed size.

## Animated images

`StreamAnimatedImageView` (`Sources/StreamChatCommonUI/AnimatedImage/`) plays GIFs with its own engine.

- `pitfall` Never override `isAnimating` to return `true` during custom playback. UIKit reads it when rendering `image` and then ignores the delivered frames. Use `animatedImageData` to check for a loaded animation.
- `pitfall` Cells in a table view's reuse pool stay attached to the window while hidden, so `didMoveToWindow` does not fire. Playback must pause for a hidden view.
- `pitfall` A new `UIWindow` is hidden by default. A test that needs playback sets `window.isHidden = false`.
- `pitfall` Property-level tests and snapshot tests both pass when frames do not reach the screen. Check a rendering change in the simulator.

## Snapshot tests

- `convention` New snapshot tests call `AssertSnapshot(view)` with its default variants, which cover light and dark mode, right-to-left layout and a large Dynamic Type size. Do not narrow them with `variants:`, even when a neighbouring test does.
- `required` Record and run snapshots on the simulator CI uses. See the [test](../../test/SKILL.md) skill.
