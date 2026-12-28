#!/usr/bin/env bash
# VALIDATE THAT README.md LISTS EVERY PUBLIC SKILL WITH ITS DESCRIPTION, AND NO ENCRYPTED SKILL OR AGENT.
# CLI mode (validate-readme.sh <project-dir>...): validates the README.md of each project.
# Hook mode (no arguments, hook JSON on stdin): Claude Code PostToolUse hook that validates the project's README.md
# after a write to it, to a SKILL.md or to .gitattributes; exit 2 with all violations on stderr blocks and feeds
# them back to Claude. Changed mode (--changed, one path per line on stdin): validates the README.md once when one
# of those files changed or was deleted. A skill is encrypted when .gitattributes gives its SKILL.md the git-crypt filter.
# Requires jq, yq, git, GNU sed and GNU coreutils.
# shellcheck disable=SC2310 # predicates and lookups are meant to run in conditions and handle their own failures

set -o errexit  # ABORT ON NON-ZERO EXIT STATUS
set -o nounset  # TREAT UNSET VARIABLES AS AN ERROR AND EXIT
set -o pipefail # DON'T HIDE ERRORS WITHIN PIPES

readonly SUBJECT="README of"
readonly README_NAME="README.md"
readonly ATTRIBUTES_NAME=".gitattributes"
readonly SKILLS_DIR=".claude/skills"
readonly AGENTS_DIR=".claude/agents"
readonly SKILL_FILE_NAME="SKILL.md"
readonly ENCRYPTION_FILTER="git-crypt"
# A table row "| [name](.claude/skills/<name>/SKILL.md) | description |" becomes "<name><TAB>description".
readonly SKILL_ROW_TO_FIELDS='s/^\| *\[[^]]*\]\((\.\/)?\.claude\/skills\/([^/)]+)\/SKILL\.md\) *\| *(.*[^ ]) *\| *$/\2\t\3/p'

# shellcheck source-path=SCRIPTDIR source=lib/validation.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/validation.sh"

usage() {
  cat << USAGE
Usage:
  validate-readme.sh <project-dir>...     validate each project's ${README_NAME} against its skills
  validate-readme.sh < hook-input.json    Claude Code PostToolUse hook: validate after a write to ${README_NAME}, a ${SKILL_FILE_NAME} or ${ATTRIBUTES_NAME}
  validate-readme.sh --changed < paths    validate it once if a changed or deleted file (one path per line) is one of those
  validate-readme.sh -h | --help          show this help
Exit codes: 0 valid or nothing to validate, ${EXIT_USAGE} usage error or missing dependency, ${EXIT_BLOCK} violations found.
USAGE
}

# Prints the project when the written or deleted file can change what its README must list.
hookTarget() {
  local file="${1}" project="${2}"
  [[ -f "${project}/${README_NAME}" ]] || return 1
  case "${file#"${project}/"}" in
    "${README_NAME}" | "${ATTRIBUTES_NAME}" | "${SKILLS_DIR}"/*/"${SKILL_FILE_NAME}") printf '%s\n' "${project}" ;;
    *) return 1 ;;
  esac
}

requireValidatorTools() {
  requireTool yq command -v yq
  requireTool git command -v git
}

validate() {
  local project="${1}" readmeText skillRows skillNames
  if [[ ! -r "${project}/${README_NAME}" ]]; then
    addViolation "${README_NAME} is missing or not readable"
    return
  fi
  readmeText="$(normalizedText "${project}/${README_NAME}")"
  skillRows="$(sed -nE "${SKILL_ROW_TO_FIELDS}" <<< "${readmeText}")"
  skillNames="$(publicSkillNames "${project}")"

  if [[ "${readmeText}" == *"](${AGENTS_DIR}/"* || "${readmeText}" == *"](./${AGENTS_DIR}/"* ]]; then
    addViolation "it links to an agent: agents are private, so remove the link into ${AGENTS_DIR}"
  fi
  forEachLine "${skillRows}" validateRow "${project}"
  forEachLine "${skillNames}" validateListed "${skillRows}"
}

validateRow() {
  local project="${1}" row="${2}" description
  local skillName="${row%%$'\t'*}" listedDescription="${row#*$'\t'}"
  if [[ ! -f "${project}/${SKILLS_DIR}/${skillName}/${SKILL_FILE_NAME}" ]]; then
    addViolation "it lists ${skillName}, which has no ${SKILL_FILE_NAME}: remove the row"
  elif isEncrypted "${project}" "${skillName}"; then
    addViolation "it lists ${skillName}, which is encrypted: remove the row"
  else
    description="$(descriptionOf "${project}" "${skillName}")"
    if [[ "${listedDescription//\\|/|}" != "${description}" ]]; then
      addViolation "the row of ${skillName} does not repeat the skill's description: copy it from its ${SKILL_FILE_NAME}"
    fi
  fi
}

validateListed() {
  local skillRows="${1}" skillName="${2}"
  if ! grep -q "^${skillName}"$'\t' <<< "${skillRows}"; then
    addViolation "it does not list the skill ${skillName}: add a row with a link to its ${SKILL_FILE_NAME} and its description"
  fi
}

publicSkillNames() {
  local project="${1}" skillFile skillName
  for skillFile in "${project}/${SKILLS_DIR}"/*/"${SKILL_FILE_NAME}"; do
    skillName="${skillFile%/*}"
    skillName="${skillName##*/}"
    if [[ -f "${skillFile}" ]] && ! isEncrypted "${project}" "${skillName}"; then
      printf '%s\n' "${skillName}"
    fi
  done
}

# Outside a git repository nothing counts as encrypted.
isEncrypted() {
  local project="${1}" skillName="${2}" attribute
  attribute="$(git -C "${project}" check-attr filter -- "${SKILLS_DIR}/${skillName}/${SKILL_FILE_NAME}" 2> /dev/null)" || return 1
  [[ "${attribute}" == *": ${ENCRYPTION_FILTER}" ]]
}

# Prints the description on one line; nothing when the frontmatter cannot be read (validate-skill.sh reports that).
descriptionOf() {
  local project="${1}" skillName="${2}" text frontmatter
  text="$(normalizedText "${project}/${SKILLS_DIR}/${skillName}/${SKILL_FILE_NAME}")"
  frontmatter="$(frontmatterJson "${text}")" || return 0
  jq -r '.description // "" | tostring | gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "")' <<< "${frontmatter}"
}

runValidator "$@"
