#!/usr/bin/env bash
# VALIDATE AGENT SKILLS AGAINST THE agentskills.io SPECIFICATION.
# CLI mode (validate-skill.sh <skill-dir>...): validates each directory as a skill root.
# Hook mode (no arguments, hook JSON on stdin): Claude Code PostToolUse hook that validates the whole skill
# containing the written file; exit 2 with all violations on stderr blocks and feeds them back to Claude.
# Changed mode (--changed, one path per line on stdin): validates once each skill that a changed or deleted file
# belongs to, and reports a folder whose SKILL.md was deleted while the folder stayed.
# Requires jq, yq and GNU coreutils.
# Unknown frontmatter keys are allowed because Claude Code adds its own (argument-hint, model, ...).
# shellcheck disable=SC2310 # predicates and lookups are meant to run in conditions and handle their own failures

set -o errexit  # ABORT ON NON-ZERO EXIT STATUS
set -o nounset  # TREAT UNSET VARIABLES AS AN ERROR AND EXIT
set -o pipefail # DON'T HIDE ERRORS WITHIN PIPES

readonly SKILL_FILE_NAME="SKILL.md"
readonly REFERENCES_DIR_NAME="references"
readonly MAX_LINES=500
readonly MAX_BODY_TOKENS=5000
readonly CHARS_PER_TOKEN=4
readonly MAX_NAME_LENGTH=64
readonly MAX_DESCRIPTION_LENGTH=1024
readonly MAX_COMPATIBILITY_LENGTH=500
readonly NAME_PATTERN='\A[a-z0-9]+(-[a-z0-9]+)*\z'
readonly DESCRIPTION_PREFIX_PATTERN='\AUse when'
readonly DESCRIPTION_PREFIX='"Use when"'
readonly COMPATIBILITY_PREFIX="Requires"
readonly COMPATIBILITY_TESTED_PHRASE="Tested on"
readonly MENTION_END_PATTERN='^([^[:alnum:]_./-]|[.]([^[:alnum:]_-]|$)|$)'
readonly FIRST_PRINTABLE_CHAR_CODE=32

# shellcheck source-path=SCRIPTDIR source=lib/validation.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/validation.sh"

main() {
  if (( $# == 0 )); then
    runHookMode
  elif [[ "${1}" == "${CHANGED_OPTION}" ]]; then
    shift
    runChangedMode "$@"
  else
    runCliMode "$@"
  fi
}

usage() {
  cat << USAGE
Usage:
  validate-skill.sh <skill-dir>...       validate each directory as an agentskills.io skill
  validate-skill.sh < hook-input.json    Claude Code PostToolUse hook: validate the skill containing tool_input.file_path
  validate-skill.sh --changed < paths    validate once each skill containing a changed or deleted file (one path per line)
  validate-skill.sh -h | --help          show this help
Exit codes: 0 valid or nothing to validate, ${EXIT_USAGE} usage error or missing dependency, ${EXIT_BLOCK} violations found.
USAGE
}

runCliMode() {
  local skillDirs=()
  while (( $# > 0 )); do
    case "${1}" in
      -h | --help) usage; exit 0 ;;
      "" | -*) failUsage ;;
      *) skillDirs+=("${1}") ;;
    esac
    shift
  done
  if (( ${#skillDirs[@]} == 0 )); then
    failUsage
  fi
  reportSkillDirsAndExitOnViolations "${skillDirs[@]}"
}

reportSkillDirsAndExitOnViolations() {
  requireCoreTools
  requireTool yq command -v yq

  local operand skillRoot hasInvalidSkill=false
  for operand in "$@"; do
    skillRoot="$(absolutePath "${operand}" "${PWD}")"
    if isSkillFile "${skillRoot}"; then
      skillRoot="${skillRoot%/*}"
    fi
    validateSkillDir "${skillRoot}"
    if hasViolations; then
      reportViolations "${skillRoot}"
      hasInvalidSkill=true
    else
      printf 'Valid skill: %s\n' "${skillRoot}"
    fi
  done
  if [[ "${hasInvalidSkill}" == true ]]; then
    exit "${EXIT_BLOCK}"
  fi
}

validateSkillDir() {
  local skillRoot="${1}"
  local skillFile="${skillRoot}/${SKILL_FILE_NAME}"
  violations=()
  if [[ ! -e "${skillRoot}" ]]; then
    addViolation "${skillRoot} does not exist"
  elif [[ ! -d "${skillRoot}" ]]; then
    addViolation "${skillRoot} is not a skill directory or its ${SKILL_FILE_NAME}"
  elif [[ ! -f "${skillFile}" ]]; then
    addViolation "missing ${SKILL_FILE_NAME}"
  elif [[ ! -r "${skillFile}" ]]; then
    addViolation "${SKILL_FILE_NAME} is not readable"
  else
    validateSkill "${skillRoot}"
  fi
}

isSkillFile() {
  local path="${1}"
  [[ "${path##*/}" == "${SKILL_FILE_NAME}" && -f "${path}" ]]
}

runHookMode() {
  if [[ -t 0 ]]; then
    failUsage
  fi
  requireCoreTools

  local skillRoot
  if ! readWrittenFile || ! skillRoot="$(skillRootOf "${writtenFile}" "${projectDir}")"; then
    exit 0
  fi

  requireTool yq command -v yq
  validateSkillDir "${skillRoot}"
  if hasViolations; then
    reportViolations "${skillRoot}"
    exit "${EXIT_BLOCK}"
  fi
}

# Validates each skill in a process of its own, so a skill that makes the validation fail does not hide the others.
runChangedMode() {
  if ! readChangedTargets skillRootOf "$@"; then
    exit 0
  fi
  local skillRoot status worstStatus=0
  for skillRoot in "${changedTargets[@]}"; do
    status=0
    "${BASH_SOURCE[0]}" "${skillRoot}" || status=$?
    if (( status > worstStatus )); then
      worstStatus="${status}"
    fi
  done
  exit "${worstStatus}"
}

# Prints the skill that the file belongs to; for a deleted SKILL.md of no other skill, the folder it left behind,
# which is then reported as a skill without its SKILL.md.
skillRootOf() {
  local file="${1}" projectDir="${2}" folder="${1%/*}"
  if findSkillRoot "${file}" "${projectDir}"; then
    return
  fi
  [[ "${file##*/}" == "${SKILL_FILE_NAME}" ]] && isLeftoverFolder "${folder}" "${projectDir}" || return 1
  printf '%s\n' "${folder}"
}

# A folder inside the project that still holds files. Not the project itself, which stays when it stops being a
# skill, and not an empty folder, which git does not track.
isLeftoverFolder() {
  local folder="${1}" projectDir="${2}" entries
  [[ -d "${folder}" && "${folder}" != "${projectDir}" ]] && isWithin "${folder}" "${projectDir}" || return 1
  entries="$(ls -A -- "${folder}")"
  [[ -n "${entries}" ]]
}

findSkillRoot() {
  local directory="${1%/*}" projectDir="${2}"

  while isWithin "${directory}" "${projectDir}"; do
    if [[ -f "${directory}/${SKILL_FILE_NAME}" ]]; then
      printf '%s\n' "${directory}"
      return 0
    fi
    directory="${directory%/*}"
  done
  return 1
}

validateSkill() {
  local skillRoot="${1}" skillText references markdownFiles
  skillText="$(normalizedText "${skillRoot}/${SKILL_FILE_NAME}")"
  references="$(referenceFiles "${skillRoot}")"
  markdownFiles="$(printf '%s\n' "${skillRoot}/${SKILL_FILE_NAME}" "${references}" | grep '\.md$')"

  validateFrontmatter "${skillRoot}" "${skillText}"
  validateBodyTokens "${skillText}"
  forEachLine "${markdownFiles}" validateMarkdownFile "${skillRoot}"
  validateReferencesMentioned "${skillRoot}" "${skillText}" "${references}"
}

referenceFiles() {
  local referencesDir="${1}/${REFERENCES_DIR_NAME}"
  if [[ -d "${referencesDir}" ]]; then
    find -L "${referencesDir}" -mindepth 1 -name '.*' -prune -o -type f -print | sort
  fi
}

validateFrontmatter() {
  local skillRoot="${1}" skillText="${2}" frontmatter yamlOutput messages

  if ! frontmatter="$(frontmatterPart frontmatter <<< "${skillText}")"; then
    addViolation "${SKILL_FILE_NAME} must start with a '${FRONTMATTER_DELIMITER}' line and close its frontmatter with another '${FRONTMATTER_DELIMITER}' line"
    return
  fi
  if ! yamlOutput="$(yamlToJson <<< "${frontmatter}" 2>&1)"; then
    addViolation "${SKILL_FILE_NAME} frontmatter must be valid YAML (${yamlOutput%%$'\n'*})"
    return
  fi
  if ! isJsonObject "${yamlOutput}"; then
    addViolation "${SKILL_FILE_NAME} frontmatter must be a YAML mapping"
    return
  fi

  messages="$(frontmatterViolations "${yamlOutput}" "${skillRoot##*/}")"
  forEachLine "${messages}" addViolation
}

frontmatterViolations() {
  local frontmatterJson="${1}" directoryName="${2}"
  jq -r \
    --arg directoryName "${directoryName}" \
    --arg prefix "${SKILL_FILE_NAME} frontmatter: " \
    --arg namePattern "${NAME_PATTERN}" \
    --arg descriptionPrefixPattern "${DESCRIPTION_PREFIX_PATTERN}" \
    --arg descriptionPrefix "${DESCRIPTION_PREFIX}" \
    --arg compatibilityPrefix "${COMPATIBILITY_PREFIX}" \
    --arg compatibilityTestedPhrase "${COMPATIBILITY_TESTED_PHRASE}" \
    --argjson maxNameLength "${MAX_NAME_LENGTH}" \
    --argjson maxDescriptionLength "${MAX_DESCRIPTION_LENGTH}" \
    --argjson maxCompatibilityLength "${MAX_COMPATIBILITY_LENGTH}" '
    def isBlank: gsub("^\\s+|\\s+$"; "") == "";
    def textViolation($key; $maxLength):
      .[$key] as $value
      | if ($value | type) != "string" then "\($key) must be a string"
        elif $value | isBlank then "\($key) must not be empty"
        elif $maxLength != null and ($value | length) > $maxLength
          then "\($key) must be at most \($maxLength) characters (has \($value | length))"
        else empty end;
    def required($key; violation): if has($key) then violation else "\($key) is required" end;
    def optional($key; violation): if has($key) then violation else empty end;
    def isUserInvokedOnly: .["disable-model-invocation"] == true;
    def presentText($key): select(.[$key] | type == "string" and (isBlank | not)) | .[$key];

    "\($prefix)\(
    required("name"; textViolation("name"; $maxNameLength)),
    (presentText("name")
      | (select(test($namePattern) | not)
          | "name \(tojson) must contain only lowercase letters, digits and single hyphens, and must not start or end with a hyphen"),
        (select(. != $directoryName)
          | "name \(tojson) must equal the skill directory name \($directoryName | tojson)")),
    required("description"; textViolation("description"; $maxDescriptionLength)),
    (presentText("description") as $description
      | if isUserInvokedOnly
        then $description | select(test($descriptionPrefixPattern))
          | "description must not start with \($descriptionPrefix) when disable-model-invocation is true (Claude never chooses this skill)"
        else $description | select(test($descriptionPrefixPattern) | not)
          | "description must start with \($descriptionPrefix)"
        end),
    optional("compatibility"; textViolation("compatibility"; $maxCompatibilityLength)),
    (presentText("compatibility")
      | (select(startswith($compatibilityPrefix) | not)
          | "compatibility must start with \($compatibilityPrefix | tojson)"),
        (select(contains($compatibilityTestedPhrase) | not)
          | "compatibility must contain \($compatibilityTestedPhrase | tojson)")),
    optional("license"; textViolation("license"; null)),
    optional("metadata";
      if (.metadata | type) != "object" then "metadata must be a mapping"
      else .metadata | to_entries[] | select(.value | type != "string")
        | "metadata value for \(.key | tojson) must be a string"
      end),
    optional("allowed-tools"; if (.["allowed-tools"] | type) != "string" then "allowed-tools must be a string" else empty end)
    )"
  ' <<< "${frontmatterJson}"
}

validateBodyTokens() {
  local skillText="${1}" body charCount estimatedTokens
  body="$(frontmatterPart body <<< "${skillText}")"
  charCount="$(LC_ALL=C.UTF-8 wc -m <<< "${body}")"
  estimatedTokens=$(( (charCount + CHARS_PER_TOKEN - 1) / CHARS_PER_TOKEN ))
  validateBelowLimit "${SKILL_FILE_NAME} body has an estimated ${estimatedTokens} tokens (${charCount} characters / ${CHARS_PER_TOKEN})" \
    "${estimatedTokens}" "${MAX_BODY_TOKENS}" "move detail into ${REFERENCES_DIR_NAME}/ files"
}

validateMarkdownFile() {
  local skillRoot="${1}" markdownFile="${2}" source markdownText
  source="${markdownFile#"${skillRoot}/"}"
  validateLineCount "${source}" "${markdownFile}"
  markdownText="$(normalizedText "${markdownFile}")"
  validateUnfoldedLines "${source}" "${markdownText}"
  validateLinks "${skillRoot}" "${markdownFile}" "${source}"
}

validateLineCount() {
  local source="${1}" markdownFile="${2}" lineCount
  lineCount="$(awk 'END { print NR }' "${markdownFile}")"
  validateBelowLimit "${source} has ${lineCount} lines" "${lineCount}" "${MAX_LINES}" "split or trim the content"
}

validateBelowLimit() {
  local finding="${1}" actual="${2}" limit="${3}" remedy="${4}"
  if (( actual >= limit )); then
    addViolation "${finding}; keep it under ${limit}: ${remedy}"
  fi
}

validateLinks() {
  local skillRoot="${1}" markdownFile="${2}" source="${3}" targets
  targets="$(normalizedText "${markdownFile}" | localLinkTargets)"
  forEachLine "${targets}" validateLink "${skillRoot}" "${markdownFile}" "${source}"
}

# Prints the decoded, fragment-free path of each local Markdown link outside code.
localLinkTargets() {
  LC_ALL=C awk -v firstPrintable="${FIRST_PRINTABLE_CHAR_CODE}" '
    function decodePercent(text,   decoded, i, code) {
      decoded = ""
      for (i = 1; i <= length(text); i++) {
        if (substr(text, i, 1) == "%" && (code = hexValue(substr(text, i + 1, 2))) >= firstPrintable) {
          decoded = decoded sprintf("%c", code)
          i += 2
        } else {
          decoded = decoded substr(text, i, 1)
        }
      }
      return decoded
    }
    function hexValue(pair,   high, low) {
      high = index("0123456789abcdef", tolower(substr(pair, 1, 1)))
      low = index("0123456789abcdef", tolower(substr(pair, 2, 1)))
      return (high && low && length(pair) == 2) ? (high - 1) * 16 + low - 1 : -1
    }
    function printLocalTarget(target) {
      if (target ~ /^[A-Za-z][A-Za-z0-9+.-]*:/ || target ~ /^#/ || target == "") return
      sub(/#.*/, "", target)
      print decodePercent(target)
    }

    match($0, /^ ? ? ?(```|~~~)/) {
      marker = substr($0, RSTART + RLENGTH - 3, 3)
      if (fence == "") fence = marker; else if (marker == fence) fence = ""
      next
    }
    fence != "" { next }
    {
      line = $0
      gsub(/`+[^`]*`+/, "", line)
      while ((start = index(line, "](")) > 0) {
        line = substr(line, start + 2)
        if (substr(line, 1, 1) == "<") {
          printLocalTarget(substr(line, 2, index(line, ">") - 2))
        } else {
          match(line, /^[^ \t)]*/)
          printLocalTarget(substr(line, 1, RLENGTH))
        }
      }
    }
  '
}

validateLink() {
  local skillRoot="${1}" markdownFile="${2}" source="${3}" target="${4}" quotedTarget resolvedTarget
  quotedTarget="$(jq -rn --arg target "${target}" '$target | tojson')"
  if [[ "${target}" == /* ]]; then
    addViolation "${source} links to absolute path ${quotedTarget}; use a path relative to the file"
    return
  fi

  resolvedTarget="$(realpath -sm -- "${markdownFile%/*}/${target}")"
  if [[ "${target}" == */ ]]; then
    resolvedTarget+="/"
  fi
  if ! isWithin "${resolvedTarget}" "${skillRoot}"; then
    addViolation "${source} links to ${quotedTarget}, which is outside the skill directory"
  elif [[ ! -e "${resolvedTarget}" ]]; then
    addViolation "${source} links to ${quotedTarget}, which does not exist"
  elif isNestedReferenceLink "${skillRoot}" "${markdownFile}" "${resolvedTarget}"; then
    addViolation "${source} links to ${quotedTarget}; reference files must link only to ${SKILL_FILE_NAME} (keep references one level deep)"
  fi
}

isNestedReferenceLink() {
  local skillRoot="${1}" markdownFile="${2}" resolvedTarget="${3}"
  isWithin "${markdownFile}" "${skillRoot}/${REFERENCES_DIR_NAME}" \
    && [[ "${resolvedTarget}" == *.md \
      && "${resolvedTarget}" != "${skillRoot}/${SKILL_FILE_NAME}" \
      && "${resolvedTarget}" != "${markdownFile}" ]]
}

validateReferencesMentioned() {
  local skillRoot="${1}" skillText="${2}" references="${3}" linkTargets fileTargets fileTargetList linkedPaths=""
  linkTargets="$(localLinkTargets <<< "${skillText}")"
  fileTargets="$(grep -v '/$' <<< "${linkTargets}")" || true
  if [[ -n "${fileTargets}" ]]; then
    mapfile -t fileTargetList <<< "${fileTargets}"
    linkedPaths="$(realpath -sm --relative-to="${skillRoot}" -- "${fileTargetList[@]/#/${skillRoot}/}")"
  fi
  forEachLine "${references}" validateReferenceMentioned "${skillRoot}" "${skillText}" "${linkedPaths}"
}

validateReferenceMentioned() {
  local skillRoot="${1}" skillText="${2}" linkedPaths="${3}" referencePath
  referencePath="${4#"${skillRoot}/"}"
  if ! grep -qxF -- "${referencePath}" <<< "${linkedPaths}" && ! isMentioned "${referencePath}" "${skillText}"; then
    addViolation "${referencePath} is not mentioned in ${SKILL_FILE_NAME}; link it from there or delete it"
  fi
}

isMentioned() {
  local path="${1}" skillText="${2}"
  LC_ALL=C awk -v path="${path}" -v endPattern="${MENTION_END_PATTERN}" '
    {
      line = $0
      while ((start = index(line, path)) > 0) {
        if (substr(line, start + length(path)) ~ endPattern) found = 1
        line = substr(line, start + 1)
      }
    }
    END { exit !found }
  ' <<< "${skillText}"
}

reportViolations() {
  local skillRoot="${1}"
  {
    printf 'Skill %s violates the agentskills.io specification:\n' "${skillRoot}"
    printf -- '- %s\n' "${violations[@]}"
  } >&2
}

main "$@"
