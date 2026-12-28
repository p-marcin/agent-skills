#!/usr/bin/env bash
# VALIDATE EVERY FILE THAT GIT REPORTS AS CHANGED, HOWEVER IT WAS CHANGED.
# Claude Code Stop hook (hook JSON on stdin): gives each validator of this folder the changed, deleted and untracked
# files, so a file changed by a shell command is checked too; exit 2 with all violations on stderr keeps Claude working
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

  local hookInput project repository changedFiles validator
  hookInput="$(cat)"
  if isStopAfterBlock "${hookInput}" || ! project="$(resolveProjectDir "${hookInput}")"; then
    exit 0
  fi
  repository="$(git -C "${project}" rev-parse --show-toplevel 2> /dev/null)" || exit 0
  changedFiles="$(changedFilesOf "${repository}")"
  if [[ -z "${changedFiles}" ]]; then
    exit 0
  fi

  for validator in "${VALIDATORS[@]}"; do
    validateChangedFiles "${validator}" "${project}" "${changedFiles}"
  done
  reportAndExit
}

usage() {
  cat << USAGE
Usage:
  validate-changes.sh < hook-input.json    Claude Code Stop hook: run every validator on the files git reports as changed or deleted
  validate-changes.sh -h | --help          show this help
Validators: ${VALIDATORS[*]}
Exit codes: 0 valid or nothing to validate, ${EXIT_USAGE} usage error or missing dependency, ${EXIT_BLOCK} violations found.
USAGE
}

isStopAfterBlock() {
  jq -e '.stop_hook_active == true' <<< "${1}" > /dev/null 2>&1
}

# Prints the absolute paths of the changed, deleted and untracked files; of every file when there is no commit yet.
# A renamed file counts as its old path deleted, so what depended on that path is checked.
changedFilesOf() {
  local repository="${1}" file
  if git -C "${repository}" rev-parse --verify --quiet HEAD > /dev/null; then
    git -C "${repository}" -c core.quotePath=false diff --name-only --no-renames HEAD
    git -C "${repository}" -c core.quotePath=false ls-files --others --exclude-standard
  else
    git -C "${repository}" -c core.quotePath=false ls-files --cached --others --exclude-standard
  fi | while IFS= read -r file; do
    printf '%s/%s\n' "${repository}" "${file}"
  done
}

# Gives the validator every changed file at once: it decides which of them are its business, and validates what
# they lead to once, however many files of one skill changed.
validateChangedFiles() {
  local validator="${1}" project="${2}" changedFiles="${3}" report status=0
  report="$(CLAUDE_PROJECT_DIR="${project}" "${HOOKS_DIR}/${validator}" "${CHANGED_OPTION}" 2>&1 > /dev/null <<< "${changedFiles}")" || status=$?
  if (( status == EXIT_BLOCK )); then
    isBlocked=true
  fi
  if (( status != 0 )) && [[ -n "${report}" ]]; then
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
