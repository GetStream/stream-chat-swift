---
name: development
description: >-
  Implement or fix behavior in Stream Chat Swift (StreamChat, StreamChatUI, StreamChatCommonUI).
  Use for code changes, Core Data model or migration changes, UIKit components, OpenAPI or Sourcery regeneration.
---

# Development

1. Apply the rules in [AGENTS.md](../../AGENTS.md). They take precedence over this skill. Older code does not always follow them, so do not copy a neighbour that breaks one. The common case is doc comments: internal, private and test declarations get no `///`, even where the declarations next to them have it. Use a `//` line only for a non-obvious constraint.
2. Before adding a type or a method to an existing layer (updater, repository, controller, state-layer object, DTO, error), read [patterns](references/patterns.md) and follow the pattern for that layer.
3. Open the reference for the area the change touches:

   | The change touches | Read |
   | --- | --- |
   | `Sources/StreamChat/Database/`, the Core Data model | [coredata](references/coredata.md) |
   | `Sources/StreamChatUI/`, `Sources/StreamChatCommonUI/` | [uikit](references/uikit.md) |
   | `Sources/StreamChat/Generated/OpenAPI/`, `Scripts/openapi*`, or a type, value or property that comes from the API | [openapi](references/openapi.md) |

4. Never edit generated or vendored code by hand. See "Generated code" and "Dependencies" in AGENTS.md. Change the generator's inputs and regenerate.
5. Verify the change with the [test](../test/SKILL.md) skill before reporting it as done.

## Rule labels

The references label each rule:

- `required`: breaking it fails the build or CI, breaks users, or breaks something the layer's current code relies on.
- `convention`: the team's choice. Follow it unless the task says otherwise.
- `pitfall`: a mistake that has cost time before.
