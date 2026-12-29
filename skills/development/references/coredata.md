# Core Data

Applies to `Sources/StreamChat/Database/` and to code that reads or writes through `DatabaseContainer`.

## Writing and reading

- `convention` New code uses the `async throws` variants of `write` and `read`. The completion variants remain for existing callers.
- `pitfall` `removeAllData` deletes with batch requests and then merges the deleted object IDs into the contexts. Database observers clear their state from that merge. A change that skips the merge leaves stale items on screen after logout.

## Model changes

- `required` The SDK ships one model version, `StreamChatModel.xcdatamodel`. A model edit must stay lightweight-migratable. When the store cannot be loaded, `DatabaseContainer` deletes and recreates it, and the user's local data is lost.
- `pitfall` Adding or changing a fetch index does not change the entity's version hash. An existing store then opens as compatible and never gets the index. If the release has no other model edit on that entity, set a `versionHashModifier` on it so the store migrates and builds the index.
- `pitfall` Missing indexes are built while the persistent store loads, on the thread that creates `ChatClient`.
