---
name: clean-code
description: Use when writing code, writing tests, refactoring, fixing bugs, or reviewing code for readability; applies Clean Code practices (meaningful names, small functions, SOLID, DRY, clean tests, and safe incremental refactoring) to keep code simple and maintainable
---

# Clean Code

The Ground rules always apply. Then, by task:

- **Writing code:** apply Names through Tests, run the relevant suite, then the Final check.
- **Writing tests:** follow Tests (for hard-to-test code, use the seam steps in Refactoring workflow step 1), then the Final check.
- **Refactoring:** follow the Refactoring workflow.
- **Fixing a bug:** follow the bug-fix order in Tests (and the Refactoring workflow only if the fix or its regression test needs a refactor), run the relevant suite, then the Final check.
- **Reviewing or hunting smells:** use the Final check, then [the heuristics catalog](references/heuristics.md), citing its codes in findings.

## Ground rules

- **Precedence when rules conflict:** correctness and passing tests come first, then project conventions and language idioms, then the requested scope, then simplicity (no speculative abstraction), then the other rules in this skill and its catalog.
- **Respect the project.** Follow its existing naming, formatting, architecture, error handling, test style, and linter or formatter config.
- **Stay in scope.** Change only what the task needs. List larger cleanups instead of doing them unasked.
- **Keep it simple.** Add no patterns, abstractions, layers, configuration, or extension points without a current need.
- **Use the language's idioms.** Apply each rule through the language's own constructs and standard library.
- **Stay current.** Do not introduce deprecated APIs, libraries, or language features. Use their supported replacements within the project's language and dependency versions, and do not upgrade those versions unasked.
- **Simple design, in priority order:** passes all tests, then has no duplication, then expresses intent, then uses the fewest types, modules, and functions.

## Names

- Make names reveal intent. If a name needs a comment, rename it.
- Avoid disinformation and near-duplicates, such as an `accountList` that is not a list.
- Make distinctions meaningful. Do not use noise words (`data`, `info`, `manager`) or number series (`a1`, `a2`).
- Use pronounceable, searchable names, and lengthen them as scope grows (single letters only in tiny scopes).
- Do not use type or scope prefixes.
- Give names meaningful context by grouping related variables into a well-named type or function. Do not add gratuitous context, such as an app-wide prefix on every name.
- Name types with nouns, functions with verbs, and boolean queries with `is`, `has`, `can`, or the language's predicate form, such as `valid?`. Pure functions may be named for what they return where that is idiomatic.
- Use one word per concept, such as `fetch` rather than a mix of `fetch`, `get`, and `retrieve`. Do not reuse one word for two concepts.
- Use solution-domain terms for technical code and problem-domain terms otherwise.
- Name every side effect: `ensureSessionExists`, not `checkSession`.
- Replace unexplained literals with named constants. Self-evident values, such as `0` or `1`, may stay.

## Functions

- Keep functions small: each does one thing at one level of abstraction. Order code top-down, with each caller above its callees, where the language allows.
- Extract a piece when it gets a meaningful name and the caller reads better. Stop when a new function would only restate the code or would need many parameters.
- Prefer zero to two arguments, three rarely, and more only with strong justification; group related values into a record or object.
- Split internal functions that take boolean flag or selector arguments. Idiomatic keyword options and UI component props are fine.
- Avoid output arguments: return values or a record, or change the state of the function's own object. Idiomatic out-parameters, such as a status code plus out-pointer, are fine.
- Avoid functions that both mutate state and answer a question. A command may return an error or the ID or handle it created. It must not return a success flag that callers test to learn what happened; split that into a query and a command. Keep check-and-change combined where it must be atomic, such as try-lock or insert-if-absent.
- Do not hide side effects. When call order matters, make it explicit by passing each step's result to the next.
- Treat error handling as one thing. Keep the happy path readable, and do not bury logic between handlers. Inline error checks that are idiomatic in the language are fine.
- When the same branching on a type recurs, replace it with the language's idiom: an exhaustive match on a sum type, or polymorphism in object-oriented code. Leave a one-off switch alone.
- Extract complex conditionals into well-named, positive predicates. Name intermediate results with explanatory variables.
- Declare variables close to their use, keep related code vertically close, separate distinct concepts with blank lines, and keep files small.

## Comments

- Express intent in code first. A needed comment often means a name or function is missing.
- Comment only what code cannot say: why, intent, warnings of consequences, legal headers, public API documentation, and clarification of external code you cannot change.
- Delete redundant, misleading, obsolete, and journal comments, attribution bylines (keep legal headers), and commented-out code.
- Keep comments and docs that linters or conventions require, such as doc comments on public names.

## Objects, data, and modules

- Use objects (hidden data, exposed behavior) where new types are likely. Use data structures with functions where new operations are likely. Do not add getters and setters by reflex; expose data in abstract terms, such as `percentFuelRemaining` rather than raw tank fields.
- Do not mix exposed mutable internals with behavior that relies on invariants. Plain data types, such as records or structs, are fine.
- Follow the Law of Demeter for objects, not plain data structures or fluent pipelines and builders. Avoid chains like `a.b().c().d()` that reach into internals, and tell the owner to do the work.
- Move a function to the type or module whose data it mostly uses.
- Keep business logic out of data transfer objects.
- Keep configurable values at high levels and pass them down.

## SOLID and DRY

- **SRP:** Give each type or module one reason to change. A description that needs "and", "or", "if", or "but" is a warning sign. Split a type or module when a subset of its data serves a subset of its functions.
- **OCP:** Where an extension point already exists, add new behavior through it rather than editing working code. Introduce new extension points only where variation already exists.
- **LSP:** Subtypes must be usable wherever the base type is: accept what it accepts and keep its guarantees and invariants. If a subtype must refuse or weaken a base operation, rethink the hierarchy instead of adding type checks or surprise errors.
- **ISP:** Do not force clients to depend on operations they do not use; when clients use different parts of a broad interface, split it into client-specific ones.
- **DIP:** Have policy code depend on abstractions you own. Add an interface or wrapper only for a real test seam, a second implementation, or a volatile or not-yet-built external API.
- **DRY:** Represent each piece of knowledge once. Do not merge code that only looks alike but will change for different reasons.
- Prefer composition to inheritance. Base types must not know about their derivatives.

## Error handling

- Use the language's idiomatic error mechanism, such as exceptions, `Result` types, or error values, rather than ad hoc codes.
- Give errors context: what failed and why. Define error types by how callers handle them.
- Return empty collections, not null, for empty results. For a missing single value, use the language's idiom, such as an optional type, a result type, or a special-case object.
- Do not change null-versus-empty behavior where values are serialized or form a public contract, such as JSON `null` versus `[]`.
- Do not pass null unless the API expects it.
- Do not swallow errors. Do not disable safety checks or warnings to get green.

## Boundaries and systems

- Wrap volatile or not-yet-built external APIs in small interfaces shaped for your use (define the one you wish you had), and keep vendor types out of the core.
- Pin down external behavior with learning tests.
- Separate construction from use: wire dependencies in `main`, factories, or DI, not inside business code.
- Keep cross-cutting concerns out of domain logic.

## Concurrency

Keep concurrency code separate from other code, minimize shared mutable state, and keep critical sections small. For concurrent code (threads, async tasks, processes, or actors), read the concurrency section of [the heuristics catalog](references/heuristics.md).

## Tests

- Follow the project's test framework, file placement, helpers, and idioms, such as table-driven or parameterized tests.
- Hold test code to production readability standards.
- Make tests F.I.R.S.T.: fast, independent, repeatable (no external services, real clock, unseeded randomness, or environment dependence; temporary directories and in-process servers are fine), self-validating, and timely (written with the code, not long after).
- Test behavior through the public API. Mock only boundaries, preferably ones you own.
- Test one concept per test. Structure each test as given/when/then (build-operate-check). Hide setup noise behind helpers that form a readable, domain-specific test language.
- Name tests by behavior and condition, such as `rejectsExpiredToken`.
- Cover boundary conditions, edge cases, and error paths. Test thoroughly near bugs, because bugs cluster.
- Watch each new test fail for the right reason. Prefer writing it first; if it passes from the start, briefly break the covered code to see it fail, then undo the break (one break may cover related cases). If the bug shows only under a tool or condition, such as a sanitizer, race detector, or fixed seed, run the test that way.
- **For a bug fix:** refactor first only if the fix or its regression test needs it (for a test seam, use Refactoring workflow step 1), while green; then add a failing regression test; make the smallest fix; tidy up while green. If the project has no test setup, use the no-seam fallback (last bullet of Refactoring workflow step 1).
- Tests that pin existing behavior (characterization tests) pass from the start. If one exposes a likely bug, report it rather than pinning or fixing it unasked.
- Never skip or delete a failing test to get green. Give every intentional skip a reason.
- **When doing TDD:** write the smallest failing test (not compiling counts as failing; once it compiles, see it fail on its assertion), then the least code that passes it, then refactor while green.

## Refactoring workflow

1. **Secure a safety net.** Run the relevant existing tests and note any that already fail; report unrelated failures instead of fixing them. If coverage is missing, add characterization tests that pin the behavior you are not changing.
   - If those tests are impractical, first isolate a seam with the smallest mechanical edit, such as passing a hard-wired dependency in as a parameter or wrapping it in a replaceable function. Keep public signatures intact, for example with a default value or a wrapper.
   - If no seam or test setup is practical, keep steps tiny and verify with static checks (compiler, type checker, linter), a dry run, or, for a bug, a reproduction run before and after the fix, such as a throwaway script or a local run of the program. Never trigger real side effects such as deploys, migrations, or sends. Do not add a test framework unasked. Say so in your report.
2. **Take small, behavior-preserving steps:** rename, extract, inline, move, or introduce a parameter object. Prefer the language's automated refactoring tools (IDE, language server, codemod); then search for textual references they miss, such as strings, configs, mocks, and docs.
3. **Preserve observable behavior.** Keep public signatures, persisted or serialized names (database columns, config keys, serialized fields, infrastructure resource addresses), side-effect order, logging, and error behavior unless asked to change them.
4. **Run the affected tests after each step (batch a few tool-driven steps when the build is slow), and the full relevant suite before finishing.** Before each step, keep a way to restore your own edits, such as a note of the exact edit or a copy. On failure, revert only your own last edit. Never checkout, reset, or stash files that had changes before you started.
5. **Leave touched code cleaner (Boy Scout rule).** Limit cleanup to lines already in the diff, and do not rename shared or public names.
6. **Stop when the task's goal is met.** List further ideas instead of applying them, then review against the Final check below. Keep characterization tests that read like good project tests, drop the rest, and report which you kept.

## Final check

These are prompts, not gates. Scan your change, or the code under review, for:

- Unclear names
- Long or mixed-level functions, long argument lists, and types or modules with more than one reason to change
- Flag arguments, output arguments, and hidden side effects
- Duplication, dead code, commented-out code, and redundant comments
- Magic numbers and train-wreck chains that reach into objects' internals
- Null misuse and swallowed errors
- Newly introduced deprecated APIs, libraries, or language features
- Untested boundary conditions and edge cases
- Needless abstraction, and changes beyond the task's scope
