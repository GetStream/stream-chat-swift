Guidance for AI coding agents (Copilot, Cursor, Aider, Claude, etc.) working in this repository. Human readers are welcome, but this file is written for tools.

### Repository purpose

This repo hosts Stream's iOS Chat SDK in Swift. It provides:
- A low-level client (**StreamChat**) for the Stream Chat API — models, networking, state, persistence
- A UIKit-based UI SDK (**StreamChatUI**) that provides ready-made chat screens and components
- A shared UI module (**StreamChatCommonUI**) with appearance tokens, localization, and formatters used by both UIKit and SwiftUI SDKs
- An in-app log viewer (**StreamChatLogsUI**) for demo apps and debug builds, built on `StreamLogsUI` from `stream-logs-ui-swift`

Agents should prioritize backwards compatibility, API stability, and high test coverage when changing code. Avoid doing any source-breaking changes without adding deprecations.

### Public repository

This repository is public. Every commit, and every pull request, even a closed one, can be read by anyone, and removing content once it was pushed needs GitHub Support. Never add details of Stream's private backend or internal tooling, in code, docs, scripts, agent instructions or skills:
- database names, schemas, tables and columns;
- service names, ports, topology and internal hostnames;
- names, paths and layout of private repositories, and their binaries and flags;
- internal environment variables, feature flags, test profiles and credentials;
- logs, configs or command output from those systems.

The public API, as the SDK uses it, is fine. Tooling and agent skills that need backend internals, such as running the backend locally, belong in a private repository. If a change needs such details, stop and ask instead of committing them. The few references that already exist, such as the backend checkout the OpenAPI generator uses (see "OpenAPI code generation"), stay as they are: don't add detail to them.

### Tech & toolchain

- Language: Swift 6.0 (strict concurrency enabled — `swift-tools-version:6.0`)
- Primary distribution: Swift Package Manager (SPM)
- Project file: `StreamChat.xcodeproj` (used for builds and tests; SPM manifest does not declare test targets)
- Xcode: 16.x or newer (Apple Silicon supported)
- Platforms / deployment targets: iOS 13+, macOS 11+, tvOS 15+ (StreamChat only) (see `Package.swift`; do not lower targets without approval)
- CI: GitHub Actions + Fastlane (see `.github/workflows/smoke-checks.yml`)
- Linting: SwiftLint (v0.59.1) — config in `.swiftlint.yml`
- Formatting: SwiftFormat (v0.58.2) — config in `.swiftformat`
- Code generation: SwiftGen (v6.5.1) — generates `L10n.swift` for localization strings
- Git hooks: lefthook (`lefthook.yml`) — runs SwiftLint fix + SwiftFormat on pre-commit, SwiftLint strict on pre-push
- Tool versions are pinned in `Githubfile`, each with the SHA-256 of its download, which `Scripts/bootstrap.sh` verifies. When changing a version, update its checksums too (`shasum -a 256 <file>`)

### Dependencies

- **StreamCore** from [`stream-core-swift`](https://github.com/GetStream/stream-core-swift.git) (version requirement in `Package.swift`)
- **swift-docc-plugin** (exact 1.0.0) — for documentation generation
- **StreamLogsUI** from [`stream-logs-ui-swift`](https://github.com/GetStream/stream-logs-ui-swift.git) — used only by StreamChatLogsUI
- **Vendored libraries** (do not edit directly):
  - `Sources/StreamChatUI/StreamSwiftyGif/` — vendored SwiftyGif
  - `Sources/StreamChatUI/StreamDifferenceKit/` — vendored DifferenceKit for collection diffing
  - `Sources/StreamChat/StreamStarscream/` — vendored Starscream for WebSocket
  - Update these via `make update_swiftygif version=X.Y.Z` / `make update_differencekit version=X.Y.Z`

### Project layout (high level)

```
Sources/
  StreamChat/              # Core client: API, models, networking, state, persistence
    APIClient/             # REST API layer
    Audio/                 # Audio playback/recording utilities
    Config/                # SDK configuration
    Controllers/           # Channel, message, user controllers
    Database/              # Core Data persistence (DTOs, model, migrations)
    Extensions/            # Foundation/Swift extensions
    Generated/             # Auto-generated (version) — do not edit manually
    Models/                # Domain models (Channel, Message, User, etc.)
    Query/                 # Query types for filtering/sorting
    Repositories/          # Data repositories
    StateLayer/            # State observation layer
    StreamStarscream/      # Vendored — do not edit
    Utils/                 # Utilities, common helpers
    WebSocketClient/       # WebSocket connection management
    Workers/               # Background workers (event handling, sync)
  StreamChatUI/            # UIKit components: views, view controllers
    ChatChannel/           # Channel view & sub-components
    ChatChannelList/       # Channel list view controller
    ChatMessageList/       # Message list rendering
    ChatThread/            # Thread components
    ChatThreadList/        # Thread list
    CommonViews/           # Shared/reusable UIKit views
    Composer/              # Message composer
    Gallery/               # Media gallery
    MessageActionsPopup/   # Message action menus
    Navigation/            # Navigation routers
    Resources/             # UIKit-specific resources
    Utils/                 # UIKit utilities
    VoiceRecording/        # Voice recording components
    StreamSwiftyGif/       # Vendored — do not edit
    StreamDifferenceKit/   # Vendored — do not edit
  StreamChatCommonUI/      # Shared appearance, localization, formatters
    Appearance+*/          # Color palette, design tokens, fonts, images, formatters
    Generated/             # Auto-generated (L10n.swift) — do not edit manually
    Reactions/             # Reaction types and utilities
    Resources/             # Localization files (en.lproj, etc.)
    Utils/                 # Common UI utilities
  StreamChatLogsUI/        # In-app log viewer for demo apps and debug builds

DemoApp/                   # Primary demo app (use to validate UI changes)
DemoAppPush/               # Push notification extension for the demo
DemoShare/                 # Share extension for the demo
Examples/                  # Clone apps: iMessage, Slack, Messenger, YouTube, EdgeCases
Integration/               # SPM & CocoaPods integration samples
TestTools/
  StreamChatTestTools/     # Test mocks, fakes, fixtures, assertions
  StreamChatTestMockServer/ # Mock server for E2E tests
Tests/
  StreamChatTests/         # Unit tests for StreamChat (mirrors source structure)
  StreamChatUITests/       # Snapshot & unit tests for StreamChatUI
  StreamChatCommonUITests/ # Tests for StreamChatCommonUI
StreamChatUITestsApp/      # Test harness app for E2E tests
StreamChatUITestsAppUITests/ # E2E / UI automation tests
Scripts/                   # Helper scripts (bootstrap, dependency updates)
fastlane/                  # Fastlane lanes for CI (build, test, release)
Documentation.docc         # DocC documentation catalog
```

### New files & target membership

Each module folder under `Sources/` and `Tests/` is a synchronized folder owned by its target (`Sources/StreamChat/` → StreamChat; `Tests/StreamChatTests/` → StreamChatTests). Adding, moving or deleting a file there needs no `project.pbxproj` change. Edit the project only to keep a file out of its folder's target (such as `Info.plist`) or to share a file with another target. StreamChatUITests sets `EXCLUDED_SOURCE_FILE_NAMES = *.png` so the snapshot images in `__Snapshots__` folders stay out of its test bundle.

Other folders (`DemoApp/`, `Examples/`, `TestTools/`, …) still list files per target in `project.pbxproj`: when adding a file there, add it to the same target(s) as its sibling files, or it is left out of the build.

### Local setup (SPM)

1. Open the repository in Xcode (root contains `Package.swift` and `StreamChat.xcodeproj`).
2. Resolve packages.
3. Choose an iOS Simulator (e.g., iPhone 17 Pro) and Build.

Optional: run `Scripts/bootstrap.sh` to install pinned versions of SwiftLint, SwiftFormat, and SwiftGen, and to set up lefthook git hooks.

### Demo app

The `DemoApp` target is a fully functional sample app. Prefer running it to validate UI changes. Keep demo configs free of credentials and use placeholders like `YOUR_STREAM_KEY`.

### Schemes

Available shared schemes (under `StreamChat.xcodeproj/xcshareddata/xcschemes/`):
  - `StreamChat` — builds the core framework
  - `StreamChatUI` — builds the UIKit framework
  - `StreamChatCommonUI` — builds the shared UI framework
  - `StreamChatTests` — runs core unit tests
  - `StreamChatTestToolsTests` — runs test tools tests
  - `DemoApp` — builds and runs the demo app
  - `StreamChatUITestsApp` — builds and runs the E2E test harness
  - `StreamChatUITestsAppUITests` — runs E2E / UI automation tests
  - `iMessage`, `Slack`, `Messenger`, `YouTube` — example/clone apps

Agents must query existing schemes before invoking xcodebuild.

### Build & test commands (CLI)

Prefer Xcode for day-to-day work; use CLI for CI parity & automation.

Build (Debug):

```
xcodebuild \
  -project StreamChat.xcodeproj \
  -scheme StreamChat \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -configuration Debug build
```

Run tests:

```
xcodebuild \
  -project StreamChat.xcodeproj \
  -scheme StreamChatTests \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -configuration Debug test
```

```
xcodebuild \
  -project StreamChat.xcodeproj \
  -scheme StreamChatUI \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -configuration Debug test
```

If the device is not available, use one of the active booted devices, like so:

```
xcodebuild \
  -project StreamChat.xcodeproj \
  -scheme StreamChatTests \
  -destination "platform=iOS Simulator,OS=any,name=$(xcrun simctl list devices booted | grep '(Booted)' | head -1 | sed 's/ (.*)//')" \
  -configuration Debug test
```

### Linting & formatting

SwiftLint (strict mode):

```
swiftlint lint --config .swiftlint.yml --strict
```

SwiftFormat (check only — no edits):

```
swiftformat --config .swiftformat --lint .
```

SwiftFormat (auto-fix):

```
swiftformat --config .swiftformat .
```

Respect `.swiftlint.yml` and `.swiftformat` rules. Do not broadly disable rules; scope exceptions and justify in PRs.

### CI overview

CI is driven by Fastlane (see `fastlane/Fastfile`). Key lanes:

- `test` — runs StreamChat unit tests
- `test_ui` — runs StreamChatUI snapshot/unit tests
- `test_common_ui` — runs StreamChatCommonUI tests
- `test_e2e_mock` — runs E2E tests against a mock server
- `build_demo` — builds the demo app
- `build_test_app_and_frameworks` — builds test app and SDK frameworks
- `build_imessage_clone`, `build_slack_clone`, `build_messenger_clone`, `build_youtube_clone` — builds example apps
- `spm_integration` — validates SPM integration
- `build_tvos` — builds StreamChat for the tvOS Simulator
- `run_swift_format` — runs SwiftFormat validation
- `validate_public_interface` — checks for unintended public API changes

The `smoke-checks.yml` workflow is the primary PR gate. It runs linting, formatting validation, public interface checks, unit tests, E2E tests, demo app builds, and example app builds.

### Generated code

Do not manually edit files in `Sources/StreamChat/Generated/`:
- `SystemEnvironment+Version.swift` — updated automatically during releases.
- `OpenAPI/` — produced by `Scripts/openapi_generate.sh`. Regenerate instead of editing (see below).

Do not manually edit files in `Sources/StreamChatCommonUI/Generated/`:
- `L10n.swift` — generated by SwiftGen from localization `.strings` files. Edit the `.strings` source files instead.
- `L10n_template.stencil` — the SwiftGen template for localization generation.

### OpenAPI code generation

`Scripts/openapi_generate.sh` regenerates `Sources/StreamChat/Generated/OpenAPI/` from the backend spec. The lists (allowed endpoints, events and models, coding conformances, removed properties) live in `Scripts/openapi-allowed.json`. The ordered pipeline steps and one-off fixes live in the script, and the transform functions live in `Scripts/openapi_generate_helpers.sh` (alphabetical).

Running it:
- Requires the `chat` backend repo checked out at `../chat` (the script runs `make openapi` and builds the generator there), plus `jq`, `swiftformat`, and `python3`.
- Run `Scripts/openapi_generate.sh` from the repo root. It deletes and rebuilds the output directory and ends by printing the endpoints the spec offers but `allowedEndpoints` prunes.
- If unrelated files change because the spec moved on, revert them with `git checkout HEAD -- <file>`.

Adding an endpoint:
1. Add it to `allowedEndpoints` in `Scripts/openapi-allowed.json`, but only if production code calls it. The "Unused endpoints" report lists the candidate names.
2. Add every model the endpoint reaches (the full transitive closure) to `allowedModels`, using the generator's original names. A missing model surfaces as a build failure.
3. Rename new models onto the SDK names they replace with `rename_generated` (the model file and its references) or `rename_generated_type` (references only). Point unused responses at `EmptyResponse`.
4. Classify every retained model, under its post-rename name, into exactly one of `encodableOnlyModels`, `decodableOnlyModels`, or `codableModels`. The script fails on any model that is unclassified or classified twice. Add the model to `allowedHashableModels` only if it needs `Hashable`.
5. Add any new WebSocket events to `allowedEvents`.
6. Drop properties the SDK never reads by adding them to `removedProperties`. Each entry is `{ "<property>": "<reason>" }` with a short reason: Unused, Never set by the backend, Server-side only, Video only, Feeds only, or Deprecated (name the replacement). The script fails when an entry lacks a reason.
7. To expose a model publicly, use `publicize_model` or `publicize_raw_representable`.

Rules:
- Keep every list and every block of calls alphabetical. The only exception is the commented order-sensitive renames.
- Steps before the rename step (step 4) use the generator's original names; steps after it use the renamed names.
- In `Scripts/openapi-allowed.json`, `allowedEndpoints`, `allowedEvents` and `allowedModels` use the generator's original names. The other keys use the renamed names.
- Workarounds for backend spec bugs need a CHA ticket comment, e.g. `# Remove when fixed: CHA-XXXX`.
- Verify by regenerating, building the `StreamChat` scheme, running the unit tests, and reviewing `git diff Sources/StreamChat/Generated/OpenAPI`.

### Localization

The SDK uses `defaultLocalization: "en"`. String resources live in `Sources/StreamChatCommonUI/Resources/`. After modifying `.strings` files, regenerate `L10n.swift` by running SwiftGen (or let CI handle it). Always use `L10n` accessors for user-facing strings rather than raw string literals.

### Concurrency model

The project uses Swift 6.0 strict concurrency. When adding new code:
- Use `Sendable` conformances where needed for cross-isolation transfers
- Avoid introducing data races; the compiler will enforce actor isolation
- Mark UI-bound types and controllers appropriately for `@MainActor` when necessary

### Development guidelines

Code documentation

- Write doc comments (`///`) only for `public` declarations — types, methods, and properties that are part of the SDK's public API.
- Do not add doc comments to `internal`, `private`, or test code.
- Keep doc comments concise: a one-line summary; add parameter/return docs only when they are not obvious from the signature.
- Do not add inline comments narrating what the code or a change does; comment only non-obvious constraints or reasoning.

Accessibility & UI quality

- Ensure UIKit components have accessibility labels, traits, and dynamic type support.
- Support both light/dark mode.
- Use the Appearance system (`Appearance`, `Components`) for theming and configuration.

Testing policy

- Add/extend tests in the matching module's `Tests/` folder (mirrors the source directory structure):
  - `Tests/StreamChatTests/` for core client tests
  - `Tests/StreamChatUITests/` for UIKit component tests (including snapshot tests)
  - `Tests/StreamChatCommonUITests/` for shared UI module tests
- Test infrastructure (mocks, shared helpers, fixtures) lives in `TestTools/StreamChatTestTools/`
- Use fakes/mocks from the test helpers provided by the repo when possible.
- Run and record snapshot tests on the **iPhone 17 Pro (iOS 26.5)** simulator to match CI (`IOS_SIMULATOR_DEVICE` in `.github/workflows/smoke-checks.yml`). Other devices or OS versions render differently and fail against the reference images.
- Use `waitFor` from StreamChatTestTools to await async completion handlers instead of manual `XCTestExpectation` + `waitForExpectations`.
- Assert database state with `readSynchronously` / `writeSynchronously` on `DatabaseContainer` — the same APIs the SDK uses — rather than reading directly from `viewContext`.

Database conventions

- Core Data model lives in `Sources/StreamChat/Database/StreamChatModel.xcdatamodeld`
- In database DTOs under `Sources/StreamChat/Database/DTOs/`, use `DBDate` instead of `Date`/`NSDate` for NSManaged properties (enforced by SwiftLint custom rule)
- Prefer `.pin()` over `.constraint()` in `Sources/StreamChatUI/` for Auto Layout (enforced by SwiftLint custom rule)
- When a database write needs to produce a value for later use, prefer `write(converting:)` over plain `write` with a captured `nonisolated(unsafe) var`.

Security & credentials

- Never commit API keys or customer data.
- Never commit details of Stream's private backend or internal tooling (see "Public repository").
- Example code must use obvious placeholders (e.g., `YOUR_STREAM_KEY`).
- If you add scripts, ensure they fail closed on missing env vars.

Public API design

- Model a set of values that can grow, such as kinds, roles or statuses, as a `struct` with a `rawValue` and static constants, as `AttachmentType` and `UserRole` do, rather than an `enum`: adding a case to a public enum breaks every app that switches over it. Use an `enum` only for a set that cannot grow, such as directions.

Compatibility & distribution

- Maintain compatibility with supported iOS versions listed in `Package.swift`.
- Don't introduce third-party deps without discussion.
- Validate SPM integration when changing module boundaries.

### Branching & changelog

- The default integration branch is `develop`. Feature branches are merged into `develop`.
- Name branches with a type prefix and a short kebab-case description, e.g. `add/dynamic-search-debounce`, `fix/empty-search-results`, `docs/channel-search`.
- Prefer prefixes that match the change type: `add/`, `fix/`, `docs/`, etc. Do **not** use personal name prefixes (e.g. `nuno/...`) or ticket IDs (e.g. `ios-1932`, `IOS-1932`) in branch names.
- Update `CHANGELOG.md` under the `# Upcoming` section when making client-facing changes (follow the Keep a Changelog format with the file's existing `### ✅ Added`, `### 🐞 Fixed`, `### 🔄 Changed` subsections).
- The changelog has separate subsections for **StreamChat**, **StreamChatUI**, and **StreamChatCommonUI**.
- After a release, `# Upcoming` holds only an empty `### 🔄 Changed` placeholder. When adding the first entry, remove that empty placeholder, unless the new entry belongs under `### 🔄 Changed`.
- Only update `CHANGELOG.md` **after the PR has been opened**, so the entry can include the PR link (e.g. `[#1234](https://github.com/GetStream/stream-chat-swift/pull/1234)`). Push the changelog update as a follow-up commit on the same branch.
- Keep changelog entries as short and high-level as possible. Describe the user-visible outcome in one line and do not explain implementation details, file names, or internal APIs.

### Commits

- Start commit subject lines with a capital letter.
- Do not end commit subject lines with a period.
- Keep the subject line concise (ideally under 72 characters); put additional context in the body separated by a blank line.
- Do **not** include ticket IDs or Linear issue keys in commit subjects (e.g. avoid `[IOS-1932]` prefixes). Link tickets from the PR instead.

### Pull Requests

- Use the Github CLI to create a PR and use the Linear MCP to link the relevant issue assigned to me.
- When creating a PR, the base branch should be the `develop` branch.
- Make sure that the PR respects the PR template in `.github/PULL_REQUEST_TEMPLATE.md`.
- Make sure to fill the template with atomic information, do not mention things that were done and then reverted in this same PR.
- Do not write "Made with Cursor" in the PR description.

### Review comments

When asked to reply to review comments on GitHub:

- Keep replies clear and concise: state the outcome and the fact that decides it in a sentence or two, without restating the comment.
- A reply that says a change was made must let the reviewer see it without searching a larger diff: link the commit when it holds only this fix; otherwise link the exact lines in the commit's diff as a bare URL, `https://github.com/GetStream/<repo>/commit/<full sha>#diff-<sha256 of the file path>R<start>-R<end>` (`L` instead of `R` for removed lines), or quote the changed lines. Don't mention the plain SHA as well, since GitHub turns it into a link to the whole commit.
- Commit each review fix separately, so its reply can link the whole commit.
- A no-action reply explains the reason with the facts found, and links no commit.
- To correct a posted reply, edit it with `gh api -X PATCH repos/GetStream/<repo>/pulls/comments/<id>` instead of adding another.
