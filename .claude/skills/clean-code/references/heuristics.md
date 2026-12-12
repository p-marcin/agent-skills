# Smells and Heuristics Catalog

Use this catalog for code reviews, deliberate smell hunts, and concurrent code. Each entry gives the smell and the fix, with a code that review findings can cite.

The Ground rules in SKILL.md override these entries: precedence, scope, and no speculative abstraction. Cite codes as prompts, not verdicts.

## Comments

- **C1 Inappropriate information:** Keep change history, authors, and dates in version control or the issue tracker, not in comments. Keep useful links that explain why, such as `// workaround for upstream issue #123`.
- **C2 Obsolete comment:** Update or delete comments that no longer match the code.
- **C3 Redundant comment:** Delete comments that repeat the code or signature.
- **C4 Poorly written comment:** Make comments brief, precise, and grammatical.
- **C5 Commented-out code:** Delete it. Version control remembers it.

## Functions

- **F1 Too many arguments:** Use zero to two arguments, and three rarely. Use more than three only with strong justification. Introduce a parameter object.
- **F2 Output arguments:** Return values or a record instead, or change the state of the function's own object. Idiomatic out-parameters, such as a status code plus out-pointer, are fine.
- **F3 Flag arguments:** Split the function by the boolean's meaning. See also G15.
- **F4 Dead function:** Delete functions that nothing calls.

## General

- **G1 Multiple languages in one file:** Minimize mixing languages, such as markup, SQL, or scripts, inside a source file.
- **G2 Obvious behavior unimplemented:** Implement what a reader would expect from the name, and follow the principle of least surprise.
- **G3 Incorrect boundary behavior:** Find and handle every boundary and corner case. Do not trust intuition. Test them as described in T5.
- **G4 Overridden safeties:** Do not silence warnings, disable checks, or skip failing tests.
- **G5 Duplication:** Extract repeated knowledge into one place, such as a function, type, or module. Use template method or strategy only when such variants already exist and change together. For repeated switches, see G23.
- **G6 Wrong abstraction level:** Keep high-level concepts in base types or abstractions and details in implementations. Do not mix the levels.
- **G7 Base depends on derivative:** Make base types ignorant of their derived types.
- **G8 Too much information:** Keep interfaces small. Hide data, utilities, constants, and temporaries. Minimize coupling.
- **G9 Dead code:** Delete unreachable branches, unused variables, and handlers for errors that cannot occur. See also G12.
- **G10 Vertical separation:** Declare variables near their use. Define private helpers just below their first caller, where the language allows.
- **G11 Inconsistency:** Do similar things the same way: names, signatures, and patterns.
- **G12 Clutter:** Remove empty constructors and meaningless comments. For unused code, see G9.
- **G13 Artificial coupling:** Do not put general-purpose things, such as enums, constants, or utilities, inside unrelated specific modules.
- **G14 Feature envy:** Move a function that mostly manipulates another type's data to that type or its module.
- **G15 Selector arguments:** Replace enum or int arguments that select behavior with separate functions. Booleans are covered by F3.
- **G16 Obscured intent:** Expand dense expressions, cryptic names, and magic values into readable code.
- **G17 Misplaced responsibility:** Put code where a reader would look for it.
- **G18 Inappropriate static:** Prefer overridable or injectable behavior, such as instance methods, over hard-wired static functions when polymorphic variation already exists or a test seam needs it.
- **G19 No explanatory variables:** Break complex calculations into named intermediate values.
- **G20 Misleading function name:** Rename until the call site makes the behavior obvious.
- **G21 Algorithm not understood:** Before finishing, understand why the code works, not just that tests pass. Then refactor to make that clear.
- **G22 Logical dependency:** When a module relies on another module's assumptions, ask that module explicitly instead of assuming.
- **G23 If/switch on type:** Act only when the same switch recurs. Then use the language idiom: an exhaustive match on a sum type, or polymorphism in object-oriented code with the one remaining switch in a factory.
- **G24 Nonstandard conventions:** Follow the team or project standard for style, naming, and layout.
- **G25 Magic numbers:** Replace unexplained literals with named constants. Self-evident values, such as `0`, `1`, or well-known formulas, may stay.
- **G26 Imprecision:** Do not guess. Handle concurrency, currency rounding, nulls, and "only one result" assumptions explicitly.
- **G27 Structure over convention:** Enforce design decisions through types and structure, such as interfaces and abstract members, rather than naming conventions.
- **G28 Raw conditionals:** Extract conditions into intention-revealing predicates.
- **G29 Negative conditionals:** Prefer `isValid()` over `!isInvalid()`.
- **G30 Function does several things:** Split it into one-thing functions.
- **G31 Hidden temporal coupling:** Make required call order explicit by chaining outputs into inputs.
- **G32 Arbitrary structure:** Give code structure a clear reason, and make that reason visible.
- **G33 Scattered boundary conditions:** Compute `+1` and `-1` adjustments once in a named variable.
- **G34 Mixed abstraction levels:** Keep statements in a function one level below the function's name.
- **G35 Buried configuration:** Lift defaults and config constants to high-level modules, and pass them down.
- **G36 Transitive navigation:** Avoid chains like `a.b().c().d()` that reach into objects' internals; collaborators should offer what callers need directly (Law of Demeter). Navigating plain data structures and using fluent pipelines or builders is fine.

## Language idioms

- **J1 Long import lists:** Keep dependency or import lists manageable, following the language's conventions.
- **J2 Inherited constants:** Do not inherit from a type just to reach its constants. Import or reference them explicitly.
- **J3 Constants vs. enums:** Prefer enums or sum types over integer or string constants. Attach behavior to them when useful.

## Names

- **N1 Undescriptive names:** Choose names that describe; revisit them as meaning evolves.
- **N2 Wrong abstraction level:** Name by role or intent, not implementation, such as `connect` instead of `dialPhoneNumber`.
- **N3 Nonstandard nomenclature:** Use pattern names and the project's ubiquitous domain language.
- **N4 Ambiguous names:** Choose names that leave no doubt about behavior, such as `renameAndAddPrefix` instead of `rename`.
- **N5 Short names in long scopes:** Lengthen names as scope grows.
- **N6 Encodings:** Drop type and scope prefixes.
- **N7 Hidden side effects:** Say every effect, such as `createOrReturnCache`.

## Tests

- **T1 Insufficient tests:** Test everything that could break.
- **T2 No coverage tool:** Use coverage to find untested code paths.
- **T3 Skipped trivial tests:** Write trivial tests too. They document behavior. Keep them cheap, and prefer testing behavior.
- **T4 Ignored test:** Treat an ignored or disabled test as an open question about requirements. Record why.
- **T5 Untested boundaries:** Test boundary conditions explicitly. See also G3.
- **T6 Bugs cluster:** After finding a bug, test the defect's neighborhood thoroughly, within the task's scope.
- **T7 Failure patterns:** Order or group test cases so patterns of failure point to the cause.
- **T8 Coverage patterns:** Compare the code that passing tests do and do not execute to find why failing tests fail.
- **T9 Slow tests:** Keep tests fast, because slow tests stop being run.

## Concurrency

- **CC1 Unneeded concurrency:** Add concurrency only for a measured need: it helps only when there is wait time to overlap, and it costs overhead and design changes.
- **CC2 Mixed concurrency code:** Keep concurrency code separate from other code, because it changes for its own reasons.
- **CC3 Shared mutable data:** Limit shared mutable data. Prefer copies, immutability, and task-local or message-passing designs.
- **CC4 Large critical sections:** Keep critical sections small. Avoid calling more than one locked method on a shared object.
- **CC5 Hand-rolled primitives:** Prefer the platform's thread-safe collections, executors, and async primitives over hand-rolled ones.
- **CC6 Unknown execution models:** Know the standard models (producer-consumer, readers-writers, dining philosophers) and their failure modes: deadlock, livelock, and starvation.
- **CC7 Concurrency before logic:** Get non-concurrent logic working first: keep as much logic as possible in thread-unaware units tested outside the concurrent environment.
- **CC8 Non-pluggable threading:** Make threaded code pluggable so tests can run it with one or many threads and with fast, slow, or varied test doubles. Make thread counts configurable only where tuning is actually needed.
- **CC9 Dismissed one-off failures:** Treat spurious, one-off failures as real threading bugs. Do not dismiss them as glitches.
- **CC10 Narrow concurrency testing:** Test with more threads (or concurrent tasks) than cores and with varied interleavings; run on every target platform where practical.
- **CC11 Jiggle points as fixes:** Use jiggle points (yields or sleeps) only in test instrumentation to shake out races. Never use them as a synchronization fix or in production paths.
- **CC12 Unrepeatable concurrency tests:** Keep these tests repeatable. To reproduce a flaky failure, and to confirm a fix, run the test many times in a loop. Wait for async results on a signal, such as a synchronous call, a received message, or a latch with a timeout, never a fixed sleep.
- **CC13 Unplanned shutdown:** Plan and test clean shutdown early.
