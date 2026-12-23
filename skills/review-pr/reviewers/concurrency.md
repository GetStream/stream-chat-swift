# Concurrency

Scope: Swift 6 strict concurrency in the changed code. Rules come from AGENTS.md "Concurrency model" and [patterns](../../development/references/patterns.md).

- `required` Types that cross isolation boundaries are `Sendable`. `@unchecked Sendable` needs real synchronization behind it: for each mutable property the diff adds, name the lock, queue, `@Atomic` or actor that protects it. Do not flag existing properties.
- `required` UI-bound types and callbacks are `@MainActor`.
- `required` `nonisolated(unsafe)` does not hide a data race.
- `required` An `async` function throws and returns its value. It never returns `Result`.
- `convention` A completion API is bridged with `withCheckedThrowingContinuation` and `continuation.resume(with:)`. The continuation is resumed exactly once on every path.
- `convention` A plain `Task { }` calls SDK async methods. `@concurrent` is for real synchronous work before the first `await`.
- `required` In controllers, long-lived closures use `[weak self]`.
- `convention` In controllers, a one-shot completion that only forwards a result captures `self` strongly.
