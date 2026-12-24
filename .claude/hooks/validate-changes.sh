#!/usr/bin/env bash
# VALIDATE EVERY FILE THAT GIT REPORTS AS CHANGED, HOWEVER IT WAS CHANGED.
# Claude Code Stop hook (hook JSON on stdin): runs each validator of this folder on each changed or untracked file,
# so a file changed by a shell command is checked too; exit 2 with all violations on stderr keeps Claude working
# and feeds them back. It blocks once per stop: when Claude stops again after a block, it lets it stop, so a
# violation Claude cannot fix does not loop. Requires jq, git and GNU coreutils, and what the validators require.
# shellcheck disable=SC2310 # predicates and lookups are meant to run in conditions and handle their own failures

set -o errexit  # ABORT ON NON-ZERO EXIT STATUS
set -o nounset  # TREAT UNSET VARIABLES AS AN ERROR AND EXIT
set -o pipefail # DON'T HIDE ERRORS WITHIN PIPES

readonly VALIDATORS=(validate-skill.sh validate-agent.sh validate-script.sh validate-readme.sh)

HOOKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly HOOKS_DIR

# shellcheck source-path=SCRIPTDIR source=lib/validation.sh
source "${HOOKS_DIR}/lib/validation.sh"

declare -A isReported=()
reports=""
isBlocked=false

main() {
  if (( $# > 0 )); then
    usage
    [[ "${1}" == "-h" || "${1}" == "--help" ]] || exit "${EXIT_USAGE}"
    exit 0
  fi
  requireCoreTools
  requireTool git command -v git

  local hookInput project repository changedFiles
  hookInput="$(cat)"
  if isStopAfterBlock "${hookInput}" || ! project="$(resolveProjectDir "${hookInput}")"; then
    exit 0
  fi
  repository="$(git -C "${project}" rev-parse --show-toplevel 2> /dev/null)" || exit 0
  changedFiles="$(changedFilesOf "${repository}")"

  forEachLine "${changedFiles}" validateFile "${project}" "${repository}"
  reportAndExit
}

usage() {
  cat << USAGE
Usage:
  validate-changes.sh < hook-input.json    Claude Code Stop hook: run every validator on each file git reports as changed
  validate-changes.sh -h | --help          show this help
Validators: ${VALIDATORS[*]}
Exit codes: 0 valid or nothing to validate, ${EXIT_USAGE} usage error or missing dependency, ${EXIT_BLOCK} violations found.
USAGE
}

isStopAfterBlock() {
  jq -e '.stop_hook_active == true' <<< "${1}" > /dev/null 2>&1
}

# Prints the changed and untracked files, relative to the repository; every file when it has no commit yet.
changedFilesOf() {
  local repository="${1}"
  if git -C "${repository}" rev-parse --verify --quiet HEAD > /dev/null; then
    git -C "${repository}" -c core.quotePath=false diff --name-only HEAD
    git -C "${repository}" -c core.quotePath=false ls-files --others --exclude-standard
  else
    git -C "${repository}" -c core.quotePath=false ls-files --cached --others --exclude-standard
  fi
}

# Runs each validator as the hook it is, so each decides by itself whether the file is its business.
validateFile() {
  local project="${1}" repository="${2}" file="${3}" validator hookInput report status
  hookInput="$(jq -n --arg filePath "${repository}/${file}" '{tool_input: {file_path: $filePath}}')"
  for validator in "${VALIDATORS[@]}"; do
    status=0
    report="$(CLAUDE_PROJECT_DIR="${project}" "${HOOKS_DIR}/${validator}" 2>&1 > /dev/null <<< "${hookInput}")" || status=$?
    addReport "${status}" "${report}"
  done
}

# Keeps a failed validator's report once: several changed files of one skill give the same report.
addReport() {
  local status="${1}" report="${2}"
  if (( status == EXIT_BLOCK )); then
    isBlocked=true
  fi
  if (( status != 0 )) && [[ -n "${report}" && -z "${isReported["${report}"]:-}" ]]; then
    isReported["${report}"]=true
    reports+="${report}"$'\n'
  fi
}

reportAndExit() {
  if [[ -n "${reports}" ]]; then
    printf '%s' "${reports}" >&2
  fi
  if [[ "${isBlocked}" == true ]]; then
    exit "${EXIT_BLOCK}"
  fi
  if [[ -n "${reports}" ]]; then
    exit "${EXIT_MISSING_DEPENDENCY}"
  fi
}

main "$@"
