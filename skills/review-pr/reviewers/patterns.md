# Design patterns

Scope: new types and methods under `Sources/`. The patterns are in [patterns](../../development/references/patterns.md).

- For each new or substantially changed type, find its layer and compare it with that layer's rules and "Follow" files.
- Report a deviation from a `required` pattern, for example state stored on an updater or on a data repository, and name the file the code should match.
- Report a deviation from a `convention` only with its concrete cost in this change.
- Two new methods that differ only in a parameter: propose one shared helper.
- Do not ask for existing code to be converted to a pattern. Files under "Do not copy" are known exceptions.
- A file outside the listed layers, such as `Utils/` or a UI module, has no pattern to compare with. Say so and move on.
- A correctness problem outranks a pattern problem (see [correctness](correctness.md)).
