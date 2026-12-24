#!/usr/bin/env bash
# TESTS FOR forbid-commit.sh: SEND BASH COMMANDS AS HOOK INPUT AND ASSERT WHICH ONES THE HOOK BLOCKS.
# Usage: forbid-commit.test.sh [testFunctionName...]   (no arguments runs every test*)

set -o errexit  # ABORT ON NON-ZERO EXIT STATUS
set -o nounset  # TREAT UNSET VARIABLES AS AN ERROR AND EXIT
set -o pipefail # DON'T HIDE ERRORS WITHIN PIPES

HOOKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly HOOKS_DIR
readonly SCRIPT="${HOOKS_DIR}/forbid-commit.sh"

# shellcheck source-path=SCRIPTDIR source=lib/test-language.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/test-language.sh"

readonly BLOCK_MESSAGE="never commit or push in this repository"

# The project the hook guards and a second repository beside it, both inside fixturesDir.
project() {
  printf '%s/project\n' "${fixturesDir}"
}

otherRepository() {
  printf '%s/other\n' "${fixturesDir}"
}

whenBashRuns() {
  local command="${1}" workingDir="${2:-}" projectDir otherDir hookInput
  projectDir="$(project)"
  otherDir="$(otherRepository)"
  mkdir -p "${projectDir}/src" "${otherDir}"
  hookInput="$(jq -n --arg command "${command}" --arg cwd "${workingDir:-${projectDir}}" '{tool_input: {command: $command}, cwd: $cwd}')"
  exitStatus=0
  stdoutText=""
  stderrText="$(CLAUDE_PROJECT_DIR="${projectDir}" "${SCRIPT}" 2>&1 > /dev/null <<< "${hookInput}")" || exitStatus=$?
}

thenBlocksEach() {
  local command
  for command in "$@"; do
    caseLabel="${command}"
    whenBashRuns "${command}"
    thenBlocked "${BLOCK_MESSAGE}"
  done
}

thenAllowsEach() {
  local command
  for command in "$@"; do
    caseLabel="${command}"
    whenBashRuns "${command}"
    thenAllowed
  done
}

testBlocksCommitAndPush() {
  thenBlocksEach "git commit -m 'fix: x'" "git push" "git push origin main" "git commit"
}

testBlocksCallWithGitOptions() {
  thenBlocksEach "git -c user.name=dev commit -m x" "git --no-pager commit" "git -c a=b -c c=d push"
}

testBlocksCallInsideLongerCommand() {
  thenBlocksEach "git add -A && git commit -m x" "ls; git push" "(git commit -m x)" 'bash -c "git commit -m x"'
}

testBlocksCallAimedAtTheProject() {
  local projectDir otherDir
  projectDir="$(project)"
  otherDir="$(otherRepository)"
  thenBlocksEach "git -C ${otherDir} -C ${projectDir} commit -m x" \
    "git -C ${projectDir} commit -m x" "git -C \"${projectDir}/src\" push" "git -C . commit" "git -C src commit"
}

testBlocksCallFromFolderInsideProject() {
  local projectDir
  projectDir="$(project)"
  whenBashRuns "git commit -m x" "${projectDir}/src"
  thenBlocked "${BLOCK_MESSAGE}"
}

testNamesTheBlockedCall() {
  whenBashRuns "git add -A && git commit -m x"
  thenBlocked "Blocked \"git commit\""
}

testAllowsOtherGitCommands() {
  thenAllowsEach "git status" "git commit-tree abc -m x" "git stash push" "git log --grep=commit" "git diff push.txt" "git show HEAD:commit"
}

testAllowsCommandsThatOnlyResembleGit() {
  thenAllowsEach "legit commit" "./git commit" "my-git push" "git-crypt push" "npm run commit" "ls"
}

testAllowsCallAimedAtAnotherRepository() {
  local otherDir
  otherDir="$(otherRepository)"
  thenAllowsEach "git -C ${otherDir} commit -m x" "git -C '${otherDir}' push" "git -C ../other commit -m x" \
    "git -C ${fixturesDir}/project -C ${otherDir} commit -m x"
}

testAllowsCallFromFolderOutsideProject() {
  local otherDir
  otherDir="$(otherRepository)"
  whenBashRuns "git commit -m x" "${otherDir}"
  thenAllowed
}

testBlocksWhenOnlyOneOfSeveralCallsIsInProject() {
  local otherDir
  otherDir="$(otherRepository)"
  whenBashRuns "git -C ${otherDir} commit -m x && git push"
  thenBlocked "Blocked \"git push\""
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
