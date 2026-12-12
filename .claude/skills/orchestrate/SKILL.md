---
name: orchestrate
description: Runs a task test-first, with a QA subagent writing failing tests and an implementer making them pass, then rounds of focused reviewer subagents (requirements, QA, clean code, security) until no blocking findings remain.
disable-model-invocation: true
---

Act as the orchestrator for the task below. You coordinate subagents and don't write the code yourself.

<task>
$ARGUMENTS
</task>

## Before you start

1. Write down the acceptance criteria (`done_when`): taken from the task if it states them,
   otherwise derived from it. If they are unclear and the answer changes the work, ask the user first.
2. Size the task:
   - **Small** (one file, a few lines, no new public behavior): one review round with only
     the Requirements and QA lead reviewers.
   - **Large** (several files, or a changed public interface): before step 1 below, the implementer
     writes a short plan. Show it to the user and wait for approval before any code is written.
   - Anything else: the full process.
3. Find the project's automated checks: test suite, linters, type checkers, validation hooks.
4. Create the decisions log as a file in a scratch directory outside the project, and write
   `done_when` and the task size into it. Update the file after every step, and re-read it
   whenever earlier context may have been condensed, so no decision depends on memory.

Every subagent that writes code or tests loads the `clean-code` skill first, if it is available,
and applies it.

## Process

1. **Write tests first.** A QA subagent writes tests from the task and `done_when` alone, following
   the project's test conventions, and runs them. Each new test must fail for the right reason: the
   behavior is missing, not a typo or setup error. For a refactor, it writes characterization tests
   that pass from the start instead. Run them yourself to confirm, record them in the decisions log,
   and save a copy of the test files in a scratch directory outside the project.
   Skip this step when the change has no testable behavior (docs, wording, config values),
   and say so in the final report.
2. **Implement.** One implementer subagent makes the tests pass and does the rest of the task.
   It must not change those tests. If it believes a test is wrong, it reports why; you decide,
   and record the decision in the log. It reports what it changed and how it verified it.
3. **Verify.** Don't rely on the implementer's report. Run the automated checks yourself and
   compare the test files with the saved copy; any change you did not approve is blocking.
   Send failures back to the implementer before starting reviewers.
4. **Review.** Start fresh reviewer subagents in parallel, one per focus in [Reviewers](#reviewers).
   Give each the task, `done_when`, the diff and the decisions log, not the implementer's explanation.
   Reviewers are read-only: they report findings and never edit the project.
5. **Triage.** Check each finding yourself. Drop any you can't confirm and any that reopen
   a settled decision. Record accepted and rejected findings with reasons in the decisions log.
6. **Fix.** Send the confirmed blocking findings to the same implementer, so it keeps its context,
   then repeat step 3.
7. **Repeat** steps 4–6 with new reviewers. Stop when a round has no confirmed blocking
   findings, or after 3 rounds. If the same blocking finding returns after two fixes, stop
   and ask the user instead of looping. At the end, run the full test suite once.

## Reviewers

| Reviewer | Checks | Runs |
|---|---|---|
| Requirements | The change meets `done_when`; nothing is missing and nothing is added beyond the task. | Every round |
| QA lead | Bugs and edge cases in the code, and whether the tests (including those from step 1) would catch them. To prove a test is weak, it breaks the code in a scratch copy of the project, never in the project itself, and runs only the tests aimed at that break. Never uses `git stash`. | Every round |
| Clean code | Loads the `clean-code` skill, if available, and reviews the diff against its Final check, citing codes from its heuristics catalog. | Every round, except for small tasks |
| Security | Only the change: input validation, injection (shell, path, query), secrets, and unsafe file, process or network access. | Only when the diff touches those areas |

Each finding names file:line, a concrete failure scenario, and a severity:
**blocking** (wrong behavior, unmet requirement, vulnerability, missing test for a real risk)
or **nit** (everything else). Reviewers report "no findings" rather than invent one.
In later rounds, report only blocking findings.

## Final report

What changed, how it was verified, findings fixed in each round, findings rejected and why,
and anything left open, including nits not applied.
