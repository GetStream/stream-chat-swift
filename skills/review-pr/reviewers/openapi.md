# OpenAPI

Scope: changes under `Sources/StreamChat/Generated/OpenAPI/` and to `Scripts/openapi*`. Rules come from [openapi](../../development/references/openapi.md). Review generated files as output: check that each change follows from a script or JSON change, or from the spec.

- `required` No hand edits in generated output. A generated change without a matching generator change comes from the spec. It belongs only when the task needs it. Anything else is spec drift: ask to revert it. When in doubt whether a line is real generator output, regenerate and compare.
- `convention` A hand-written constant, property or model that the spec already offers: ask to regenerate instead.
- `required` Lists in `Scripts/openapi-allowed.json` and blocks of calls in the script are alphabetical, except the commented order-sensitive renames.
- `required` Every retained model is classified exactly once in the coding conformance lists.
- `required` Each `removedProperties` entry has a reason.
- `convention` Only endpoints with a production caller are allowed. A removed endpoint also loses its `EndpointPath` cases in the two hand-written switches.
- `convention` `optionalize_property` only where the API can omit the key or send `null`.
- `convention` Pagination surface stays: `prev`, `next`, `sort`.
- `convention` Public API gaps are bridged with compat wrappers in `Models/<Name>+Extensions.swift` before `rename_property` or `restore_nonoptional_property`.
- `required` A workaround for a backend spec bug carries `# Remove when fixed: CHA-XXXX`.
- `pitfall` Tests that pre-program a response for a changed endpoint use the new response type (see the [test](../../test/SKILL.md) skill, "Mocks and spies").
- `convention` No CHANGELOG entry is expected for an OpenAPI migration.
