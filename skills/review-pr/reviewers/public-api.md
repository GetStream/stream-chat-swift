# Public API

Scope: every `public` or `open` declaration the diff adds, changes or removes. Rules labeled `required` come from AGENTS.md "Repository purpose", "Public API design" and "Code documentation". The `convention` items are review practice for new code, and older files differ.

- `required` No source-breaking change without a deprecation: removed or renamed declarations, changed signatures, changed optionality, a new case on a public enum.
- `required` A set of values that can grow is a `struct` with a `rawValue` and static constants, not an `enum`.
- `convention` `public` is written on each member, not on the extension.
- `convention` Bool argument labels read without `is`: `frozen:`, not `isFrozen:`. Check whether a dedicated API already exists before adding a flag.
- `required` Public declarations have a concise doc comment. Internal, private and test code has none.
- `pitfall` The public interface check does not see computed properties declared in extensions. A member moved from a type body into an extension is reported as removed. Confirm with a build of a module that uses it.
- A new key in `Localizable.strings` adds a public `L10n` accessor, so the interface check reports a change in `L10n`. That is expected. A renamed or removed key is source-breaking.
- `convention` A client-facing change gets a CHANGELOG entry after the PR exists, because the entry links the PR. Do not flag a missing entry before that.
- Deployment targets in `Package.swift` are not lowered, and no third-party dependency is added, without an explicit decision.
