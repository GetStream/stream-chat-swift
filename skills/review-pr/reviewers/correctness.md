# Correctness

Scope: whether the change does what the task or PR description asks, and what it breaks. Takes precedence over [patterns](patterns.md): a defect is reported even when the code follows every pattern.

A finding here is a behavioral defect. Give the trigger, the expected behavior, the impact and the fix. No documented rule is needed.

- The change implements the described behavior, all of it.
- A change to shared code that the described behavior does not need is a finding. Ask to remove it or to move it into its own change.
- Existing invariants and callers still hold. Read the callers of every changed function at the reviewed revision.
- Failure paths: errors are propagated or handled, completions are called exactly once on every path, and partial success leaves consistent state.
- Retries and cancellation: a retried or cancelled operation does not apply its effect twice or leave a pending state behind.
- State transitions and ordering: events arriving out of order, a response arriving after logout or after the object is gone.
- Cached server state: when a decision moves to a value the SDK caches, such as capabilities, config or membership, check which responses and events refresh it and what happens while it is stale.
- Pagination: cursors and "has loaded all" flags are updated on success only, and an empty page ends the loading.
- Edge cases: empty, nil, duplicates, concurrent events for the same item.
