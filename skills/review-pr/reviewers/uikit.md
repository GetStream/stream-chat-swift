# UIKit and shared UI

Scope: changes under `Sources/StreamChatUI/` and `Sources/StreamChatCommonUI/`. Rules come from [uikit](../../development/references/uikit.md) and AGENTS.md "Accessibility & UI quality" and "Localization".

- `required` Auto Layout uses `.pin()`, not `.constraint()`.
- `required` User-facing strings use `L10n` accessors. New keys are added to the `.strings` files.
- `convention` Colors, fonts and view classes come from `Appearance` and `Components`.
- `convention` New and changed components have accessibility labels and traits, scale with Dynamic Type and work in light and dark mode.
- `convention` New snapshot tests use `AssertSnapshot` with its default variants, recorded on the CI simulator.
- `pitfall` Right-to-left layout: left and right anchors, a directional image without a flip, a fixed rotation of a flipped image, and custom drawing that does not mirror.
- `pitfall` No `UIFontMetrics` scaling of a font that comes from `preferredFont(forTextStyle:)`.
- `pitfall` No override of `UIImageView.isAnimating` that returns `true` during custom playback.
- For `StreamChatCommonUI`: appearance tokens, localization and formatters are used by both UI SDKs. Flag a change that alters behavior the SwiftUI SDK depends on, and public API changes there (see [public-api](public-api.md)).
