#!/usr/bin/env bash
# TESTS FOR validate-changes.sh: BUILD A FIXTURE GIT REPOSITORY, CHANGE FILES IN IT AND ASSERT WHAT THE STOP HOOK REPORTS.
# Usage: validate-changes.test.sh [testFunctionName...]   (no arguments runs every test*)

set -o errexit  # ABORT ON NON-ZERO EXIT STATUS
set -o nounset  # TREAT UNSET VARIABLES AS AN ERROR AND EXIT
set -o pipefail # DON'T HIDE ERRORS WITHIN PIPES

HOOKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly HOOKS_DIR
readonly SCRIPT="${HOOKS_DIR}/validate-changes.sh"

# shellcheck source-path=SCRIPTDIR source=lib/test-language.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/test-language.sh"

readonly AGENT_FILE=".claude/agents/demo-agent.md"
readonly VALID_AGENT="---"$'\n'"name: demo-agent"$'\n'"description: Use when the demo skill needs a check"$'\n'"model: sonnet"$'\n'"tools: Read"$'\n'"---"$'\n'"# Demo"
readonly INVALID_AGENT="# No frontmatter"
readonly AGENT_VIOLATION="frontmatter is missing or is not a YAML mapping"
readonly SCRIPT_FILE=".claude/skills/demo/scripts/tool.sh"
readonly INVALID_SCRIPT="#!/usr/bin/env bash"
readonly SCRIPT_VIOLATION="it has no tests: add tests/tool.test.sh"
readonly SKILL_FOLDER=".claude/skills/demo"
readonly SKILL_VIOLATION="SKILL.md must start with a '---' line"

repository=""

# --- fixture language (givenRepository* sets repository; the others change it) ---

givenRepositoryWithoutCommit() {
  repository="${fixturesDir}/${1}"
  mkdir -p "${repository}"
  git -C "${repository}" init --quiet
}

givenRepository() {
  givenRepositoryWithoutCommit "${1}"
  givenFile "notes.txt" "notes"
  givenEverythingCommitted
}

givenFile() {
  addFile "${repository}/${1}" "${2}"
}

givenEverythingCommitted() {
  git -C "${repository}" add --all
  git -C "${repository}" -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false commit --quiet --message "state"
}

whenClaudeStops() {
  local isStopAfterBlock="${1:-false}" workingDir="${2:-${repository}}" hookInput
  hookInput="$(jq -n --argjson active "${isStopAfterBlock}" '{stop_hook_active: $active}')"
  exitStatus=0
  stdoutText=""
  stderrText="$(CLAUDE_PROJECT_DIR="${workingDir}" "${SCRIPT}" 2>&1 > /dev/null <<< "${hookInput}")" || exitStatus=$?
}

thenReportsOnce() {
  local message="${1}" count
  count="$(grep -c -- "${message}" <<< "${stderrText}")" || true
  if (( exitStatus == EXIT_BLOCK && count == 1 )); then
    pass
  else
    fail "exit ${EXIT_BLOCK} with \"${message}\" once (found ${count} times)"
  fi
}

# --- which files it validates ---

testAllowsRepositoryWithoutChanges() {
  givenRepository "clean"
  whenClaudeStops
  thenAllowed
}

testAllowsValidChanges() {
  givenRepository "validChange"
  givenFile "${AGENT_FILE}" "${VALID_AGENT}"
  whenClaudeStops
  thenAllowed
}

testBlocksInvalidUntrackedFile() {
  givenRepository "untracked"
  givenFile "${AGENT_FILE}" "${INVALID_AGENT}"
  whenClaudeStops
  thenBlocked "${AGENT_VIOLATION}"
}

testBlocksInvalidChangeToCommittedFile() {
  givenRepository "modified"
  givenFile "${AGENT_FILE}" "${VALID_AGENT}"
  givenEverythingCommitted
  givenFile "${AGENT_FILE}" "${INVALID_AGENT}"
  whenClaudeStops
  thenBlocked "${AGENT_VIOLATION}"
}

testBlocksInvalidStagedFile() {
  givenRepository "staged"
  givenFile "${AGENT_FILE}" "${INVALID_AGENT}"
  git -C "${repository}" add --all
  whenClaudeStops
  thenBlocked "${AGENT_VIOLATION}"
}

testIgnoresInvalidFileThatDidNotChange() {
  givenRepository "unchanged"
  givenFile "${AGENT_FILE}" "${INVALID_AGENT}"
  givenEverythingCommitted
  givenFile "notes.txt" "more notes"
  whenClaudeStops
  thenAllowed
}

testIgnoresDeletedFile() {
  givenRepository "deleted"
  givenFile "${AGENT_FILE}" "${VALID_AGENT}"
  givenEverythingCommitted
  rm "${repository}/${AGENT_FILE}"
  whenClaudeStops
  thenAllowed
}

testIgnoresFilesGitIgnores() {
  givenRepository "ignored"
  givenFile ".gitignore" ".claude/agents/"
  givenFile "${AGENT_FILE}" "${INVALID_AGENT}"
  whenClaudeStops
  thenAllowed
}

testValidatesEveryFileBeforeTheFirstCommit() {
  givenRepositoryWithoutCommit "noCommit"
  givenFile "${AGENT_FILE}" "${INVALID_AGENT}"
  git -C "${repository}" add --all
  whenClaudeStops
  thenBlocked "${AGENT_VIOLATION}"
}

testValidatesFromFolderInsideRepository() {
  givenRepository "subfolder"
  givenFile "project/${AGENT_FILE}" "${INVALID_AGENT}"
  whenClaudeStops false "${repository}/project"
  thenBlocked "${AGENT_VIOLATION}"
}

# --- reporting ---

testReportsViolationsOfEveryValidator() {
  givenRepository "severalValidators"
  givenFile "${AGENT_FILE}" "${INVALID_AGENT}"
  givenFile "${SCRIPT_FILE}" "${INVALID_SCRIPT}"
  whenClaudeStops
  thenBlocked "${AGENT_VIOLATION}" "${SCRIPT_VIOLATION}"
}

testReportsSkillOnceForSeveralChangedFiles() {
  givenRepository "sameSkill"
  givenFile "${SKILL_FOLDER}/SKILL.md" "# No frontmatter"
  givenFile "${SKILL_FOLDER}/references/one.md" "one"
  givenFile "${SKILL_FOLDER}/references/two.md" "two"
  whenClaudeStops
  thenReportsOnce "${SKILL_VIOLATION}"
}

# --- when it stays out of the way ---

testLetsClaudeStopAfterItBlockedOnce() {
  givenRepository "secondStop"
  givenFile "${AGENT_FILE}" "${INVALID_AGENT}"
  whenClaudeStops true
  thenAllowed
}

testAllowsFolderOutsideGit() {
  repository="${fixturesDir}/noGit"
  givenFile "${AGENT_FILE}" "${INVALID_AGENT}"
  GIT_CEILING_DIRECTORIES="${fixturesDir}" whenClaudeStops
  thenAllowed
}

testShowsHelp() {
  whenCliRunsWith --help
  thenOutputs "${EXIT_ALLOW}" "Usage:"
}

testRejectsOperands() {
  whenCliRunsWith something
  thenExits "${EXIT_USAGE}"
}

runTests "$@"
