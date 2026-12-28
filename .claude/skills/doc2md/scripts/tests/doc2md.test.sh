#!/usr/bin/env bash
# TESTS FOR doc2md.sh: RUN THE SCRIPT AGAINST FIXTURE FILES WITH A FAKE uvx ON PATH AND ASSERT EXIT CODES, OUTPUT AND FILES.
# Usage: doc2md.test.sh [testFunctionName...]   (no arguments runs every test*)
# Each test reads as given (sets caseDir) / when (sets exitStatus, stdoutText, stderrText) / then (asserts).
# testConvertsRealPdf uses the real uvx and markitdown, and skips itself when they are unavailable.
# shellcheck disable=SC2310 # predicates are meant to run in conditions

set -o errexit  # ABORT ON NON-ZERO EXIT STATUS
set -o nounset  # TREAT UNSET VARIABLES AS AN ERROR AND EXIT
set -o pipefail # DON'T HIDE ERRORS WITHIN PIPES

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/doc2md.sh"
readonly SCRIPT

readonly EXIT_SUCCESS=0
readonly EXIT_FAILURE=1
readonly EXIT_USAGE=2
readonly EXIT_MISSING_UVX=127
readonly EXIT_TERMINATED=143

readonly STUB_MARKDOWN="# Converted by stub"
readonly PROGRESS_INTERVAL_SECONDS=1
readonly SLOW_CONVERSION_SECONDS=2.5
readonly RUN_TIMEOUT_SECONDS=30
readonly REAL_CONVERSION_TIMEOUT_SECONDS=300
readonly ANSI_ESCAPE=$'\e['
readonly RED_ERROR_LABEL="${ANSI_ESCAPE}1;31mERROR"
readonly NEW_FILE_UMASK=022
readonly NEW_FILE_MODE=644

fixturesDir=""
stubBinDir=""
caseDir=""
stubArgsFile=""
runPid=""
hasLeftoverProcesses=false
exitStatus=0
stdoutText=""
stderrText=""
passCount=0
failCount=0
skipCount=0

main() {
  fixturesDir="$(mktemp -d)"
  trap 'rm -rf "${fixturesDir}"' EXIT
  stubBinDir="$(createUvxStub)"

  local testNames testName
  testNames="${*:-$(declare -F | awk '$3 ~ /^test/ { print $3 }')}"
  for testName in ${testNames}; do
    "${testName}"
  done

  printf '\n%s passed, %s failed, %s skipped\n' "${passCount}" "${failCount}" "${skipCount}"
  (( failCount == 0 ))
}

# --- fixture language (each given* works inside caseDir) ---

# The fake uvx records its arguments and writes UVX_STUB_MARKDOWN to the -o file after
# UVX_STUB_SLEEP seconds, then creates the directory UVX_STUB_CREATE_DIRECTORY if set, and
# exits with UVX_STUB_EXIT. Like markitdown's argparse, it rejects operands that start
# with '-'. Like uv, it passes TERM on to the running tool.
createUvxStub() {
  local binDir="${fixturesDir}/stub-bin"
  mkdir -p "${binDir}"
  cat > "${binDir}/uvx" << 'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" > "${UVX_STUB_ARGS_FILE}"
inputFile="${*: -3:1}"
markdownFile="${*: -1}"
if [[ "${inputFile}" == -* || "${markdownFile}" == -* ]]; then
  echo "markitdown: error: argument -o/--output: expected one argument" >&2
  exit 2
fi
trap 'kill $(jobs -p) 2> /dev/null; wait; exit 143' TERM
sleep "${UVX_STUB_SLEEP:-0}" &
wait "$!"
printf '%s' "${UVX_STUB_MARKDOWN-}" > "${markdownFile}"
if [[ -n "${UVX_STUB_CREATE_DIRECTORY-}" ]]; then
  mkdir -p "${UVX_STUB_CREATE_DIRECTORY}"
fi
exit "${UVX_STUB_EXIT:-0}"
STUB
  chmod +x "${binDir}/uvx"
  printf '%s\n' "${binDir}"
}

givenCase() {
  caseDir="${fixturesDir}/${1}"
  stubArgsFile="${caseDir}.uvx-args"
  mkdir -p "${caseDir}"
}

givenDocument() {
  local relativePath="${1}"
  addFile "${caseDir}/${relativePath}" "document bytes"
}

addFile() {
  local filePath="${1}" content="${2}"
  mkdir -p "${filePath%/*}"
  printf '%s\n' "${content}" > "${filePath}"
}

pathWithoutUvx() {
  local binDir="${fixturesDir}/path-without-uvx" pathDir
  mkdir -p "${binDir}"
  for pathDir in ${PATH//:/ }; do
    ln -s "${pathDir}"/* "${binDir}/" 2> /dev/null || true
  done
  rm -f "${binDir}/uvx"
  printf '%s\n' "${binDir}"
}

writeMinimalPdf() {
  local filePath="${1}" text="${2}"
  local stream="BT /F1 18 Tf 20 50 Td (${text}) Tj ET"
  local objects=(
    "<< /Type /Catalog /Pages 2 0 R >>"
    "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"
    "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 100] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>"
    "<< /Length ${#stream} >>"$'\n'"stream"$'\n'"${stream}"$'\n'"endstream"
    "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"
  )
  local pdf=$'%PDF-1.4\n' offsets="" index
  for index in "${!objects[@]}"; do
    printf -v offsets '%s%010d 00000 n \n' "${offsets}" "${#pdf}"
    pdf+="$(( index + 1 )) 0 obj"$'\n'"${objects[index]}"$'\n'"endobj"$'\n'
  done
  local xrefOffset="${#pdf}" objectCount=$(( ${#objects[@]} + 1 ))
  pdf+="xref"$'\n'"0 ${objectCount}"$'\n'"0000000000 65535 f "$'\n'"${offsets}"
  pdf+="trailer"$'\n'"<< /Size ${objectCount} /Root 1 0 R >>"$'\n'"startxref"$'\n'"${xrefOffset}"$'\n'"%%EOF"$'\n'
  printf '%s' "${pdf}" > "${filePath}"
}

isRealMarkitdownAvailable() {
  local version
  version="$(sed -n 's/^readonly MARKITDOWN_VERSION="\([^"]*\)".*/\1/p' "${SCRIPT}")"
  command -v uvx > /dev/null &&
    timeout "${REAL_CONVERSION_TIMEOUT_SECONDS}" uvx --system-certs --from "markitdown[pdf,docx,xlsx,xls]==${version}" \
      markitdown --version &> /dev/null
}

hasTerminalEmulation() {
  local scriptVersion
  scriptVersion="$(script --version 2>&1)" || true
  [[ "${scriptVersion}" == *util-linux* ]]
}

# --- running the script (each when* sets exitStatus, stdoutText and stderrText) ---

whenConverting() {
  whenConvertingWith "" "$@"
}

whenConvertingWith() {
  local stubSettings="${1}"
  shift
  # shellcheck disable=SC2086 # stubSettings holds space-separated NAME=value words.
  captureRun env PATH="${stubBinDir}:${PATH}" UVX_STUB_ARGS_FILE="${stubArgsFile}" \
    UVX_STUB_MARKDOWN="${STUB_MARKDOWN}" DOC2MD_PROGRESS_INTERVAL_SECONDS="${PROGRESS_INTERVAL_SECONDS}" \
    ${stubSettings} "${SCRIPT}" "$@"
}

whenConvertingWithPath() {
  local path="${1}"
  shift
  captureRun env PATH="${path}" "${SCRIPT}" "$@"
}

whenConvertingWithRealUvx() {
  startRun timeout "${REAL_CONVERSION_TIMEOUT_SECONDS}" "${SCRIPT}" "$@"
  finishRun
}

whenTerminatedDuringConversion() {
  startRun env PATH="${stubBinDir}:${PATH}" UVX_STUB_ARGS_FILE="${stubArgsFile}" \
    UVX_STUB_MARKDOWN="${STUB_MARKDOWN}" UVX_STUB_SLEEP="${RUN_TIMEOUT_SECONDS}" "${SCRIPT}" "$@"
  waitForFile "${stubArgsFile}"
  kill -TERM -- "${runPid}"
  finishRun
}

captureRun() {
  startRun timeout "${RUN_TIMEOUT_SECONDS}" "$@"
  finishRun
}

# Runs the command from caseDir as the leader of a new process group, with output going to
# files: a child that outlives the command can then neither hang the suite nor escape notice.
startRun() {
  (
    cd "${caseDir}"
    exec setsid "$@" > "${caseDir}.stdout" 2> "${caseDir}.stderr" < /dev/null
  ) &
  runPid="$!"
}

finishRun() {
  exitStatus=0
  wait "${runPid}" || exitStatus=$?
  hasLeftoverProcesses=false
  if kill -0 -- "-${runPid}" 2> /dev/null; then
    hasLeftoverProcesses=true
    kill -KILL -- "-${runPid}" 2> /dev/null || true
  fi
  stdoutText="$(< "${caseDir}.stdout")"
  stderrText="$(< "${caseDir}.stderr")"
}

waitForFile() {
  local filePath="${1}" attempt
  for (( attempt = 0; attempt < RUN_TIMEOUT_SECONDS * 10; attempt++ )); do
    if [[ -e "${filePath}" ]]; then
      return
    fi
    sleep 0.1
  done
}

whenConvertingWithOnlyStderrOnTerminal() {
  local command
  printf -v command 'cd %q && %q missing.pdf > %q' "${caseDir}" "${SCRIPT}" "${caseDir}.stdout"
  exitStatus=0
  stderrText="$(timeout "${RUN_TIMEOUT_SECONDS}" script -qec "${command}" /dev/null < /dev/null)" || exitStatus=$?
  stdoutText="$(< "${caseDir}.stdout")"
}

whenConvertingWithOnlyStdoutOnTerminal() {
  local command
  printf -v command 'cd %q && %q missing.pdf 2> %q' "${caseDir}" "${SCRIPT}" "${caseDir}.stderr"
  exitStatus=0
  stdoutText="$(timeout "${RUN_TIMEOUT_SECONDS}" script -qec "${command}" /dev/null < /dev/null)" || exitStatus=$?
  stderrText="$(< "${caseDir}.stderr")"
}

# --- assertions (labelled by the calling test* function) ---

thenSucceeds() {
  thenExits "${EXIT_SUCCESS}"
}

thenExits() {
  local expectedStatus="${1}" message
  shift
  for message in "$@"; do
    if [[ "${stderrText}" != *"${message}"* ]]; then
      fail "exit ${expectedStatus} with \"${message}\" on stderr"
      return
    fi
  done
  if (( exitStatus == expectedStatus )); then
    pass
  else
    fail "exit ${expectedStatus}"
  fi
}

thenPrints() {
  local message="${1}"
  if [[ "${stdoutText}" == *"${message}"* ]]; then
    pass
  else
    fail "\"${message}\" on stdout"
  fi
}

thenLastLineStartsWith() {
  local prefix="${1}" lastLine="${stdoutText##*$'\n'}"
  if [[ "${lastLine}" == "${prefix}"* ]]; then
    pass
  else
    fail "last stdout line to start with \"${prefix}\""
  fi
}

thenStderrHasNo() {
  local text="${1}"
  if [[ "${stderrText}" != *"${text}"* ]]; then
    pass
  else
    fail "no $(printf '%q' "${text}") on stderr"
  fi
}

thenFileContains() {
  local relativePath="${1}" expected="${2}"
  if [[ -f "${caseDir}/${relativePath}" && "$(< "${caseDir}/${relativePath}")" == *"${expected}"* ]]; then
    pass
  else
    fail "${relativePath} to contain \"${expected}\""
  fi
}

thenDirectoryIsEmpty() {
  local relativePath="${1}" entries
  if [[ -d "${caseDir}/${relativePath}" ]] && entries="$(ls -A -- "${caseDir}/${relativePath}")" && [[ -z "${entries}" ]]; then
    pass
  else
    fail "${relativePath} to be an empty directory"
  fi
}

thenFileIsAbsent() {
  local relativePath="${1}"
  if [[ ! -e "${caseDir}/${relativePath}" ]]; then
    pass
  else
    fail "no ${relativePath}"
  fi
}

thenFileHasMode() {
  local relativePath="${1}" expectedMode="${2}" fileWithMode
  if fileWithMode="$(find "${caseDir}/${relativePath}" -prune -perm "${expectedMode}")" && [[ -n "${fileWithMode}" ]]; then
    pass
  else
    fail "${relativePath} to have mode ${expectedMode}"
  fi
}

thenLeavesNoTemporaryFiles() {
  local leftovers
  leftovers="$(find "${caseDir}" -name '.doc2md.*')"
  if [[ -z "${leftovers}" ]]; then
    pass
  else
    fail "no temporary files, found: ${leftovers}"
  fi
}

thenLeavesNoRunningProcesses() {
  if [[ "${hasLeftoverProcesses}" == false ]]; then
    pass
  else
    fail "no processes left running after the script exits"
  fi
}

thenUvxPinsMarkitdownVersion() {
  local uvxArguments
  if grep -qE '^markitdown\[[a-z,]+\]==[0-9]+(\.[0-9]+)+$' "${stubArgsFile}"; then
    pass
  else
    # Only describes the failure, so a missing arguments file must not stop the suite.
    uvxArguments="$(tr '\n' ' ' < "${stubArgsFile}" || true)"
    fail "a pinned markitdown package, got: ${uvxArguments}"
  fi
}

pass() {
  passCount=$(( passCount + 1 ))
  printResult "PASS" ""
}

fail() {
  failCount=$(( failCount + 1 ))
  printResult "FAIL" ": expected ${1}, got exit ${exitStatus} with stdout:"$'\n'"${stdoutText}"$'\n'"stderr:"$'\n'"${stderrText}"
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
  printf '%s %s%s\n' "${verdict}" "${testName}" "${detail}"
}

# --- help and arguments ---

testPrintsHelp() {
  local helpOption
  givenCase "help"
  for helpOption in -h --help; do
    whenConverting "${helpOption}"
    thenSucceeds
    thenPrints "Exit status:"
  done
}

testRejectsMissingArguments() {
  givenCase "noArguments"
  whenConverting
  thenExits "${EXIT_USAGE}" "Invalid arguments" "Usage:" "Run 'doc2md.sh --help' for details."
  thenStderrHasNo "Exit status:"
}

testRejectsTooManyArguments() {
  givenCase "tooManyArguments"
  givenDocument "report.pdf"
  whenConverting report.pdf report.md extra.md
  thenExits "${EXIT_USAGE}" "Invalid arguments"
}

testRejectsEmptyInputArgument() {
  givenCase "emptyInputArgument"
  whenConverting ""
  thenExits "${EXIT_USAGE}" "Invalid arguments"
}

testRejectsInvalidProgressInterval() {
  givenCase "invalidProgressInterval"
  givenDocument "report.pdf"
  whenConvertingWith "DOC2MD_PROGRESS_INTERVAL_SECONDS=0" report.pdf
  thenExits "${EXIT_USAGE}" "DOC2MD_PROGRESS_INTERVAL_SECONDS must be a positive whole number"
}

# --- input validation ---

testRejectsMissingInputFile() {
  givenCase "missingInput"
  whenConverting missing.pdf
  thenExits "${EXIT_USAGE}" "Cannot read input file 'missing.pdf'"
}

testRejectsUnsupportedExtension() {
  givenCase "unsupportedExtension"
  givenDocument "notes.txt"
  whenConverting notes.txt
  thenExits "${EXIT_USAGE}" "Unsupported file extension for 'notes.txt'"
}

testRejectsFileWithoutExtension() {
  givenCase "withoutExtension"
  givenDocument "pdf"
  whenConverting pdf
  thenExits "${EXIT_USAGE}" "Unsupported file extension for 'pdf'"
}

testRejectsEmptyInputFile() {
  givenCase "emptyInput"
  touch "${caseDir}/empty.docx"
  whenConverting empty.docx
  thenExits "${EXIT_USAGE}" "Input file 'empty.docx' is empty"
}

testExitsWhenUvxMissing() {
  local path
  givenCase "missingUvx"
  givenDocument "report.pdf"
  path="$(pathWithoutUvx)"
  whenConvertingWithPath "${path}" report.pdf
  thenExits "${EXIT_MISSING_UVX}" "Cannot find 'uvx' on PATH"
}

# --- conversion and output paths ---

testWritesMarkdownNextToInputByDefault() {
  givenCase "defaultOutput"
  givenDocument "docs/Quarterly report.PDF"
  whenConverting "docs/Quarterly report.PDF"
  thenSucceeds
  thenFileContains "docs/Quarterly report.md" "${STUB_MARKDOWN}"
  thenPrints "Saved docs/Quarterly report.md"
}

testRunsPinnedMarkitdownVersion() {
  givenCase "pinnedVersion"
  givenDocument "budget.xlsx"
  whenConverting budget.xlsx
  thenUvxPinsMarkitdownVersion
}

testWritesExplicitOutputCreatingDirectories() {
  givenCase "explicitOutput"
  givenDocument "budget.xls"
  whenConverting budget.xls summaries/2026/budget.md
  thenSucceeds
  thenFileContains "summaries/2026/budget.md" "${STUB_MARKDOWN}"
}

testGivesNewOutputDefaultPermissions() {
  local savedUmask
  givenCase "outputPermissions"
  givenDocument "report.pdf"
  savedUmask="$(umask)"
  umask "${NEW_FILE_UMASK}"
  whenConverting report.pdf
  umask "${savedUmask}"
  thenSucceeds
  thenFileHasMode "report.md" "${NEW_FILE_MODE}"
}

testReplacesExistingOutput() {
  givenCase "replaceOutput"
  givenDocument "report.docx"
  addFile "${caseDir}/report.md" "old Markdown"
  whenConverting report.docx
  thenSucceeds
  thenFileContains "report.md" "${STUB_MARKDOWN}"
}

testRejectsOutputThatIsTheInput() {
  givenCase "outputIsInput"
  givenDocument "report.pdf"
  ln -s report.pdf "${caseDir}/link.md"
  whenConverting report.pdf link.md
  thenExits "${EXIT_USAGE}" "refers to the input file"
}

testWritesIntoCurrentDirectoryOutput() {
  givenCase "currentDirectoryOutput"
  givenDocument "shared/clean_code.pdf"
  whenConverting shared/clean_code.pdf .
  thenSucceeds
  thenFileContains "clean_code.md" "${STUB_MARKDOWN}"
  thenPrints "Saved ./clean_code.md"
}

testWritesIntoExistingDirectoryOutput() {
  givenCase "existingDirectoryOutput"
  givenDocument "docs/Report.v2.PDF"
  mkdir -p "${caseDir}/summaries"
  whenConverting docs/Report.v2.PDF summaries
  thenSucceeds
  thenFileContains "summaries/Report.v2.md" "${STUB_MARKDOWN}"
}

testCreatesDirectoryOutputEndingWithSlash() {
  givenCase "newDirectoryOutput"
  givenDocument "report.pdf"
  whenConverting report.pdf new/notes/
  thenSucceeds
  thenFileContains "new/notes/report.md" "${STUB_MARKDOWN}"
}

testRejectsDirectoryAtOutputFilePath() {
  givenCase "directoryAtOutputFile"
  givenDocument "report.pdf"
  mkdir -p "${caseDir}/out/report.md"
  whenConverting report.pdf out
  thenExits "${EXIT_USAGE}" "Output path 'out/report.md' points to a directory"
}

testRejectsOutputUnderRegularFile() {
  givenCase "outputUnderFile"
  givenDocument "report.pdf"
  whenConverting report.pdf report.pdf/report.md
  thenExits "${EXIT_USAGE}" "Cannot create output directory 'report.pdf'"
}

testRejectsReadOnlyOutputDirectory() {
  if (( EUID == 0 )); then
    skip "root can write to read-only directories"
    return
  fi
  givenCase "readOnlyOutput"
  givenDocument "report.pdf"
  mkdir -p "${caseDir}/locked"
  chmod 555 "${caseDir}/locked"
  whenConverting report.pdf locked/report.md
  chmod 755 "${caseDir}/locked"
  thenExits "${EXIT_USAGE}" "Cannot write to output directory 'locked'"
}

testConvertsInputStartingWithDash() {
  givenCase "dashInput"
  givenDocument "-report.pdf"
  whenConverting -report.pdf
  thenSucceeds
  thenFileContains "-report.md" "${STUB_MARKDOWN}"
}

testConvertsInputNamedLikeHelpOption() {
  givenCase "helpLikeName"
  givenDocument "--help.pdf"
  whenConverting --help.pdf
  thenSucceeds
  thenFileContains "--help.md" "${STUB_MARKDOWN}"
}

testWritesIntoOutputDirectoryStartingWithDash() {
  givenCase "dashOutputDirectory"
  givenDocument "report.pdf"
  whenConverting report.pdf -out/report.md
  thenSucceeds
  thenFileContains "-out/report.md" "${STUB_MARKDOWN}"
}

# --- failures keep existing output and leave no temporary files ---

testKeepsExistingOutputWhenConversionFails() {
  givenCase "conversionFails"
  givenDocument "report.pdf"
  addFile "${caseDir}/report.md" "old Markdown"
  whenConvertingWith "UVX_STUB_EXIT=3" report.pdf
  thenExits "${EXIT_FAILURE}" "Failed to convert 'report.pdf' (markitdown exited with status 3)"
  thenFileContains "report.md" "old Markdown"
  thenLeavesNoTemporaryFiles
}

testRejectsEmptyMarkdown() {
  givenCase "emptyMarkdown"
  givenDocument "scan.pdf"
  whenConvertingWith "UVX_STUB_MARKDOWN=" scan.pdf
  thenExits "${EXIT_FAILURE}" "Conversion produced empty Markdown for 'scan.pdf'"
  thenFileIsAbsent "scan.md"
  thenLeavesNoTemporaryFiles
}

testRemovesTemporaryFileWhenTerminated() {
  givenCase "terminated"
  givenDocument "report.pdf"
  whenTerminatedDuringConversion report.pdf
  thenExits "${EXIT_TERMINATED}"
  thenFileIsAbsent "report.md"
  thenLeavesNoTemporaryFiles
  thenLeavesNoRunningProcesses
}

testRechecksOutputPathAfterConversion() {
  givenCase "outputPathChanges"
  givenDocument "report.pdf"
  whenConvertingWith "UVX_STUB_CREATE_DIRECTORY=report.md" report.pdf
  thenExits "${EXIT_USAGE}" "Output path 'report.md' points to a directory"
  thenDirectoryIsEmpty "report.md"
  thenLeavesNoTemporaryFiles
}

# --- progress and error reporting ---

testReportsProgressDuringLongConversion() {
  givenCase "slowConversion"
  givenDocument "report.pdf"
  whenConvertingWith "UVX_STUB_SLEEP=${SLOW_CONVERSION_SECONDS}" report.pdf
  thenPrints "Converting report.pdf…"$'\n'"Still converting ("
}

testEndsWithSavedLineAndNoLeftoverProgress() {
  givenCase "savedLineLast"
  givenDocument "report.pdf"
  whenConvertingWith "UVX_STUB_SLEEP=${SLOW_CONVERSION_SECONDS}" report.pdf
  thenLastLineStartsWith "Saved report.md ("
  thenLeavesNoRunningProcesses
}

testColorsErrorLabelOnlyWhenStderrIsTerminal() {
  if ! hasTerminalEmulation; then
    skip "needs util-linux script to provide a terminal"
    return
  fi
  givenCase "colorOnlyOnTerminal"
  whenConvertingWithOnlyStderrOnTerminal
  thenExits "${EXIT_USAGE}" "[${RED_ERROR_LABEL}"
  whenConvertingWithOnlyStdoutOnTerminal
  thenExits "${EXIT_USAGE}" "[ERROR] Cannot read input file"
  thenStderrHasNo "${ANSI_ESCAPE}"
}

# --- real conversion (skips without uvx or a reachable or cached markitdown) ---

testConvertsRealPdf() {
  if ! isRealMarkitdownAvailable; then
    skip "real uvx and markitdown are unavailable (offline, uncached, or uvx missing)"
    return
  fi
  givenCase "realPdf"
  writeMinimalPdf "${caseDir}/hello.pdf" "Hello doc2md"
  whenConvertingWithRealUvx hello.pdf
  thenSucceeds
  thenFileContains "hello.md" "Hello doc2md"
}

main "$@"
