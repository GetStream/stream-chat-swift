---
name: test
description: >-
  Add or change tests and verify a change in Stream Chat Swift.
  Use for writing tests, running lint and unit tests, and checking a change before handoff.
---

# Test

Tests live in the module's folder under `Tests/`, which mirrors the source tree. Mocks, spies, fixtures and helpers live in `TestTools/StreamChatTestTools/`. The rule labels (`required`, `convention`, `pitfall`) are explained in the [development](../development/SKILL.md) skill.

## Test design

- `convention` Await a completion handler with `waitFor` from StreamChatTestTools, or fulfil an expectation from the callback. Do not use `AssertAsync.willBe…` or other polling asserts in new tests, and no sleep loop over a mock's call count. Existing tests keep theirs. `AssertAsync.canBeReleased` in `tearDown` is fine.
- `required` Assert database state with `readSynchronously` and `writeSynchronously`. Do not read `viewContext` in new tests, even when the neighbouring test does.
- `pitfall` Compare a `Date` that went through Core Data with `XCTAssertNearlySameDate`.
- `convention` In a new or edited mock under `TestTools/StreamChatTestTools/Mocks`, mark stored properties `@Atomic`: call counts, captured arguments, captured completions.
- `convention` New snapshot tests use `AssertSnapshot(view)` with its default variants.
- `pitfall` The right-to-left snapshot variant sets the direction through traits only, so it does not prove that a `UIButton` image flips. To cover the flip in a test, set `semanticContentAttribute = .forceRightToLeft` on the button itself. Also check image direction in DemoApp, launched with `-AppleTextDirection YES -NSForceRightToLeftWritingDirection YES`.
- `pitfall` `UIFontMetrics` without a trait collection reads the app's text size, not the snapshot's. The large text variant therefore misses fonts that are scaled twice. Check font scaling in a simulator with a larger text size.
- `pitfall` `updateContentIfNeeded()` does nothing while a view has no superview, and a view does not retain its superview. In a test that sets `content` directly, add the view to a container and keep the container in a property.

## Mocks and spies

- `pitfall` `APIClient_Spy.test_simulateResponse` casts the stored completion to the response type the test names. When an endpoint's response type changes, a test that still names the old type gets no callback. A completion-based test then asserts on stale state, and an async test hangs until the run times out. The build still passes. After changing a response type, update every `Result<Old, Error>` and `test_mockResponseResult` for that endpoint.
- `pitfall` `APIClient_Spy` keeps the last completion until `cleanUp`. Simulating a response after an operation that makes no request calls the previous completion again, usually as a second database write. Pair every simulated response with a real request.
- `pitfall` `EndpointPath ==` in `TestTools/StreamChatTestTools/Extensions/EndpoinPath+Equatable.swift` is a hand-written switch that returns `false` for every case it does not list, so `endpoint.path == .someCase` can be false for the right endpoint. Compare `endpoint.path.value`, or whole endpoints with `AnyEndpoint`.

## JSON fixtures

Fixtures under `TestTools/StreamChatTestTools/Fixtures/JSONs/` are recorded responses.

- `required` When a fixture stops decoding, the model does not fit the payload. Change the model. Do not edit the fixture to make a test pass.
- `convention` One exception: the OpenAPI spec marks a field required and the fixture is an older recording without it. Then add the key to every object of that model in the fixture.
- `pitfall` Many fixtures have trailing commas, some use CRLF line endings and some are minified. `jq` and JSON parsers reject or rewrite them. Edit a fixture by inserting text at the right position and write the bytes back unchanged otherwise. Check `git diff --stat`: the number of inserted lines should match the number of objects edited.

## Project membership

Module folders under `Sources/` and `Tests/`, and `TestTools/StreamChatTestTools/`, are synchronized with their targets, so a new file there needs no project change. `TestTools/StreamChatTestMockServer/` and `Examples/` need one. `DemoApp/` needs one only when another target also uses the file. See "New files & target membership" in AGENTS.md.

## Running checks

- `Scripts/verify.sh fast` after every change. It lints and format-checks the changed Swift files, guards generated and vendored paths, and scans added lines for home paths and credentials.
- Every mode compares with the merge base of `origin/develop`. On a branch stacked on commits that are not on `develop` yet, pass the commit it was started from as the second argument: `Scripts/verify.sh fast <base>`.
- Before handoff, `Scripts/verify.sh plans` prints the unit-test plans CI runs for the change. No output means no plan applies. Report that as "no unit-test plan applies", not as tests passed.
- With the Xcode MCP tools, in this order:
  1. `XcodeListWorkspaces`, and use the project inside the current checkout (`git rev-parse --show-toplevel`). Open it with `XcodeOpenWorkspace` if needed. Test results from another checkout or worktree prove nothing about this change.
  2. For each printed plan: `XcodeSwitchScheme` to the plan's name, then `XcodeListRunDestinations` and `XcodeSwitchRunDestination` to the simulator in `IOS_SIMULATOR_DEVICE`, because switching the scheme can reset the destination. Then `XcodeSwitchTestPlan` and `RunAllTests`. Confirm the executed test count is above zero.
  3. `git status`. If opening the project rewrote `project.pbxproj`, tell the user.
- `pitfall` The StreamChatUI plan takes longer than 300 seconds, which is Codex's default limit for a tool call. At the limit the run is cancelled, the remaining tests never run, and the summary still shows over a thousand passes. A test that failed with "Testing was canceled" means the plan did not complete: report it as incomplete, not as passed. In Codex, set `tool_timeout_sec = 1800` under `[mcp_servers.xcode]` in `~/.codex/config.toml`, or run `Scripts/verify.sh full`. Read a cancelled run with `xcrun xcresulttool get test-results summary --path <bundle>`, where the bundle is the newest `Test-<scheme>-*.xcresult` in the checkout's DerivedData folder under `Logs/Test/`.
- Without the Xcode MCP tools: `Scripts/verify.sh full`. It runs the same plans with xcodebuild, fails a plan that ran no tests and lists the failing tests.

## Public interface check

`Scripts/verify.sh interface` compares the public interface of the working tree, uncommitted edits included, with the merge base. It ends with `interface: no changes`, a report followed by `interface: CHANGED`, `interface: FAILED` or `interface: NOT RUN` (the analyser is not installed). `fastlane validate_public_interface` checks out other branches and is CI-only.

The report compares members by position. One member added in the middle of a type shows every later member as a removed and added pair. Compare the two sets of names before calling something removed.

## Minimum verification by change type

| Change | Minimum verification |
| --- | --- |
| Core behavior | Build and the relevant unit tests |
| Database model | Migration and persistence tests |
| UIKit rendering | Relevant snapshot tests on the pinned simulator |
| Public API | `Scripts/verify.sh interface` |
| OpenAPI | Regeneration, diff inspection, relevant tests |
| Sourcery inputs | `make generate`, then the regenerated diff |
| Agent instructions and skills | Discovery, links, one representative workflow |

## Reporting

- List each check as passed, failed or not run, and quote the line that decided it: `verify fast: OK`, the executed test count, `interface: no changes`.
- Repeat every `WARN` line, including lint tool version mismatches.
- List failures that also occur without the change separately from failures the change introduced. Say whether that was confirmed, for example the same test fails on `develop` in CI, or only suspected.

## Running tests

- Use the Xcode MCP tools when they are available (`BuildProject`, `RunSomeTests`, `RunAllTests`). Otherwise use the commands below.
- `required` A run that executed 0 tests is not a pass. Report the executed test count.
- `required` Snapshot tests run and record on the simulator in `IOS_SIMULATOR_DEVICE` (`.github/workflows/smoke-checks.yml`), currently iPhone 17 Pro with iOS 26.5. Other devices and OS versions render differently. The Xcode MCP device interaction tools reject that simulator, so use an iOS 27 one to operate the demo app.
- The schemes `StreamChat`, `StreamChatTests`, `StreamChatUI` and `StreamChatCommonUI` run their unit tests through a test plan of the same module. CI uses scheme `StreamChat` with test plan `StreamChat`, and the same pairing for the two UI modules.
- E2E tests (`StreamChatUITestsAppUITests`) run in CI only. Do not run them locally.

### Commands

Query the available schemes before invoking xcodebuild.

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
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.5' \
  -configuration Debug test
```

If the device is not available, run the StreamChat tests on one of the active booted devices, like so. Do not do this for StreamChatUI, because its snapshots need the pinned simulator:

```
xcodebuild \
  -project StreamChat.xcodeproj \
  -scheme StreamChatTests \
  -destination "platform=iOS Simulator,OS=any,name=$(xcrun simctl list devices booted | grep '(Booted)' | head -1 | sed 's/ (.*)//')" \
  -configuration Debug test
```
