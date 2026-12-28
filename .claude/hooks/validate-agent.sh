#!/usr/bin/env bash
# VALIDATE SUBAGENT FILES (.claude/agents/<name>.md) AGAINST THIS REPOSITORY'S RULES.
# CLI mode (validate-agent.sh <agent-file>...): validates each file.
# Hook mode (no arguments, hook JSON on stdin): Claude Code PostToolUse hook that validates a written agent file;
# exit 2 with all violations on stderr blocks and feeds them back to Claude. Changed mode (--changed, one path per
# line on stdin): validates each agent file among the changed files. Requires jq, yq and GNU coreutils.
# shellcheck disable=SC2310 # predicates and lookups are meant to run in conditions and handle their own failures

set -o errexit  # ABORT ON NON-ZERO EXIT STATUS
set -o nounset  # TREAT UNSET VARIABLES AS AN ERROR AND EXIT
set -o pipefail # DON'T HIDE ERRORS WITHIN PIPES

readonly SUBJECT="agent"
readonly AGENTS_DIR=".claude/agents"

# shellcheck source-path=SCRIPTDIR source=lib/validation.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/validation.sh"

usage() {
  cat << USAGE
Usage:
  validate-agent.sh <agent-file>...      validate each subagent file
  validate-agent.sh < hook-input.json    Claude Code PostToolUse hook: validate tool_input.file_path if it is in ${AGENTS_DIR}
  validate-agent.sh --changed < paths    validate each agent file among the changed files (one path per line)
  validate-agent.sh -h | --help          show this help
Exit codes: 0 valid or nothing to validate, ${EXIT_USAGE} usage error or missing dependency, ${EXIT_BLOCK} violations found.
USAGE
}

# Prints the written file when it is an agent file of the project; nothing depends on a deleted one.
hookTarget() {
  local file="${1}" project="${2}"
  [[ "${file}" == *.md && "${file%/*}" == "${project}/${AGENTS_DIR}" && -f "${file}" ]] || return 1
  printf '%s\n' "${file}"
}

requireValidatorTools() {
  requireTool yq command -v yq
}

validate() {
  local agentFile="${1}" text frontmatter fieldViolations agentName="${1##*/}"
  if [[ ! -f "${agentFile}" || ! -r "${agentFile}" ]]; then
    addViolation "it is not a readable file"
    return
  fi
  text="$(normalizedText "${agentFile}")"
  if frontmatter="$(frontmatterJson "${text}")"; then
    fieldViolations="$(frontmatterViolations "${frontmatter}" "${agentName%.md}")"
    forEachLine "${fieldViolations}" addViolation
  else
    addViolation "the frontmatter is missing or is not a YAML mapping: start the file with ${FRONTMATTER_DELIMITER}, the fields, and ${FRONTMATTER_DELIMITER}"
  fi
  validateUnfoldedLines "${agentName}" "${text}"
}

frontmatterViolations() {
  jq -r --arg fileName "${2}" '
    def isFilled: type == "string" and . != "";
    (if .name != $fileName then "name must equal the file name: \($fileName)" else empty end),
    (if (.description | isFilled) and (.description | startswith("Use when")) then empty
     else "description must start with \"Use when\" and name the skill or situation that needs this agent, so it is not picked for unrelated work" end),
    (if .model | isFilled then empty else "model is missing: name the cheapest model that does the job" end),
    (if has("tools") or has("disallowedTools") then empty
     else "tools or disallowedTools is missing: give the agent the smallest tool list that does its job" end)
  ' <<< "${1}"
}

runValidator "$@"
