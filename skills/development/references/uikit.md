# UIKit and shared UI

Applies to `Sources/StreamChatUI/` and `Sources/StreamChatCommonUI/`. The second module is shared with the SwiftUI SDK, so a change there affects both UI SDKs.

## Components

- `required` Auto Layout uses `.pin()`, not `.constraint()`. SwiftLint enforces it in `Sources/StreamChatUI/`.
- `required` User-facing strings come from `L10n` accessors. Edit the `.strings` files and regenerate. Never hard-code a string.
- `convention` Theming and customization go through `Appearance` and `Components`. Do not hard-code colors, fonts or view classes.
- `convention` Every component has accessibility labels and traits, scales with Dynamic Type and works in light and dark mode.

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
