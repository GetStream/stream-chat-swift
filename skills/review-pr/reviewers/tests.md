# Tests

Scope: tests the diff adds or changes, and whether the changed behavior is covered. Test-design rules come from the [test](../../test/SKILL.md) skill.

## Coverage and design

- New behavior and each fixed bug has a test that fails without the change.
- The test-design rules hold in new and changed tests: `waitFor` or expectations instead of polling asserts, `readSynchronously` instead of `viewContext`, `XCTAssertNearlySameDate` for stored dates, `@Atomic` mock properties, default snapshot variants.
- No fixture was edited to make a test pass.
- Every simulated API response is paired with a real request, and mocks name the endpoint's current response type.

## Duplicate and unnecessary tests

Check only tests the diff adds or changes.

1. A new test asserts behavior an existing test already covers. Search `Tests/` for the subject's tests. A controller test and a state-layer test that assert the same database outcome can protect different contracts, so flag them only when both exercise the same code path.
2. Tests that differ only in inputs: merge or parameterize.
3. Tests of logic-free code: memberwise inits, property assignment, synthesized `Codable`, generated OpenAPI models without custom coding.
4. Tests that only check a mock was called, with no outcome asserted.
5. Tests of what the compiler guarantees.
6. Tests of a mock or another test double.

Each finding names the duplicated test or the missing value and proposes delete, merge or parameterize.
