# UIKit and shared UI

Scope: changes under `Sources/StreamChatUI/` and `Sources/StreamChatCommonUI/`. Rules come from [uikit](../../development/references/uikit.md) and AGENTS.md "Accessibility & UI quality" and "Localization".

- `required` Auto Layout uses `.pin()`, not `.constraint()`.
- `required` User-facing strings use `L10n` accessors. New keys are added to the `.strings` files.
- `convention` Colors, fonts and view classes come from `Appearance` and `Components`.
- `convention` New and changed components scale with Dynamic Type and work in light and dark mode.
- Accessibility, for new and changed UI only. Do not flag gaps that were there before the change:
  - `required` Icon-only buttons have an `L10n` label that follows the button's action. An `accessibilityIdentifier` is not a label.
  - `required` Custom controls are accessibility elements with the matching trait and a value that follows their state.
  - `convention` Changes the user did not cause directly, such as an error replacing a loading indicator, are announced to VoiceOver.
  - `convention` State is not shown through color or an icon alone.
  - `convention` Labels and their containers have no fixed height that clips larger text.
  - `convention` Animations go through `Animate`, which respects Reduce Motion.
- `convention` New snapshot tests use `AssertSnapshot` with its default variants.
- `required` Snapshots are recorded on the CI simulator.
- `required` Right-to-left layout: leading and trailing anchors, not left and right, unless the layout must not mirror.
- `convention` A directional image is declared with `imageFlippedForRightToLeftLayoutDirection()`.
- `pitfall` Right-to-left layout: a fixed rotation of a flipped image, and custom drawing that does not mirror.
- `pitfall` No `UIFontMetrics` scaling of a font that comes from `preferredFont(forTextStyle:)`.
- `pitfall` No override of `UIImageView.isAnimating` that returns `true` during custom playback.
- For `StreamChatCommonUI`: appearance tokens, localization and formatters are used by both UI SDKs. Flag a change that alters behavior the SwiftUI SDK depends on, and public API changes there (see [public-api](public-api.md)).
