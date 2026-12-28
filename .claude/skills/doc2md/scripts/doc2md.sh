#!/usr/bin/env bash
# CONVERT A PDF, WORD, OR EXCEL DOCUMENT TO MARKDOWN WITH MARKITDOWN (SEE --help)
# shellcheck disable=SC2310 # predicates are meant to run in conditions

set -o errexit  # ABORT ON NON-ZERO EXIT STATUS
set -o nounset  # TREAT UNSET VARIABLES AS AN ERROR AND EXIT
set -o pipefail # DON'T HIDE ERRORS WITHIN PIPES

readonly MARKITDOWN_VERSION="0.1.10" # https://github.com/microsoft/markitdown/releases
readonly MARKITDOWN_PACKAGE="markitdown[pdf,docx,xlsx,xls]==${MARKITDOWN_VERSION}"
readonly DEFAULT_PROGRESS_INTERVAL_SECONDS=10
readonly PROGRESS_INTERVAL_SECONDS="${DOC2MD_PROGRESS_INTERVAL_SECONDS:-${DEFAULT_PROGRESS_INTERVAL_SECONDS}}"
SCRIPT_NAME="$(basename "$0")"
readonly SCRIPT_NAME
readonly TEMPORARY_FILE_TEMPLATE=".doc2md.XXXXXXXX"

readonly EXIT_FAILURE=1
readonly EXIT_USAGE=2
readonly EXIT_MISSING_UVX=127

# Temporary file of the running conversion, removed by cleanUp at exit.
temporaryOutputFile=""

usage() {
  synopsis
  cat << EOF

Convert a PDF (.pdf), Word (.docx), or Excel (.xlsx, .xls) file to Markdown
with markitdown ${MARKITDOWN_VERSION}, run through uvx. Extensions are case-insensitive.

Output:
  Without OUTPUT, the input extension is replaced with .md in the same
  directory (report.pdf -> report.md). When OUTPUT is an existing directory or
  ends with /, that file name is used inside it (report.pdf . -> ./report.md).
  Otherwise OUTPUT is the output file. Missing directories are created. The
  output file must not be a directory or the input file itself (symbolic and
  hard links included).
  Markdown is written to a temporary file next to the output file and moved
  into place only after a successful, non-empty conversion: an existing output
  file is then replaced, and is left untouched when the conversion fails.

Progress:
  Prints "Converting INPUT_FILE…", then "Still converting (Ns elapsed)…" every
  DOC2MD_PROGRESS_INTERVAL_SECONDS seconds (default ${DEFAULT_PROGRESS_INTERVAL_SECONDS}), then
  "Saved <output file> (Ns)". Errors go to stderr.

Requirements:
  uvx (from uv) on PATH. The first run downloads markitdown and needs access
  to a Python package index; later runs use the uv cache.

Options:
  -h, --help  Show this help and exit.

Exit status:
  0      Converted, or help shown.
  1      Conversion failed or produced empty Markdown.
  2      Invalid arguments, unreadable, empty, or unsupported input, or invalid
         output path.
  127    uvx not found on PATH.
  128+N  Interrupted by signal N, such as 143 for TERM.

Examples:
  ${SCRIPT_NAME} "Quarterly report.pdf"
  ${SCRIPT_NAME} budget.xlsx summaries/budget.md
  ${SCRIPT_NAME} /mnt/shared/clean_code.pdf .
EOF
}

synopsis() {
  cat << EOF
Usage: ${SCRIPT_NAME} INPUT_FILE [OUTPUT]
       ${SCRIPT_NAME} -h | --help
EOF
}

main() {
  if isHelpRequested "${1-}"; then
    usage
    exit 0
  fi
  validateArguments "$@"
  validateProgressInterval
  convertDocument "$@"
}

isHelpRequested() {
  [[ "${1}" == "-h" || "${1}" == "--help" ]]
}

validateArguments() {
  if (( $# < 1 || $# > 2 )) || [[ -z "${1}" ]]; then
    error "Invalid arguments. Provide an input file and optionally an output file"
    synopsis >&2
    printf "Run '%s --help' for details.\n" "${SCRIPT_NAME}" >&2
    exit "${EXIT_USAGE}"
  fi
}

validateProgressInterval() {
  if [[ ! "${PROGRESS_INTERVAL_SECONDS}" =~ ^[1-9][0-9]*$ ]]; then
    exitWithError "${EXIT_USAGE}" "DOC2MD_PROGRESS_INTERVAL_SECONDS must be a positive whole number, not '${PROGRESS_INTERVAL_SECONDS}'"
  fi
}

convertDocument() {
  local inputFile="${1}"
  local outputFile
  outputFile="$(outputPathFor "${inputFile}" "${2-}")"

  validateInputFile "${inputFile}"
  validateOutputPath "${inputFile}" "${outputFile}"
  requireUvx

  local outputDirectory
  outputDirectory="$(directoryOf "${outputFile}")"
  ensureDirectoryExists "${outputDirectory}"
  # Bash also runs this EXIT trap when HUP, INT, or TERM ends the script.
  trap cleanUp EXIT
  createTemporaryOutputFileIn "${outputDirectory}"

  local startTime="${SECONDS}"
  printf 'Converting %s…\n' "${inputFile}"
  reportProgress "${startTime}" &
  runMarkitdown "${inputFile}" "${temporaryOutputFile}"
  stopAllBackgroundJobs

  if [[ ! -s "${temporaryOutputFile}" ]]; then
    exitWithError "${EXIT_FAILURE}" "Conversion produced empty Markdown for '${inputFile}'"
  fi

  # A long conversion leaves time for the output path to change, so check it again.
  validateOutputPath "${inputFile}" "${outputFile}"
  applyDefaultFilePermissions "${temporaryOutputFile}"
  mv -f -- "${temporaryOutputFile}" "${outputFile}"
  temporaryOutputFile=""
  printf 'Saved %s (%ss)\n' "${outputFile}" "$((SECONDS - startTime))"
}

cleanUp() {
  stopAllBackgroundJobs
  if [[ -n "${temporaryOutputFile}" ]]; then
    rm -f -- "${temporaryOutputFile}"
  fi
}

outputPathFor() {
  local inputFile="${1}"
  local output="${2}"
  if [[ -z "${output}" ]]; then
    printf '%s.md' "${inputFile%.*}"
  elif isDirectoryPath "${output}"; then
    local inputName="${inputFile##*/}"
    printf '%s/%s.md' "${output%/}" "${inputName%.*}"
  else
    printf '%s' "${output}"
  fi
}

isDirectoryPath() {
  local path="${1}"
  [[ -d "${path}" || "${path}" == */ ]]
}

directoryOf() {
  local path="${1}"
  if [[ "${path}" != */* ]]; then
    printf '.'
    return
  fi
  local directory="${path%/*}"
  printf '%s' "${directory:-/}"
}

validateInputFile() {
  local inputFile="${1}"

  if [[ ! -f "${inputFile}" || ! -r "${inputFile}" ]]; then
    exitWithError "${EXIT_USAGE}" "Cannot read input file '${inputFile}'. Check the path and read permissions"
  fi

  if ! isSupportedDocument "${inputFile}"; then
    exitWithError "${EXIT_USAGE}" "Unsupported file extension for '${inputFile}'. Use a PDF, DOCX, XLSX, or XLS file"
  fi

  if [[ ! -s "${inputFile}" ]]; then
    exitWithError "${EXIT_USAGE}" "Input file '${inputFile}' is empty. Provide a file with content"
  fi
}

isSupportedDocument() {
  local fileName="${1##*/}"
  if [[ "${fileName}" != *.* ]]; then
    return 1
  fi
  local extension
  extension="$(printf '%s' "${fileName##*.}" | tr '[:upper:]' '[:lower:]')"
  case "${extension}" in
    pdf|docx|xlsx|xls) return 0 ;;
    *) return 1 ;;
  esac
}

validateOutputPath() {
  local inputFile="${1}"
  local outputFile="${2}"

  if [[ -d "${outputFile}" ]]; then
    exitWithError "${EXIT_USAGE}" "Output path '${outputFile}' points to a directory. Specify an output file path"
  fi

  if [[ "${outputFile}" -ef "${inputFile}" ]]; then
    exitWithError "${EXIT_USAGE}" "Output path '${outputFile}' refers to the input file. Choose a different output path"
  fi
}

ensureDirectoryExists() {
  local directory="${1}"
  if ! mkdir -p -- "${directory}" 2>/dev/null; then
    exitWithError "${EXIT_USAGE}" "Cannot create output directory '${directory}'. Check that no part of the path is a file and that it is writable"
  fi
}

createTemporaryOutputFileIn() {
  local directory="${1}"
  if ! temporaryOutputFile="$(mktemp -- "${directory}/${TEMPORARY_FILE_TEMPLATE}" 2>/dev/null)"; then
    exitWithError "${EXIT_USAGE}" "Cannot write to output directory '${directory}'. Check its write permissions"
  fi
}

# mktemp creates the file readable only by its owner; give it the mode of a newly created file.
applyDefaultFilePermissions() {
  local filePath="${1}"
  local currentUmask defaultFileMode
  currentUmask="$(umask)"
  defaultFileMode="$(printf '%o' "$(( 0666 & ~currentUmask ))")"
  chmod "${defaultFileMode}" -- "${filePath}"
}

requireUvx() {
  if ! command -v uvx &>/dev/null; then
    exitWithError "${EXIT_MISSING_UVX}" "Cannot find 'uvx' on PATH. Install uv from https://github.com/astral-sh/uv/releases and ensure 'uvx' is on PATH"
  fi
}

runMarkitdown() {
  local inputFile="${1}"
  local markdownFile="${2}"
  local conversionStatus=0 inputOperand outputOperand
  inputOperand="$(asOperand "${inputFile}")"
  outputOperand="$(asOperand "${markdownFile}")"

  # Run in the background and wait, so a signal to this script ends the wait at once and cleanUp stops uvx.
  uvx --system-certs --from "${MARKITDOWN_PACKAGE}" \
    markitdown "${inputOperand}" -o "${outputOperand}" &
  wait "$!" || conversionStatus="$?"

  if (( conversionStatus != 0 )); then
    exitWithError "${EXIT_FAILURE}" "Failed to convert '${inputFile}' (markitdown exited with status ${conversionStatus})"
  fi
}

# Prefix paths starting with '-' so markitdown does not parse them as options.
asOperand() {
  local path="${1}"
  if [[ "${path}" == -* ]]; then
    path="./${path}"
  fi
  printf '%s' "${path}"
}

reportProgress() {
  local startTime="${1}"
  trap stopAllBackgroundJobs EXIT

  while true; do
    sleep "${PROGRESS_INTERVAL_SECONDS}" &
    wait "$!"
    printf 'Still converting (%ss elapsed)…\n' "$((SECONDS - startTime))"
  done
}

# Uses the job table rather than saved PIDs, so a job started just before a signal is stopped too.
stopAllBackgroundJobs() {
  local pids
  pids="$(jobs -p)"
  if [[ -n "${pids}" ]]; then
    # shellcheck disable=SC2086 # pids holds one PID per line.
    kill ${pids} 2>/dev/null || true
    wait 2>/dev/null || true
  fi
}

exitWithError() {
  local exitStatus="${1}"
  local message="${2}"
  error "${message}"
  exit "${exitStatus}"
}

error() {
  local errorLabel="ERROR"
  if [[ -t 2 ]]; then
    errorLabel=$'\e[1;31m'"${errorLabel}"$'\e[0m'
  fi
  printf '[%s] %s\n' "${errorLabel}" "${1}" >&2
}

main "$@"
