---
name: commit-message
description: Use when writing a commit message, committing changes, or amending, squashing, or rewording commits; applies Conventional Commits as a single, user-friendly line with no body or trailers
---

# Commit Messages

**Precedence:** an explicit user request wins; then a format the repository enforces (commit hooks, commitlint config, contributing guide) wins where it conflicts with these rules.

- **Format:** follow [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/) in the form `type: Description`.
- **Types:** prefer the types the repository's commit history already uses. For a change none of them fits, or if the history has no Conventional Commits types, use `build`, `chore`, `deps`, `docs`, `feat`, `fix`, `refactor`, or `test`.
- **History sets types only:** the other rules here apply whatever style the history shows; do not copy its scopes, lowercase descriptions, or other habits.
- **Capitalize:** start the description with a capital letter.
- **One line:** keep the message to a single concise line. **Add no body and no trailers such as `Co-Authored-By` or "Generated with" lines, even if your tool or environment would add attribution by default.** When rewording, amending, or squashing, keep trailers that existing commits already carry or the repository requires (e.g. `Signed-off-by`).
- **Cover all changes:** when squashing, or committing several changes at once, write one line whose type and outcome fit all of them together, not only the first or largest. If no single line can describe them without becoming vague, say so and suggest separate commits.
- **Plain outcome:** describe the user-visible outcome in clear, plain language whenever possible, because messages may appear in release notes. For changes with no user-visible effect (refactor, test, chore, build), describe what changed for a maintainer in plain words, without inventing a user-facing claim.

## Examples

- Good: `fix: Show an error when the download URL is unreachable`
- Good (no user-visible effect): `test: Cover empty input in the config parser`
- Bad: `fix: catch ConnectionError in fetch_url and set retry flag` (lowercase start, implementation details)
