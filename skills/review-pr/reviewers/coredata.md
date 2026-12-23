# Core Data

Scope: changes under `Sources/StreamChat/Database/` and to the `.xcdatamodeld`. Rules come from [coredata](../../development/references/coredata.md) and AGENTS.md "Database conventions".

- `required` `@NSManaged` date properties in DTOs are `DBDate`.
- `required` A model edit stays lightweight-migratable. The SDK ships one model version, and a store that cannot be loaded is deleted and recreated. Flag renamed or retyped attributes, new non-optional attributes without a default, and changed relationships.
- `pitfall` A new or changed fetch index with no other model edit on the entity needs a `versionHashModifier`, or existing stores never get the index.
- `convention` A write that produces a value uses `write(converting:)`, not a captured `nonisolated(unsafe) var`.
- `pitfall` `removeAllData` must keep merging the deleted object IDs into the contexts. Observers clear their state from that merge.
- `required` `saveX(payload:)` and `asModel()` follow [patterns](../../development/references/patterns.md), "Payload, DTO and model".
- `required` New and changed tests read the database with `readSynchronously`, not `viewContext`.
- `pitfall` Dates read back from the database are compared with `XCTAssertNearlySameDate`.
