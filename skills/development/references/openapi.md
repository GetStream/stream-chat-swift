# OpenAPI code generation

`Scripts/openapi_generate.sh` regenerates `Sources/StreamChat/Generated/OpenAPI/` from the backend spec. The lists (allowed endpoints, events and models, coding conformances, removed properties) live in `Scripts/openapi-allowed.json`. The ordered pipeline steps and one-off fixes live in the script, and the transform functions live in `Scripts/openapi_generate_helpers.sh` (alphabetical).

Running it:
- Requires the `chat` backend repo checked out at `../chat` (the script runs `make openapi` and builds the generator there), plus `jq`, `swiftformat`, and `python3`.
- Run `Scripts/openapi_generate.sh` from the repo root. It deletes and rebuilds the output directory and ends by printing the endpoints the spec offers but `allowedEndpoints` prunes.
- If unrelated files change because the spec moved on, revert them with `git checkout HEAD -- <file>`.

When the API has something the generated code lacks, such as a new `ChannelCapability` value, a property or a model:
1. Regenerate. This is the default, so do not ask first, and do not add the missing piece by hand in an extension or a hand-written type.
2. Bring the backend checkout at `../chat` up to date before running the script, because the checked-in output can be far behind the spec. Check its status and branch first. When it has uncommitted changes or is not on its default branch, ask the user before touching it.
3. Keep the generated change the task needs and revert the rest (see "Scope" below).
4. Stop and ask only when the up-to-date spec still lacks it, or the backend checkout cannot be updated.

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

## Generator rules

Each rule has a label. `required`: breaking it fails the script, the build or CI. `convention`: the team's choice, follow it unless the task says otherwise. `pitfall`: a mistake that has cost time before.

### Scope

- `convention` Allow an endpoint only when production code calls it. An unused endpoint and the models only it needs are removed, together with its `EndpointPath` cases.
- `convention` Keep a migration to its own endpoints. Do not pull in a generated type that belongs to an endpoint the change does not migrate, even when it would replace a hand-written shim. Keep hand-written internal types that the migration only makes redundant, and remove them in a separate change.
- `convention` Before keeping a generated model, check whether StreamCore already has a public equivalent. If it does, drop the model from `allowedModels` and point references at the StreamCore type with `rename_generated_type`. `StreamChat` re-exports StreamCore, so no import is needed.
- `convention` For JSON key constants use the generated coding keys before writing a key enum by hand.
- `convention` OpenAPI migration changes get no CHANGELOG entry. They have no user-visible outcome.
- `pitfall` The checked-in output is a snapshot of an older spec. A fresh run also emits changes unrelated to the task: new properties, retyped properties, changed optionality. Diff the output against `HEAD` and revert every generated file the task does not target. Inside the targeted files, new properties from the spec belong in their own change, and so does generator drift such as a new conformance or a changed order. To keep one change from a regenerated file, restore the file from `HEAD` and apply only that hunk with `git apply`.

### Model shape

- `required` Generated models are internal `final class` types with `let` properties and `Sendable`. This comes from the generator options in step 1. If hand-written code needs to mutate a model or use it as a dictionary key, change the caller. Add a model to `allowedHashableModels` only when it needs `Hashable`.
- `required` String enums are generated as `final class X: RawRepresentable` with a non-failable `init(rawValue:)` and a `static let` per known value. An unknown server value is kept as is. `?? .unknown` no longer compiles and `compactMap(X.init(rawValue:))` warns, so use `map`.
- `pitfall` A failable and a non-failable `init(rawValue:)` cannot exist on one type, not even through an extension. When a generated type replaces a public struct that had `init?(rawValue:)`, the initializer becomes non-failable.
- `pitfall` A `public typealias` cannot name a type nested in an internal type. Publicize the enclosing declaration.
- `pitfall` An inline string enum becomes a top-level class named `<Model><Field>` in the model's file. `remove_property` leaves it behind. Delete it with `remove_type <File> <Type>`.
- `pitfall` A deprecated spec property is generated as a private `_x` backing plus an `@available` computed `x`. The coders use `_x` with the original wire key.

### Renames

- `convention` Keep the generator's name. Rename only to break a collision with a hand-written type (suffix `Payload`, for example `Command` → `CommandPayload`) or when renaming a response onto the hand-written name removes duplicated save and dummy code.
- `convention` Name new types by what they mean in the API, not by how the current change uses them.
- `required` `rename_generated <Old> <New>` moves the model file and rewrites references. `rename_generated_type <Old> <New>` rewrites references only. Use the second form to point at an existing SDK or StreamCore type, such as `Response` → `EmptyResponse`. `rename_generated` onto a hand-written type's name would create a second file with the same name.
- `required` Two files with the same base name cannot be in one target. When a generated model takes a public model's name, move what remains of the hand-written file to `Sources/StreamChat/Models/<Name>+Extensions.swift`.
- `convention` Collapse a request or response onto `EmptyBody` or `EmptyResponse` only when it is truly empty or never sent. Keep the factory argument and pass `EmptyBody()`. A real response that the SDK ignores keeps its model.
- `pitfall` A type kept only through `rename_generated_type` must not be listed in the coding conformance lists, or step 7 fails.

### Property fixes

- `required` Step 3 runs on the generator's names, steps 5 and 6 on the renamed names. A wrong name fails the script.
- `required` `optionalize_property <Model> <property>` makes the stored property, the init parameter and the coders optional. Use it only when the API can omit the key or send `null`. The v2 API always sends a field the spec marks required, with `[]` or `{}` for an empty collection. A fixture that lacks such a key is an old recording: add the key to the fixture (see the `test` skill for editing fixtures).
- `convention` `retype_property <Model> <property> <old> <new>` takes the bare type without `?`. Retype only publicized models whose typed value is public API. Internal payloads keep the wire type, for example `String`, and convert once at the model boundary (`Sources/StreamChat/Models/Payload+asModel/`). `UserPayload.role`, `language` and `teamsRole` are examples.
- `convention` When a generated model replaces a public model, bridge naming and optionality in `Models/<Name>+Extensions.swift` before reaching for `rename_property` or `restore_nonoptional_property`: a computed property with the old name, an inline default at the consumer (`payload.memberCount ?? 0`), or a `convenience init` with the old signature. These shims stay non-deprecated until the next major version. Say so in a comment at the top of the file.
- `required` When both are needed, the order is `retype_property`, `rename_property`, `restore_nonoptional_property`. `rename_property` keeps the wire key. `restore_nonoptional_property` is a workaround to remove in the next major version.
- `convention` Removed properties go in `removedProperties` with a short reason. Default to `Unused`. Use a specific reason only when it is clearly known.
- `convention` Never remove pagination surface: `prev`, `next` and `sort` stay on query models.
- `convention` Do not add `lossy_array_property` for a new array unless a decoding failure shows it is needed or the task asks for it.
- `pitfall` `QueryDraftsRequest.filter` has custom generated encoding. Removing it breaks the model.

### Endpoints

- `required` `custom` stays in `allowedEndpoints`. `EndpointPath.custom(String)` depends on it.
- `required` Removing an `EndpointPath` case breaks two hand-written switches: `Sources/StreamChat/APIClient/Endpoints/EndpointPath+OfflineRequest.swift` (exhaustive, alphabetical) and `TestTools/StreamChatTestTools/Extensions/EndpoinPath+Equatable.swift`. Only a test-target build catches the second.
- `pitfall` `EndpointPath` is `Codable` and not `Equatable`. Compare `.path.value` in tests.
- `pitfall` Factory parameters follow the spec's order, not the alphabet. Read the generated signature before changing callers.
- `pitfall` A single-resource response marks the wrapped object optional, so unwrap it. List responses keep their arrays non-optional.
- `pitfall` `Date` query parameters must be sent as bare RFC 3339 strings. The generator emits `CodableHelper.dateFormatter.string(from:)`. If a regenerated endpoint JSON-encodes a `Date` query parameter, fix the generator first.
- `pitfall` Never assert equality of an endpoint that carries `sort`. The JSON key order is not stable. Assert on the parsed JSON.

### Wire shapes the SDK depends on

- `pitfall` Partial message update: values under `set` use the flat shape. Custom keys sit at the top level and attachments are sent flat (`MessageUpdater.updatePartialMessage`). Send, update and draft requests use the nested `custom` shape.
- `pitfall` Reactions carry `emoji_code` under the reaction's `custom`. Custom event fields sit under the event's `custom`.
- `pitfall` Flags use the entity types `stream:user` and `stream:chat:v1:message`.
- `pitfall` An `Authorization` header on the WebSocket upgrade takes precedence over the token in the URL, so `ConnectionRepository` removes it.
- `pitfall` `UserGroup` (public, from `UserGroupResponse`) has no server-internal fields. The spec's event-only user group schema is a different model and needs a different name when events use it.

### Code that uses generated models

- `pitfall` A hand-written type whose `CodingKeys` do not match its stored properties cannot synthesize `encode(to:)`. A generated model that stores it then fails to conform to `Encodable`. Write `encode(to:)` by hand.
- `pitfall` No JSON encode or decode round trips in payload projections that run inside database writes. `ListDatabaseObserver_Sorting_Tests.test_timeToProcessMultipleChatChannels_defaultSorting_background` fails when one is added. Build `RawJSON` from the stored fields.
- `pitfall` `interface-analyser` does not record computed properties declared in extensions. A member moved from a type body into an extension is reported as removed. Confirm compatibility by building a module that uses the member.
