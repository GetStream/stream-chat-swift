# Core Data

Applies to `Sources/StreamChat/Database/` and to code that reads or writes through `DatabaseContainer`.

## Writing and reading

- `required` Date attributes on DTOs under `Sources/StreamChat/Database/DTOs/` are `DBDate`, not `Date` or `NSDate`. SwiftLint enforces it.
- `convention` When a write produces a value for later use, use `write(converting:)`. Do not capture a `nonisolated(unsafe) var` in a plain `write`.
- `convention` New code uses the `async throws` variants of `write` and `read`. The completion variants remain for existing callers.
- `pitfall` `removeAllData` deletes with batch requests and then merges the deleted object IDs into the contexts. Database observers clear their state from that merge. A change that skips the merge leaves stale items on screen after logout.

## Model changes

- `required` The SDK ships one model version, `StreamChatModel.xcdatamodel`. A model edit must stay lightweight-migratable. When the store cannot be loaded, `DatabaseContainer` deletes and recreates it, and the user's local data is lost.
- `pitfall` Adding or changing a fetch index does not change the entity's version hash. An existing store then opens as compatible and never gets the index. If the release has no other model edit on that entity, set a `versionHashModifier` on it so the store migrates and builds the index.
- `pitfall` Missing indexes are built while the persistent store loads, on the thread that creates `ChatClient`.

## Tests

- `required` Assert database state with `readSynchronously` and `writeSynchronously` on `DatabaseContainer`. Do not read `viewContext` in new tests, even when the neighbouring test does.
- `pitfall` A `Date` that went through Core Data loses precision below a microsecond. Compare it with `XCTAssertNearlySameDate`, never `XCTAssertEqual`. The failure depends on the value, so it looks like a random flake.
