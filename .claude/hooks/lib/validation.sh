#!/usr/bin/env bash
# SHARED BY THE VALIDATION HOOKS (SOURCE IT): HOOK INPUT, PATHS, FRONTMATTER AND THE LIST OF VIOLATIONS.
# shellcheck disable=SC2034 # the sourcing scripts read the constants
# shellcheck disable=SC2154 # the sourcing validator defines SUBJECT
# shellcheck disable=SC2310 # predicates and lookups are meant to run in conditions and handle their own failures

readonly FRONTMATTER_DELIMITER="---"
readonly CHANGED_OPTION="--changed"
readonly EXIT_BLOCK=2
readonly EXIT_USAGE=1
readonly EXIT_MISSING_DEPENDENCY=1

violations=()
writtenFile=""
projectDir=""
changedTargets=()

# --- a validator's three modes; the sourcing script defines SUBJECT, usage, hookTarget, requireValidatorTools and validate ---

# Without operands it runs as a Claude Code hook (hook JSON on stdin); with CHANGED_OPTION it validates what the
# changed files on stdin lead to; with other operands it validates each of them.
runValidator() {
  if (( $# == 0 )); then
    runAsHook
  elif [[ "${1}" == "${CHANGED_OPTION}" ]]; then
    shift
    runOnChangedFiles "$@"
  else
    runAsCli "$@"
  fi
}

runOnChangedFiles() {
  if ! readChangedTargets hookTarget "$@"; then
    exit 0
  fi
  requireValidatorTools
  validateTargets "${changedTargets[@]}"
}

runAsHook() {
  if [[ -t 0 ]]; then
    failUsage
  fi
  requireCoreTools

  local target
  if ! readWrittenFile || ! target="$(hookTarget "${writtenFile}" "${projectDir}")"; then
    exit 0
  fi
  requireValidatorTools
  if ! isValid "${target}"; then
    exit "${EXIT_BLOCK}"
  fi
}

runAsCli() {
  local operand targets=()
  for operand in "$@"; do
    case "${operand}" in
      -h | --help) usage; exit 0 ;;
      "" | -*) failUsage ;;
      *) targets+=("$(absolutePath "${operand}" "${PWD}")") ;;
    esac
  done
  requireCoreTools
  requireValidatorTools
  validateTargets "${targets[@]}"
}

validateTargets() {
  local target isAnyInvalid=false
  for target in "$@"; do
    if isValid "${target}"; then
      printf 'Valid %s: %s\n' "${SUBJECT}" "${target}"
    else
      isAnyInvalid=true
    fi
  done
  if [[ "${isAnyInvalid}" == true ]]; then
    exit "${EXIT_BLOCK}"
  fi
}

failUsage() {
  usage >&2
  exit "${EXIT_USAGE}"
}

# Fails after reporting the violations that validate finds in the target.
isValid() {
  local target="${1}"
  violations=()
  validate "${target}"
  if hasViolations; then
    {
      printf '%s %s breaks the rules of this repository:\n' "${SUBJECT^}" "${target}"
      printf -- '- %s\n' "${violations[@]}"
    } >&2
    return 1
  fi
}

# --- hook input, tools and paths ---

# Reads the hook JSON from stdin into writtenFile and projectDir; fails when it names no file. The file need not
# exist: the validator's target function decides what a deleted file leads to, the same as for changed files.
readWrittenFile() {
  local hookInput
  hookInput="$(cat)"
  writtenFile="$(jq -r '.tool_input.file_path // empty' <<< "${hookInput}")"
  if [[ -z "${writtenFile}" ]] || ! projectDir="$(resolveProjectDir "${hookInput}")"; then
    return 1
  fi
  writtenFile="$(absolutePath "${writtenFile}" "${projectDir}")"
}

# Reads the changed files from stdin (one path per line) into changedTargets: once each target they lead to, so a
# target is validated once however many of its files changed. targetOf prints a file's target or fails; the other
# operands are the command line's, which must be empty. Fails when no file leads to a target.
readChangedTargets() {
  local targetOf="${1}" targets
  shift
  if (( $# > 0 )) || [[ -t 0 ]]; then
    failUsage
  fi
  requireCoreTools
  projectDir="$(resolveProjectDir "{}")" || return 1
  targets="$(targetsOfFilesOnStdin "${targetOf}" "${projectDir}")"
  if [[ -z "${targets}" ]]; then
    return 1
  fi
  targets="$(sort -u <<< "${targets}")"
  mapfile -t changedTargets <<< "${targets}"
}

targetsOfFilesOnStdin() {
  local targetOf="${1}" project="${2}" file
  while IFS= read -r file; do
    if [[ -n "${file}" ]]; then
      file="$(absolutePath "${file}" "${project}")"
      "${targetOf}" "${file}" "${project}" || true
    fi
  done
}

hasViolations() {
  (( ${#violations[@]} > 0 ))
}

requireCoreTools() {
  requireTool jq command -v jq
  requireTool "GNU realpath" realpath -s /
}

requireTool() {
  local tool="${1}"
  shift
  if ! "$@" > /dev/null 2>&1; then
    printf '%s requires %s; check skipped.\n' "${0##*/}" "${tool}" >&2
    exit "${EXIT_MISSING_DEPENDENCY}"
  fi
}

resolveProjectDir() {
  local hookInput="${1}" directory
  directory="${CLAUDE_PROJECT_DIR:-$(jq -r '.cwd // empty' <<< "${hookInput}")}" || return 1
  realpath -se -- "${directory:-${PWD}}" 2> /dev/null
}

absolutePath() {
  local path="${1}" baseDir="${2}"
  if [[ "${path}" != /* ]]; then
    path="${baseDir}/${path}"
  fi
  realpath -sm -- "${path}"
}

isWithin() {
  local path="${1}" ancestor="${2}"
  [[ "${path}" == "${ancestor}" || "${path}" == "${ancestor%/}/"* ]]
}

forEachLine() {
  local lines="${1}" line
  shift
  if [[ -z "${lines}" ]]; then
    return
  fi
  while IFS= read -r line; do
    "$@" "${line}"
  done <<< "${lines}"
}

# --- file text and frontmatter ---

normalizedText() {
  LC_ALL=C sed -e '1s/^\xEF\xBB\xBF//' -e 's/\r$//' "${1}"
}

# Prints the frontmatter or the body (part); fails for frontmatter that is missing or unclosed.
frontmatterPart() {
  awk -v part="${1}" -v delimiter="${FRONTMATTER_DELIMITER}" '
    NR == 1 && $0 == delimiter { inFrontmatter = 1; next }
    inFrontmatter && $0 == delimiter { inFrontmatter = 0; closed = 1; next }
    (inFrontmatter ? "frontmatter" : "body") == part { print }
    END { exit part == "frontmatter" && !closed }
  '
}

yamlToJson() {
  local version
  version="$(yq --version 2>&1)"
  if [[ "${version}" == *mikefarah* ]]; then
    yq -o=json '.'
  else
    yq '.'
  fi
}

isJsonObject() {
  jq -e 'type == "object"' <<< "${1}" > /dev/null 2>&1
}

# Prints the frontmatter of the text as JSON; fails when it is missing, unclosed, not YAML or not a mapping.
frontmatterJson() {
  local text="${1}" frontmatter json
  frontmatter="$(frontmatterPart frontmatter <<< "${text}")" || return 1
  json="$(yamlToJson <<< "${frontmatter}" 2> /dev/null)" || return 1
  isJsonObject "${json}" || return 1
  printf '%s\n' "${json}"
}

# --- violations ---

validateUnfoldedLines() {
  local source="${1}" text="${2}" foldedLines foldCount
  foldedLines="$(foldedLineNumbers <<< "${text}")"
  if [[ -n "${foldedLines}" ]]; then
    foldCount="$(wc -l <<< "${foldedLines}")"
    addViolation "${source} folds text over several lines (${foldCount} folded, first at line ${foldedLines%%$'\n'*}); keep each paragraph and list item on one line"
  fi
}

# Prints the number of each line that continues the paragraph or list item above it. Frontmatter, code blocks,
# headings, tables, quotes, HTML, link definitions, rules and lines after a hard break (two spaces or a backslash) are not folds.
foldedLineNumbers() {
  awk -v delimiter="${FRONTMATTER_DELIMITER}" '
    NR == 1 && $0 == delimiter { inFrontmatter = 1; next }
    inFrontmatter { inFrontmatter = ($0 != delimiter); next }
    /^[[:space:]]*(```|~~~)/ { inCodeBlock = !inCodeBlock; continuesText = 0; next }
    inCodeBlock { next }
    {
      isListItem = ($0 ~ /^[[:space:]]*([-*+]|[0-9]+[.)])[[:space:]]/)
      isRule = ($0 ~ /^[[:space:]]*(-{3,}|\*{3,}|_{3,}|={3,})[[:space:]]*$/)
      isText = ($0 ~ /[^[:space:]]/ && !isRule && $0 !~ /^[[:space:]]*(#|\||>|<|\[[^]]+\]:)/)
      if (isText && !isListItem && continuesText) print NR
      continuesText = (isText && $0 !~ /(  |\\)$/)
    }
  '
}

addViolation() {
  violations+=("${1}")
}
