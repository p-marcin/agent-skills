#!/usr/bin/env bash
# FORBID "git commit" AND "git push" IN THIS PROJECT: THE USER COMMITS.
# Claude Code PreToolUse hook for the Bash tool (hook JSON on stdin): exit 2 with the reason on stderr blocks the
# command and feeds the reason back to Claude. A git command aimed at another repository with "git -C <folder>"
# passes. It reads the command's text only, so it is a guardrail, not a guarantee. Requires jq, GNU grep and realpath.
# shellcheck disable=SC2310 # predicates and lookups are meant to run in conditions and handle their own failures

set -o errexit  # ABORT ON NON-ZERO EXIT STATUS
set -o nounset  # TREAT UNSET VARIABLES AS AN ERROR AND EXIT
set -o pipefail # DON'T HIDE ERRORS WITHIN PIPES

# A git call up to its subcommand: "git", then options (some with a value), then commit or push as a whole word.
readonly GIT_OPTIONS='(\s+(-[cC]\s+\S+|--?[A-Za-z][^\s]*))*'
readonly FORBIDDEN_CALL_PATTERN="(?<![\\w./-])git${GIT_OPTIONS}\\s+(commit|push)(?![\\w-])"
readonly TARGET_FOLDER_PATTERN='\s-C\s+\K\S+'

# shellcheck source-path=SCRIPTDIR source=lib/validation.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/validation.sh"

main() {
  if (( $# > 0 )); then
    usage
    [[ "${1}" == "-h" || "${1}" == "--help" ]] || exit "${EXIT_USAGE}"
    exit 0
  fi
  requireCoreTools

  local hookInput command workingDir projectDir forbiddenCalls
  hookInput="$(cat)"
  command="$(jq -r '.tool_input.command // empty' <<< "${hookInput}")"
  forbiddenCalls="$(grep -oP -- "${FORBIDDEN_CALL_PATTERN}" <<< "${command}")" || exit 0
  projectDir="$(resolveProjectDir "${hookInput}")" || exit 0
  workingDir="$(jq -r '.cwd // empty' <<< "${hookInput}")"

  forEachLine "${forbiddenCalls}" blockCallInProject "${projectDir}" "${workingDir:-${projectDir}}"
}

usage() {
  cat << USAGE
Usage:
  forbid-commit.sh < hook-input.json    Claude Code PreToolUse hook for Bash: block "git commit" and "git push" in this project
  forbid-commit.sh -h | --help          show this help
Exit codes: 0 allowed, ${EXIT_USAGE} usage error or missing dependency, ${EXIT_BLOCK} blocked.
USAGE
}

blockCallInProject() {
  local projectDir="${1}" workingDir="${2}" gitCall="${3}" targetDir
  targetDir="$(targetFolder "${gitCall}" "${workingDir}")"
  if isWithin "${targetDir}" "${projectDir}"; then
    printf 'Blocked "%s": never commit or push in this repository; the user does. Leave the changes uncommitted and say so. For another repository, name it with "git -C <folder>".\n' \
      "${gitCall}" >&2
    exit "${EXIT_BLOCK}"
  fi
}

# Prints the folder the git call works in: its last -C folder (quotes removed), or else the working folder.
targetFolder() {
  local gitCall="${1}" workingDir="${2}" folder
  folder="$(grep -oP -- "${TARGET_FOLDER_PATTERN}" <<< "${gitCall}" | tail -n 1)" || true
  folder="${folder//[\"\']/}"
  absolutePath "${folder:-.}" "${workingDir}"
}

main "$@"
