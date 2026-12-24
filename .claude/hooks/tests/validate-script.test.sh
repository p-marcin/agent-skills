#!/usr/bin/env bash
# TESTS FOR validate-script.sh: BUILD FIXTURE SCRIPTS IN A TEMPORARY PROJECT AND ASSERT THE SCRIPT'S EXIT CODE AND MESSAGES.
# Usage: validate-script.test.sh [testFunctionName...]   (no arguments runs every test*)
# shellcheck disable=SC2016 # the fixture scripts' text must reach the files unexpanded

set -o errexit  # ABORT ON NON-ZERO EXIT STATUS
set -o nounset  # TREAT UNSET VARIABLES AS AN ERROR AND EXIT
set -o pipefail # DON'T HIDE ERRORS WITHIN PIPES

HOOKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly HOOKS_DIR
readonly SCRIPT="${HOOKS_DIR}/validate-script.sh"

# shellcheck source-path=SCRIPTDIR source=lib/test-language.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/test-language.sh"

readonly SHEBANG="#!/usr/bin/env bash"
readonly ERREXIT_LINE="set -o errexit  # ABORT ON NON-ZERO EXIT STATUS"
readonly NOUNSET_LINE="set -o nounset  # TREAT UNSET VARIABLES AS AN ERROR AND EXIT"
readonly PIPEFAIL_LINE="set -o pipefail # DON'T HIDE ERRORS WITHIN PIPES"
readonly STRICT_MODE="${ERREXIT_LINE}"$'\n'"${NOUNSET_LINE}"$'\n'"${PIPEFAIL_LINE}"
readonly SCRIPTS_FOLDER=".claude/skills/demo/scripts"

scriptFile=""

# --- fixture language (each given* sets scriptFile, inside the project fixturesDir) ---

givenFile() {
  scriptFile="${fixturesDir}/${1}"
  shift
  local content
  content="$(printf '%s\n' "$@")"
  addFile "${scriptFile}" "${content}"
}

givenScriptWithTests() {
  local caseName="${1}"
  shift
  addFile "${fixturesDir}/${caseName}/${SCRIPTS_FOLDER}/tests/tool.test.sh" "${SHEBANG}"
  givenFile "${caseName}/${SCRIPTS_FOLDER}/tool.sh" "$@"
}

whenHookRunsOnScript() {
  whenHookRunsOn "${scriptFile}" "${fixturesDir}/${1}"
}

# --- rules ---

testAcceptsCleanScriptWithTests() {
  givenScriptWithTests "clean" "${SHEBANG}" "${STRICT_MODE}" 'printf "%s\n" "${1}"'
  whenHookRunsOnScript "clean"
  thenAllowed
}

testRejectsStrictModeInAnotherForm() {
  givenScriptWithTests "oneLine" "${SHEBANG}" "set -o errexit -o nounset -o pipefail" 'printf "%s\n" "${1}"'
  whenHookRunsOnScript "oneLine"
  thenBlocked "exactly as written: ${ERREXIT_LINE}" "exactly as written: ${NOUNSET_LINE}" "exactly as written: ${PIPEFAIL_LINE}"
}

testRejectsStrictModeLineWithAnotherComment() {
  givenScriptWithTests "comment" "${SHEBANG}" "set -o errexit # stop" "${NOUNSET_LINE}" "${PIPEFAIL_LINE}" 'printf "%s\n" "${1}"'
  whenHookRunsOnScript "comment"
  thenBlockedOnlyBy "exactly as written: ${ERREXIT_LINE}"
}

testRejectsMissingStrictModeOption() {
  local option line
  for option in errexit nounset pipefail; do
    caseLabel="${option}"
    line="$(grep -- "-o ${option}" <<< "${STRICT_MODE}")"
    givenScriptWithTests "without-${option}" "${SHEBANG}" "${STRICT_MODE/"${line}"/}" 'printf "%s\n" "${1:-}"'
    whenHookRunsOnScript "without-${option}"
    thenBlockedOnlyBy "exactly as written: ${line}"
  done
}

testRejectsScriptWithoutTests() {
  givenFile "noTests/${SCRIPTS_FOLDER}/tool.sh" "${SHEBANG}" "${STRICT_MODE}" 'printf "%s\n" "${1}"'
  whenHookRunsOnScript "noTests"
  thenBlockedOnlyBy "it has no tests: add tests/tool.test.sh"
}

testRejectsShellcheckWarning() {
  givenScriptWithTests "warning" "${SHEBANG}" "${STRICT_MODE}" 'printf "%s\n" ${1}'
  whenHookRunsOnScript "warning"
  thenBlocked "tool.sh:5:" "SC2086"
}

testRejectsOptionalShellcheckFinding() {
  givenScriptWithTests "optional" "${SHEBANG}" "${STRICT_MODE}" 'name="${1}"' 'printf "%s\n" "$name"'
  whenHookRunsOnScript "optional"
  thenBlockedOnlyBy "SC2250"
}

testAcceptsLibraryWithoutStrictModeOrTests() {
  givenFile "library/${SCRIPTS_FOLDER}/lib/shared.sh" "${SHEBANG}" 'greet() {' '  printf "%s\n" "${1}"' '}'
  whenHookRunsOnScript "library"
  thenAllowed
}

testAcceptsTestFileWithoutTestsOfItsOwn() {
  givenFile "testFile/${SCRIPTS_FOLDER}/tests/tool.test.sh" "${SHEBANG}" "${STRICT_MODE}" 'printf "%s\n" "${1}"'
  whenHookRunsOnScript "testFile"
  thenAllowed
}

testFollowsSourcedLibrary() {
  givenFile "sourcing/${SCRIPTS_FOLDER}/lib/shared.sh" "${SHEBANG}" 'greet() {' '  printf "%s\n" "${1}"' '}'
  givenScriptWithTests "sourcing" "${SHEBANG}" "${STRICT_MODE}" \
    '# shellcheck source-path=SCRIPTDIR source=lib/shared.sh' 'source "$(dirname "${BASH_SOURCE[0]}")/lib/shared.sh"' 'greet "${1}"'
  whenHookRunsOnScript "sourcing"
  thenAllowed
}

# --- scope and modes ---

testChecksScriptsInHooksFolder() {
  givenFile "hook/.claude/hooks/guard.sh" "${SHEBANG}" "${STRICT_MODE}" 'printf "%s\n" "${1}"'
  whenHookRunsOnScript "hook"
  thenBlockedOnlyBy "it has no tests: add tests/guard.test.sh"
}

testIgnoresScriptsElsewhere() {
  givenFile "elsewhere/tools/tool.sh" "${SHEBANG}" 'echo $1'
  whenHookRunsOnScript "elsewhere"
  thenAllowed
}

testIgnoresOtherFilesInScriptsFolder() {
  givenFile "otherFile/${SCRIPTS_FOLDER}/notes.md" 'echo $1'
  whenHookRunsOnScript "otherFile"
  thenAllowed
}

testCliReportsValidScript() {
  givenScriptWithTests "cliValid" "${SHEBANG}" "${STRICT_MODE}" 'printf "%s\n" "${1}"'
  whenCliRunsWith "${scriptFile}"
  thenOutputs "${EXIT_ALLOW}" "Valid script: ${scriptFile}"
}

testCliBlocksInvalidScript() {
  givenFile "cliInvalid/tool.sh" "${SHEBANG}" 'echo $1'
  whenCliRunsWith "${scriptFile}"
  thenBlocked "Script ${scriptFile} breaks the rules of this repository" "it lacks this line" "SC2086"
}

testCliShowsHelp() {
  whenCliRunsWith --help
  thenOutputs "${EXIT_ALLOW}" "Usage:"
}

runTests "$@"
