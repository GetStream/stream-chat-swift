---
name: test
description: >-
  Add or change tests and verify a change in Stream Chat Swift.
  Use for writing tests, running lint and unit tests, and checking a change before handoff.
---

# Test

Tests live in the module's folder under `Tests/`, which mirrors the source tree. Mocks, spies, fixtures and helpers live in `TestTools/StreamChatTestTools/`. The rule labels (`required`, `convention`, `pitfall`) are explained in the [development](../development/SKILL.md) skill.

## Test design

- `convention` Do not use `AssertAsync.willBe…` or other polling asserts in new tests, and no sleep loop over a mock's call count. Existing tests keep theirs. `AssertAsync.canBeReleased` in `tearDown` is fine.
- `pitfall` A `Date` that went through Core Data loses precision below a microsecond. Compare it with `XCTAssertNearlySameDate`, never `XCTAssertEqual`. The failure depends on the value, so it looks like a random flake.
- `convention` In a new or edited mock under `TestTools/StreamChatTestTools/Mocks`, mark stored properties `@Atomic`: call counts, captured arguments, captured completions.
- `convention` New snapshot tests use `AssertSnapshot(view)` with its default variants: light and dark mode, right-to-left layout and a large text size. Do not narrow them with `variants:`, even when a neighbouring test does.
- `convention` Do not add a test that repeats an existing one, or that covers logic-free code or a mock. Asserting the request that an updater or repository sends is a valid test.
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

## Running checks

- Run the tests of the types you changed (`RunSomeTests`, or `-only-testing:` on the command line). Run a whole test plan when the change touches the database model, a shared helper or code used across the module. CI runs everything, and E2E tests run only there.
- Lint and format the changed Swift files. The commands are in AGENTS.md, and lefthook runs both tools on commit.
- `required` A run that executed 0 tests is not a pass, and a run that was cancelled or timed out is incomplete. Report the executed test count.
- `pitfall` The StreamChat tests are split over two plans of the `StreamChat` scheme. `StreamChatFlakyTests` holds the tests that the `StreamChat` plan skips, including tests of `MessageSender`, `AttachmentQueueUploader` and `removeAllData`. When a test does not show up in the results, run it with the other plan.
- With the Xcode MCP tools, use the project inside the current checkout, because results from another worktree prove nothing about this change. Check the run destination after switching the scheme, which can reset it. Snapshot tests need the simulator named in AGENTS.md. Opening the project can rewrite `project.pbxproj`. Tell the user when `git status` shows that.
- CI posts the public interface report on the PR. It does not see computed properties declared in extensions. It compares members by position, so one member added in the middle of a type shows the later ones as removed and added.

## Commands

Use these when the Xcode MCP tools are not available. Take the device and the OS version from `IOS_SIMULATOR_DEVICE` in `.github/workflows/smoke-checks.yml`. Core tests also run on any other booted simulator.

Build:

```
xcodebuild \
  -project StreamChat.xcodeproj \
  -scheme StreamChat \
  -destination 'platform=iOS Simulator,name=<device>,OS=<version>' \
  -configuration Debug build
```

Run one test class. For the UI modules, use `StreamChatUI` or `StreamChatCommonUI` as the scheme and the test plan:

```
xcodebuild \
  -project StreamChat.xcodeproj \
  -scheme StreamChat \
  -testPlan StreamChat \
  -destination 'platform=iOS Simulator,name=<device>,OS=<version>' \
  -only-testing:StreamChatTests/<TestClass> test
```
