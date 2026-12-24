#!/usr/bin/env bash
# VALIDATE BASH SCRIPTS OF SKILLS AND HOOKS AGAINST THIS REPOSITORY'S RULES: STRICT MODE, A TEST FILE, CLEAN SHELLCHECK.
# CLI mode (validate-script.sh <script>...): validates each script.
# Hook mode (no arguments, hook JSON on stdin): Claude Code PostToolUse hook that validates a written .sh file in a
# skill's scripts folder or in the hooks folder; exit 2 with all violations on stderr blocks and feeds them back
# to Claude. A file in a lib folder is sourced, so it needs no strict mode of its own; only a script directly in a
# scripts or hooks folder needs tests/<name>.test.sh. Requires jq, shellcheck and GNU coreutils.
# shellcheck disable=SC2310 # predicates and lookups are meant to run in conditions and handle their own failures

set -o errexit  # ABORT ON NON-ZERO EXIT STATUS
set -o nounset  # TREAT UNSET VARIABLES AS AN ERROR AND EXIT
set -o pipefail # DON'T HIDE ERRORS WITHIN PIPES

readonly SUBJECT="script"
readonly STRICT_MODE_LINES=(
  "set -o errexit  # ABORT ON NON-ZERO EXIT STATUS"
  "set -o nounset  # TREAT UNSET VARIABLES AS AN ERROR AND EXIT"
  "set -o pipefail # DON'T HIDE ERRORS WITHIN PIPES"
)
readonly SCRIPT_FOLDER_PATTERN='^\.claude/(hooks|skills/[^/]+/scripts)(/|$)'
readonly ENTRY_FOLDER_PATTERN='/(hooks|scripts)$'
readonly SHELLCHECK_OPTIONS=(--external-sources --severity=style --enable=all --format=gcc)

# shellcheck source-path=SCRIPTDIR source=lib/validation.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/validation.sh"

usage() {
  cat << USAGE
Usage:
  validate-script.sh <script>...          validate each bash script
  validate-script.sh < hook-input.json    Claude Code PostToolUse hook: validate tool_input.file_path if it is a skill's or hook's .sh file
  validate-script.sh -h | --help          show this help
Checks: the three strict-mode lines below, exactly as written (not in a lib folder), tests/<name>.test.sh beside a script that is
directly in a scripts or hooks folder, and no output from shellcheck ${SHELLCHECK_OPTIONS[*]}.
Exit codes: 0 valid or nothing to validate, ${EXIT_USAGE} usage error or missing dependency, ${EXIT_BLOCK} violations found.
Strict mode:
USAGE
  printf '  %s\n' "${STRICT_MODE_LINES[@]}"
}

# Prints the written file when it is a bash script of a skill or of the hooks.
hookTarget() {
  local file="${1}" project="${2}" folder
  folder="${file%/*}"
  [[ "${file}" == *.sh && "${folder#"${project}/"}" =~ ${SCRIPT_FOLDER_PATTERN} ]] || return 1
  printf '%s\n' "${file}"
}

requireValidatorTools() {
  requireTool shellcheck command -v shellcheck
}

validate() {
  local script="${1}" folder="${1%/*}" scriptName="${1##*/}" findings
  if [[ ! -f "${script}" || ! -r "${script}" ]]; then
    addViolation "it is not a readable file"
    return
  fi
  if [[ "${folder}/" != */lib/* ]]; then
    validateStrictMode "${script}"
  fi
  if [[ "${folder}" =~ ${ENTRY_FOLDER_PATTERN} && ! -f "${folder}/tests/${scriptName%.sh}.test.sh" ]]; then
    addViolation "it has no tests: add tests/${scriptName%.sh}.test.sh"
  fi
  if ! findings="$(cd "${folder}" && shellcheck "${SHELLCHECK_OPTIONS[@]}" "${scriptName}" 2>&1)"; then
    forEachLine "${findings}" addViolation
  fi
}

validateStrictMode() {
  local script="${1}" line
  for line in "${STRICT_MODE_LINES[@]}"; do
    if ! grep -qxF -- "${line}" "${script}"; then
      addViolation "it lacks this line, exactly as written: ${line}"
    fi
  done
}

runValidator "$@"
