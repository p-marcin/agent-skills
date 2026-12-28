#!/usr/bin/env bash
# SHARED BY THE HOOK TESTS (SOURCE IT): RUNNER, FIXTURE FILES, RUNNING A HOOK SCRIPT AND BASIC ASSERTIONS.
# The sourcing test file sets SCRIPT to the script under test, defines test* functions and ends with: runTests "$@"
# Each test reads as given (builds fixtures) / when (sets exitStatus, stderrText, stdoutText) / then (asserts).
# shellcheck disable=SC2034 # the test files read the state set here
# shellcheck disable=SC2154 # the test files set SCRIPT

readonly EXIT_ALLOW=0
readonly EXIT_USAGE=1
readonly EXIT_MISSING_DEPENDENCY=1
readonly EXIT_BLOCK=2

fixturesDir=""
caseLabel=""
exitStatus=0
stderrText=""
stdoutText=""
passCount=0
failCount=0
skipCount=0

# Runs the named test functions, or every test* function when none is named.
runTests() {
  fixturesDir="$(mktemp -d)"
  trap 'rm -rf "${fixturesDir}"' EXIT

  local testNames testName
  testNames="${*:-$(declare -F | awk '$3 ~ /^test/ { print $3 }')}"
  for testName in ${testNames}; do
    caseLabel=""
    "${testName}"
  done

  printf '\n%s passed, %s failed, %s skipped\n' "${passCount}" "${failCount}" "${skipCount}"
  (( failCount == 0 ))
}

addFile() {
  local filePath="${1}" content="${2}"
  mkdir -p "${filePath%/*}"
  printf '%s\n' "${content}" > "${filePath}"
}

invokeHook() {
  local filePath="${1}" cwd="${2}" hookInput
  shift 2
  hookInput="$(jq -n --arg filePath "${filePath}" --arg cwd "${cwd}" \
    '{tool_input: {file_path: $filePath}} + if $cwd == "" then {} else {cwd: $cwd} end')"
  exitStatus=0
  stdoutText=""
  stderrText="$(env "$@" "${SCRIPT}" 2>&1 > /dev/null <<< "${hookInput}")" || exitStatus=$?
}

whenHookRunsOn() {
  local filePath="${1}" projectDir="${2:-${fixturesDir}}"
  invokeHook "${filePath}" "" CLAUDE_PROJECT_DIR="${projectDir}"
}

# Runs the script the way the Stop hook does: the changed files of the project, one path per line on stdin.
whenChangedFilesAre() {
  local projectDir="${1}" changedFiles
  shift
  changedFiles="$(printf '%s\n' "$@")"
  exitStatus=0
  stdoutText=""
  stderrText="$(CLAUDE_PROJECT_DIR="${projectDir}" "${SCRIPT}" --changed 2>&1 > /dev/null <<< "${changedFiles}")" || exitStatus=$?
}

whenCliRunsWith() {
  captureCliRun "${fixturesDir}" "${SCRIPT}" "$@"
}

captureCliRun() {
  local workDir="${1}" outputFile="${fixturesDir}/cli-output"
  shift
  exitStatus=0
  stderrText="$(cd "${workDir}" && "$@" 2>&1 > "${outputFile}" < /dev/null)" || exitStatus=$?
  stdoutText="$(< "${outputFile}")"
}

thenAllowed() {
  if (( exitStatus == EXIT_ALLOW )) && [[ -z "${stderrText}" ]]; then
    pass
  else
    fail "exit ${EXIT_ALLOW} with no output"
  fi
}

thenBlocked() {
  thenExits "${EXIT_BLOCK}" "$@"
}

thenExits() {
  local expectedStatus="${1}" message
  shift
  if [[ "${stdoutText}" == *"Valid "* ]]; then
    fail "exit ${expectedStatus} with no \"Valid ...\" on stdout (stdout: ${stdoutText})"
    return
  fi
  for message in "$@"; do
    if [[ "${stderrText}" != *"${message}"* ]]; then
      fail "exit ${expectedStatus} with \"${message}\""
      return
    fi
  done
  if (( exitStatus == expectedStatus )); then
    pass
  else
    fail "exit ${expectedStatus}"
  fi
}

thenOutputs() {
  local expectedStatus="${1}" message="${2}"
  if (( exitStatus == expectedStatus )) && [[ "${stdoutText}" == *"${message}"* ]]; then
    pass
  else
    fail "exit ${expectedStatus} with \"${message}\" on stdout (stdout: ${stdoutText})"
  fi
}

thenBlockedWithCount() {
  local expectedCount="${1}" message="${2}" count
  count="$(grep -c -- "${message}" <<< "${stderrText}")" || true
  if (( exitStatus == EXIT_BLOCK && count == expectedCount )); then
    pass
  else
    fail "exit ${EXIT_BLOCK} with \"${message}\" ${expectedCount} times (found ${count})"
  fi
}

thenBlockedOnlyBy() {
  local message="${1}" newlines="${stderrText//[!$'\n']/}"
  if (( exitStatus == EXIT_BLOCK && ${#newlines} == 1 )) && [[ "${stderrText}" == *"${message}"* ]]; then
    pass
  else
    fail "exit ${EXIT_BLOCK} with \"${message}\" as the only violation"
  fi
}

pass() {
  passCount=$(( passCount + 1 ))
  printResult "PASS" ""
}

fail() {
  failCount=$(( failCount + 1 ))
  printResult "FAIL" ": expected ${1}, got exit ${exitStatus} with:"$'\n'"${stderrText}"
}

skip() {
  skipCount=$(( skipCount + 1 ))
  printResult "SKIP" ": ${1}"
}

printResult() {
  local verdict="${1}" detail="${2}" testName
  for testName in "${FUNCNAME[@]}"; do
    if [[ "${testName}" == test* ]]; then
      break
    fi
  done
  printf '%s %s%s%s\n' "${verdict}" "${testName}" "${caseLabel:+ [${caseLabel}]}" "${detail}"
}
