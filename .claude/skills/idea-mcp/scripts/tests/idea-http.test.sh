#!/usr/bin/env bash
# TESTS FOR idea-http.sh: RUN THE SCRIPT AGAINST A FAKE MCP SERVER ON A LOCAL PORT AND ASSERT EXIT CODES AND OUTPUT.
# Usage: idea-http.test.sh [testFunctionName...]   (no arguments runs every test*)
# Each test reads as given (sets definitionsFile) / when (sets exitStatus, stdoutText, stderrText) / then (asserts).
# The fake server and its tools are in lib/fake-mcp-server.py. Requires python3, curl and jq.
# shellcheck disable=SC2312 # a failing command gives a text unlike the expected one and fails the assertion

set -o errexit  # ABORT ON NON-ZERO EXIT STATUS
set -o nounset  # TREAT UNSET VARIABLES AS AN ERROR AND EXIT
set -o pipefail # DON'T HIDE ERRORS WITHIN PIPES

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly TESTS_DIR
readonly SCRIPT_NAME="idea-http.sh"
readonly FAKE_SERVER="${TESTS_DIR}/lib/fake-mcp-server.py"

readonly EXIT_SUCCESS=0
readonly EXIT_TOOL_FAILED=1
readonly EXIT_USAGE=2
readonly EXIT_SERVER=3
readonly RUN_TIMEOUT_SECONDS=30
readonly SERVER_START_ATTEMPTS=50
readonly SERVER_START_PAUSE_SECONDS=0.1
readonly FAKE_SESSION_ID="fake-session"
readonly FAKE_SERVER_NAME_AND_VERSION="Fake MCP Server 1.2.3"
readonly OLDER_SERVER_NAME_AND_VERSION="Older Server 0.9"
readonly STOP_AFTER_NO_MATCH="STOP: ask the user to refresh the tool definitions before you try another way.
The tool may exist, but it cannot be looked up until then."
readonly STOP_BEFORE_USE_OF_SAVED_DEFINITION="STOP: ask the user to refresh the tool definitions before you go on."
readonly HOW_TO_SAVE="To save the definitions of all tools:
  1. The user sets \"Enable router-only mode for\" to \"ACP agents only\" under Settings | AI | MCP Server | Exposed Tools.
  2. You run: idea-http.sh save
  3. The user sets it back."
readonly WITHOUT_REFRESH="If the user declines or has already declined, or you are a subagent with no user to ask,"
readonly FALL_BACK_WITHOUT_REFRESH="${WITHOUT_REFRESH} fall back and say so."
readonly GO_ON_WITHOUT_REFRESH="${WITHOUT_REFRESH} go on with the saved definition and say so."
readonly SET_ROUTER_ONLY_BACK="If the user changed \"Enable router-only mode for\" for this, tell the user to set it back now."
# A request body of this size no longer fits into one program argument (128 KiB on Linux).
readonly LARGE_TEXT_LENGTH=200000
readonly MORE_THAN_SHOWN_OF_REJECTED_ARGUMENTS=1000
readonly ECHO_OF_Q_WITHOUT_TEXT='{"q": ""}'
# Port 1 is reserved and has no listener.
readonly UNREACHABLE_URL="http://127.0.0.1:1/stream"

fixturesDir=""
scriptCopy=""
definitionsFile=""
serverPid=""
serverUrl=""
exitStatus=0
stdoutText=""
stderrText=""
passCount=0
failCount=0

main() {
  fixturesDir="$(mktemp -d)"
  trap stopFakeServerAndRemoveFixtures EXIT
  copyScriptIntoScratchSkill
  startFakeServer
  givenNoSavedDefinitions "none"

  local testNames testName
  testNames="${*:-$(declare -F | awk '$3 ~ /^test/ { print $3 }')}"
  for testName in ${testNames}; do
    "${testName}"
  done

  printf '\n%s passed, %s failed\n' "${passCount}" "${failCount}"
  (( failCount == 0 ))
}

# The script saves definitions beside its own folder by default, so the tests run a copy in a scratch skill folder
# and can never write into the real one.
copyScriptIntoScratchSkill() {
  mkdir -p "${fixturesDir}/skill/scripts"
  cp "${TESTS_DIR}/../${SCRIPT_NAME}" "${fixturesDir}/skill/scripts/"
  scriptCopy="${fixturesDir}/skill/scripts/${SCRIPT_NAME}"
}

# --- the fake server ---

startFakeServer() {
  local portFile="${fixturesDir}/port" attempt
  python3 "${FAKE_SERVER}" "${fixturesDir}" &
  serverPid=$!
  for (( attempt = 0; attempt < SERVER_START_ATTEMPTS; attempt++ )); do
    if [[ -s "${portFile}" ]]; then
      serverUrl="http://127.0.0.1:$(< "${portFile}")"
      return
    fi
    sleep "${SERVER_START_PAUSE_SECONDS}"
  done
  echo "The fake MCP server did not start" >&2
  exit 1
}

stopFakeServerAndRemoveFixtures() {
  if [[ -n "${serverPid}" ]]; then
    kill "${serverPid}" 2> /dev/null || true
  fi
  rm -rf "${fixturesDir}"
}

closedSessions() {
  cat "${fixturesDir}/closed-sessions" 2> /dev/null || true
}

# --- running the script (sets exitStatus, stdoutText and stderrText) ---

whenRunning() {
  whenRunningWithInput "" "$@"
}

# Takes the text the script reads from standard input, then its arguments.
whenRunningWithInput() {
  local input="${1}"
  shift
  exitStatus=0
  timeout "${RUN_TIMEOUT_SECONDS}" "${scriptCopy}" "$@" \
    > "${fixturesDir}/stdout" 2> "${fixturesDir}/stderr" <<< "${input}" || exitStatus=$?
  stdoutText="$(< "${fixturesDir}/stdout")"
  stderrText="$(< "${fixturesDir}/stderr")"
}

whenRunningAgainstFakeServer() {
  whenRunningAgainstPath "/stream" "$@"
}

whenRunningAgainstPath() {
  local path="${1}"
  shift
  whenRunning --url "${serverUrl}${path}" --definitions "${definitionsFile}" "$@"
}

# --- fixture language ---

largeText() {
  textOfLength "${LARGE_TEXT_LENGTH}"
}

textOfLength() {
  printf '%*s' "${1}" "" | tr ' ' 'a'
}

# Takes curl or jq. Prints a folder to use as PATH, with the programs the script needs before it looks for the two,
# and without the one given.
pathWithout() {
  local missingProgram="${1}" programsDir="${fixturesDir}/no-${1}" program
  mkdir -p "${programsDir}"
  for program in timeout bash basename dirname curl jq; do
    if [[ "${program}" != "${missingProgram}" ]]; then
      ln -sf "$(command -v "${program}")" "${programsDir}/${program}"
    fi
  done
  printf '%s\n' "${programsDir}"
}

# Prints a folder to put first in PATH, with a curl that gives up after a second wherever the script sets a limit,
# so a server that never answers costs a test a second and not the script's own limit.
impatientCurlDir() {
  local curlDir="${fixturesDir}/impatient-curl" realCurl
  realCurl="$(command -v curl)"
  mkdir -p "${curlDir}"
  # shellcheck disable=SC2016 # the $names belong to the script that is written
  printf '%s\n' '#!/usr/bin/env bash' 'arguments=()' 'while (( $# > 0 )); do' \
    '  if [[ "$1" == "--max-time" ]]; then arguments+=("$1" 1); shift 2; else arguments+=("$1"); shift; fi' 'done' \
    "exec '${realCurl}' \"\${arguments[@]}\"" > "${curlDir}/curl"
  chmod +x "${curlDir}/curl"
  printf '%s\n' "${curlDir}"
}

# Starts a test with a definitions file of its own, which does not exist yet. Takes a name for its folder.
givenNoSavedDefinitions() {
  definitionsFile="${fixturesDir}/saved-${1}/tool-definitions.jsonl"
}

# An outdated definition of echo, and one of stream, which the fake server does not list. The first paragraph of
# the description of stream has no full stop.
givenSavedDefinitionsWithUnlistedTool() {
  givenSavedDefinitions "${1}" '{"name":"echo","description":"outdated"}' \
    '{"name":"stream","description":"Answers in pieces\n\nNever listed. Really.","inputSchema":{"properties":{"pace":{}}}}'
}

# Saved from the fake server as it is now. Takes a name for the folder and the saved definitions.
givenSavedDefinitions() {
  givenDefinitionsSavedFrom "${FAKE_SERVER_NAME_AND_VERSION}" "$@"
}

# Saved from a server that the fake one is not. Takes a name for the folder. Holds stream, which the fake server
# does not list.
givenDefinitionsSavedFromOlderServer() {
  givenDefinitionsSavedFrom "${OLDER_SERVER_NAME_AND_VERSION}" "${1}" '{"name":"stream"}'
}

# Takes the server they were saved from, a name for the folder and the saved definitions.
givenDefinitionsSavedFrom() {
  local savedFrom="${1}"
  givenNoSavedDefinitions "${2}"
  shift 2
  mkdir -p "$(dirname "${definitionsFile}")"
  jq -cn --arg server "${savedFrom}" '{savedFrom: $server}' > "${definitionsFile}"
  printf '%s\n' "$@" >> "${definitionsFile}"
}

savedDefinitionNames() {
  jq -r '.name // empty' "${definitionsFile}"
}

# --- expected messages ---

lines() {
  printf '%s\n' "$@"
}

noDefinitionsLine() {
  printf 'No definitions are saved in %s, so only the tools the server lists now are known.\n' "${definitionsFile}"
}

olderDefinitionsLine() {
  printf 'The definitions in %s were saved from %s, and the server is now %s, so a tool may have changed or be missing from them.\n' \
    "${definitionsFile}" "${OLDER_SERVER_NAME_AND_VERSION}" "${FAKE_SERVER_NAME_AND_VERSION}"
}

# The request to ask the user that follows a search without a match. Takes the line that says what is wrong with the
# saved definitions.
requestAfterNoMatch() {
  lines "${STOP_AFTER_NO_MATCH}" "${1}" "${HOW_TO_SAVE}" "${FALL_BACK_WITHOUT_REFRESH}"
}

# --- assertions (labelled by the calling test* function) ---

thenSucceeds() {
  thenExits "${EXIT_SUCCESS}"
}

# Also takes texts expected on stderr.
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
  thenSame "stdout" "${1}" "${stdoutText}"
}

thenStdoutContains() {
  if [[ "${stdoutText}" == *"${1}"* ]]; then
    pass
  else
    fail "\"${1}\" on stdout"
  fi
}

# Passes when the two texts are equal; the description says what they are.
thenSame() {
  local description="${1}" expected="${2}" actual="${3}"
  if [[ "${actual}" == "${expected}" ]]; then
    pass
  else
    fail "${description}:"$'\n'"${expected}"$'\n'"got:"$'\n'"${actual}"
  fi
}

thenStderrIs() {
  thenSame "standard error" "${1}" "${stderrText}"
}

thenDoesNotPrintSynopsis() {
  thenSame "synopsis" "" "$(grep "Usage:" <<< "${stderrText}" || true)"
}

pass() {
  passCount=$(( passCount + 1 ))
  printResult "PASS" ""
}

fail() {
  failCount=$(( failCount + 1 ))
  printResult "FAIL" ": expected ${1}, got exit ${exitStatus} with stdout:"$'\n'"${stdoutText}"$'\n'"stderr:"$'\n'"${stderrText}"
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
  for helpOption in -h --help; do
    whenRunning "${helpOption}"
    thenSucceeds
    thenStdoutContains "Exit status:"
  done
}

testPrintsHelpWhereverTheOptionStands() {
  whenRunning --url "${UNREACHABLE_URL}" --help
  thenSucceeds
  thenStdoutContains "Exit status:"
  whenRunning --url "${UNREACHABLE_URL}" list -h
  thenSucceeds
  thenStdoutContains "Exit status:"
}

testReportsMissingProgram() {
  local program path
  for program in curl jq; do
    path="$(pathWithout "${program}")"
    PATH="${path}" whenRunningAgainstFakeServer list
    thenExits "${EXIT_USAGE}" "${program} is required but not installed"
  done
}

testRejectsMissingCommand() {
  whenRunning
  thenExits "${EXIT_USAGE}" "Usage:"
}

testRejectsUnknownCommand() {
  whenRunningAgainstFakeServer remove echo
  thenExits "${EXIT_USAGE}" "Usage:"
}

testRejectsCommandWithoutItsTool() {
  whenRunningAgainstFakeServer describe
  thenExits "${EXIT_USAGE}" "Usage:"
  whenRunningAgainstFakeServer find
  thenExits "${EXIT_USAGE}" "Usage:"
  whenRunningAgainstFakeServer call
  thenExits "${EXIT_USAGE}" "Usage:"
}

testRejectsSurplusArguments() {
  whenRunningAgainstFakeServer list echo
  thenExits "${EXIT_USAGE}" "Usage:"
  whenRunningAgainstFakeServer save echo
  thenExits "${EXIT_USAGE}" "Usage:"
  whenRunningAgainstFakeServer projects echo
  thenExits "${EXIT_USAGE}" "Usage:"
  whenRunningAgainstFakeServer call echo '{}' surplus
  thenExits "${EXIT_USAGE}" "Usage:"
}

testRejectsOptionWithoutValue() {
  whenRunning --url
  thenExits "${EXIT_USAGE}" "--url needs a value"
  whenRunning --definitions
  thenExits "${EXIT_USAGE}" "--definitions needs a value"
}

testRejectsUnknownOption() {
  whenRunning --verbose yes list
  thenExits "${EXIT_USAGE}" "Unknown option --verbose"
}

# --- list ---

testListsToolNames() {
  whenRunningAgainstFakeServer list
  thenSucceeds
  thenPrints $'echo\nfail'
}

# --- projects ---

testPrintsPathOfEachOpenProject() {
  whenRunningAgainstFakeServer projects
  thenSucceeds
  thenPrints $'/work/first project\n/work/second'
  thenStderrIs ""
}

testProjectsPrintsNothingWhenNoProjectIsOpen() {
  whenRunningAgainstPath "/no-projects" projects
  thenSucceeds
  thenPrints ""
}

testProjectsReportsOpenProjectsWithoutPath() {
  whenRunningAgainstPath "/pathless-projects" projects
  thenExits "${EXIT_SERVER}" "The server did not name its open projects"
  thenPrints ""
}

testProjectsReportsAnswerThatDoesNotNameTheOpenProjects() {
  whenRunningAgainstPath "/unnamed-projects" projects
  thenExits "${EXIT_SERVER}" "The server did not name its open projects" "doesn't correspond to any open project."
  thenPrints ""
}

# --- find ---

testFindsToolByTextInNameWithFirstSentenceOfDescription() {
  whenRunningAgainstFakeServer find ECH
  thenSucceeds
  thenPrints "echo: Answers with its arguments (e.g. all)."
}

testFindsToolByTextInLowerCaseThatItsDefinitionHasCapitalised() {
  whenRunningAgainstFakeServer find "answers with"
  thenSucceeds
  thenPrints "echo: Answers with its arguments (e.g. all)."
}

testFindsToolByWordsThatLineBreakSeparates() {
  whenRunningAgainstFakeServer find "with its arguments"
  thenSucceeds
  thenPrints "echo: Answers with its arguments (e.g. all)."
  whenRunningAgainstFakeServer find "words to echo"
  thenPrints "echo: Answers with its arguments (e.g. all)."
}

testFindsToolWithoutDescriptionByNameOfParameter() {
  whenRunningAgainstFakeServer find codes
  thenSucceeds
  thenPrints "fail"
}

testFindsSavedToolThatServerDoesNotListWithFirstParagraphAsSentence() {
  givenSavedDefinitionsWithUnlistedTool "findSaved"
  whenRunningAgainstFakeServer find pace
  thenSucceeds
  thenPrints "stream: Answers in pieces"
}

testFindPrefersListedDefinitionToSavedOne() {
  givenSavedDefinitionsWithUnlistedTool "findListed"
  whenRunningAgainstFakeServer find outdated
  thenExits "${EXIT_SUCCESS}" 'No tool has "outdated" in its definition.'
  thenPrints ""
}

testFindDoesNotTakeTheSourceLineForTool() {
  givenSavedDefinitionsWithUnlistedTool "findSource"
  whenRunningAgainstFakeServer find "a"
  thenSucceeds
  thenPrints $'echo: Answers with its arguments (e.g. all).\nfail\nstream: Answers in pieces'
}

testFindRejectsEmptyText() {
  whenRunningAgainstFakeServer find ""
  thenExits "${EXIT_USAGE}" "TEXT is empty"
}

testFindSaysHowToSaveDefinitionsWhenToolMatchesAndNoneAreSaved() {
  givenNoSavedDefinitions "findNothingSaved"
  whenRunningAgainstFakeServer find echo
  thenSucceeds
  thenPrints "echo: Answers with its arguments (e.g. all)."
  thenStderrIs "$(lines "$(noDefinitionsLine)" "${HOW_TO_SAVE}")"
}

testFindAndDescribeSayToAskUserWhenNothingMatchesAndNoDefinitionsAreSaved() {
  givenNoSavedDefinitions "askUser"
  whenRunningAgainstFakeServer find pace
  thenSucceeds
  thenStderrIs "$(lines 'No tool has "pace" in its definition.' "$(requestAfterNoMatch "$(noDefinitionsLine)")")"
  whenRunningAgainstFakeServer describe stream
  thenExits "${EXIT_USAGE}"
  thenStderrIs "$(lines "No tool named stream is listed or saved." "$(requestAfterNoMatch "$(noDefinitionsLine)")")"
}

testFindWithoutMatchGivesNoSavingAdviceWhenDefinitionsAreSaved() {
  givenSavedDefinitionsWithUnlistedTool "findNoAdvice"
  whenRunningAgainstFakeServer find nowhere
  thenSucceeds
  thenStderrIs 'No tool has "nowhere" in its definition.'
}

# --- definitions saved from another server ---

testDescribeOfSavedToolSaysToAskUserWhenDefinitionsWereSavedFromAnotherServer() {
  givenDefinitionsSavedFromOlderServer "olderSaved"
  whenRunningAgainstFakeServer describe stream
  thenSucceeds
  thenSame "name" "stream" "$(jq -r '.name' <<< "${stdoutText}")"
  thenStderrIs "$(lines "${FAKE_SERVER_NAME_AND_VERSION} does not list stream now. This is its saved definition." \
    "${STOP_BEFORE_USE_OF_SAVED_DEFINITION}" "$(olderDefinitionsLine)" "${HOW_TO_SAVE}" "${GO_ON_WITHOUT_REFRESH}")"
}

testFindAndDescribeSayToAskUserWhenNothingMatchesAndDefinitionsWereSavedFromAnotherServer() {
  givenDefinitionsSavedFromOlderServer "olderWithoutMatch"
  whenRunningAgainstFakeServer find nowhere
  thenSucceeds
  thenStderrIs "$(lines 'No tool has "nowhere" in its definition.' "$(requestAfterNoMatch "$(olderDefinitionsLine)")")"
  whenRunningAgainstFakeServer describe picture
  thenExits "${EXIT_USAGE}"
  thenStderrIs "$(lines "No tool named picture is listed or saved." "$(requestAfterNoMatch "$(olderDefinitionsLine)")")"
}

# The server's own definition is printed, so the age of the saved ones does not matter.
testDescribeOfListedToolIgnoresDefinitionsSavedFromAnotherServer() {
  givenDefinitionsSavedFromOlderServer "olderListed"
  whenRunningAgainstFakeServer describe echo
  thenSucceeds
  thenStderrIs ""
}

# describe says it for the tool that the agent picks from the matches.
testFindDoesNotSayToAskUserWhenToolMatchesAndDefinitionsWereSavedFromAnotherServer() {
  givenDefinitionsSavedFromOlderServer "olderMatch"
  whenRunningAgainstFakeServer find stream
  thenSucceeds
  thenPrints "stream"
  thenStderrIs ""
}

testSaysToAskUserWhenDefinitionsDoNotSayWhereTheyWereSavedFrom() {
  givenNoSavedDefinitions "noSource"
  mkdir -p "$(dirname "${definitionsFile}")"
  printf '%s\n' '{"name":"stream"}' > "${definitionsFile}"
  whenRunningAgainstFakeServer describe stream
  thenExits "${EXIT_SUCCESS}" "STOP: ask the user" "were saved from an unknown server"
}

# --- describe ---

testDescribesListedTool() {
  whenRunningAgainstFakeServer describe fail
  thenSucceeds
  thenSame "definition" '{"name":"fail","inputSchema":{"type":"object","properties":{"detail":{},"codes":{"type":"array"}}}}' \
    "$(jq -c . <<< "${stdoutText}")"
}

testDescribesListedToolFromServerDespiteSavedDefinition() {
  givenSavedDefinitionsWithUnlistedTool "listed"
  whenRunningAgainstFakeServer describe echo
  thenSucceeds
  thenSame "name and required parameters" '["echo",["q"]]' "$(jq -c '[.name, .inputSchema.required]' <<< "${stdoutText}")"
  thenStderrIs ""
}

testDescribesUnlistedToolFromSavedDefinitionAndSaysSo() {
  givenSavedDefinitionsWithUnlistedTool "unlisted"
  whenRunningAgainstFakeServer describe stream
  thenSucceeds
  thenStderrIs "${FAKE_SERVER_NAME_AND_VERSION} does not list stream now. This is its saved definition."
  thenSame "name" "stream" "$(jq -r '.name' <<< "${stdoutText}")"
}

testDescribeRejectsEmptyTool() {
  whenRunningAgainstFakeServer describe ""
  thenExits "${EXIT_USAGE}" "TOOL is empty" "Usage:"
}

testRejectsDescribeOfToolNeitherListedNorSaved() {
  givenSavedDefinitionsWithUnlistedTool "otherSaved"
  whenRunningAgainstFakeServer describe picture
  thenExits "${EXIT_USAGE}"
  thenStderrIs "No tool named picture is listed or saved."
  thenPrints ""
}

testReportsSavedDefinitionsThatCannotBeRead() {
  givenSavedDefinitionsWithUnlistedTool "unreadable"
  chmod 000 "${definitionsFile}"
  whenRunningAgainstFakeServer describe stream
  thenExits "${EXIT_USAGE}" "Cannot read ${definitionsFile}"
  thenDoesNotPrintSynopsis
  whenRunningAgainstFakeServer save
  thenExits "${EXIT_USAGE}" "Cannot read ${definitionsFile}"
  chmod 644 "${definitionsFile}"
  thenSame "saved tools" $'echo\nstream' "$(savedDefinitionNames)"
}

testReportsSavedDefinitionsThatAreNotJson() {
  givenSavedDefinitions "damaged" 'not json'
  whenRunningAgainstFakeServer describe stream
  thenExits "${EXIT_USAGE}" "Cannot read ${definitionsFile}"
  whenRunningAgainstFakeServer find stream
  thenExits "${EXIT_USAGE}" "Cannot read ${definitionsFile}"
  whenRunningAgainstFakeServer save
  thenExits "${EXIT_USAGE}" "Cannot read ${definitionsFile}"
}

# --- save ---

testSavesDefinitionOfEachToolWithItsSource() {
  givenNoSavedDefinitions "definitions"
  whenRunningAgainstFakeServer save
  thenSucceeds
  thenSame "saved tools" $'echo\nfail' "$(savedDefinitionNames)"
  thenSame "source" "${FAKE_SERVER_NAME_AND_VERSION}" "$(jq -r '.savedFrom // empty' "${definitionsFile}")"
}

testSaveReportsToolCountAndFile() {
  givenNoSavedDefinitions "report"
  whenRunningAgainstFakeServer save
  thenPrints "$(lines "Saved 2 tools of ${FAKE_SERVER_NAME_AND_VERSION} in ${definitionsFile}" "${SET_ROUTER_ONLY_BACK}")"
}

testSaveReplacesOlderDefinitionsOfTheSameTools() {
  givenDefinitionsSavedFrom "${OLDER_SERVER_NAME_AND_VERSION}" "replaced" '{"name":"echo","description":"outdated"}'
  whenRunningAgainstFakeServer save
  thenSucceeds
  thenSame "saved tools" $'echo\nfail' "$(savedDefinitionNames)"
  thenSame "source" "Fake MCP Server 1.2.3" "$(jq -r '.savedFrom // empty' "${definitionsFile}")"
}

testSaveRefusesToDropSavedToolThatServerDoesNotList() {
  givenSavedDefinitionsWithUnlistedTool "dropped"
  whenRunningAgainstFakeServer save
  thenExits "${EXIT_USAGE}"
  thenStderrIs "$(lines "The server does not list these saved tools: stream." \
    "Ask the user whether \"Enable router-only mode for\" is set to \"ACP agents only\" now." \
    "If it is not, the user sets it and you run idea-http.sh save again." \
    "If the user confirms that it is, the server no longer has these tools:" \
    "delete ${definitionsFile} and run idea-http.sh save again.")"
  thenSame "saved tools" $'echo\nstream' "$(savedDefinitionNames)"
}

# A server with every tool behind its router would otherwise put a long list of names in front of the agent.
testSaveNamesOnlyFirstSavedToolsThatServerDoesNotList() {
  givenSavedDefinitions "manyDropped" '{"name":"a"}' '{"name":"b"}' '{"name":"c"}' '{"name":"d"}' '{"name":"e"}' \
    '{"name":"f"}' '{"name":"g"}'
  whenRunningAgainstFakeServer save
  thenExits "${EXIT_USAGE}" "The server does not list these saved tools: a, b, c, d, e and 2 more."
}

# Saved as they are, the definitions of the router alone would pass for those of every tool.
testSaveRefusesWhenServerListsRouterAlone() {
  givenNoSavedDefinitions "routerAlone"
  whenRunningAgainstPath "/router-alone" save
  thenExits "${EXIT_USAGE}"
  thenStderrIs "$(lines "The server lists no tool but execute_tool, so the others are still router-only." "${HOW_TO_SAVE}")"
  thenSame "definitions file" "missing" "$([[ -e "${definitionsFile}" ]] && echo "saved" || echo "missing")"
}

# A server with no tool behind its router lists the router too.
testSavesWhenServerListsRouterBesideOtherTools() {
  givenNoSavedDefinitions "withRouter"
  whenRunningAgainstPath "/with-router" save
  thenSucceeds
  thenSame "saved tools" $'echo\nfail\nexecute_tool' "$(savedDefinitionNames)"
}

# With saved definitions too, the router alone gets the steps, and not a list of every saved tool as one that is gone.
testSaveRefusesWithStepsWhenServerListsRouterAloneAndDefinitionsAreSaved() {
  givenSavedDefinitionsWithUnlistedTool "routerAloneSaved"
  whenRunningAgainstPath "/router-alone" save
  thenExits "${EXIT_USAGE}"
  thenStderrIs "$(lines "The server lists no tool but execute_tool, so the others are still router-only." "${HOW_TO_SAVE}")"
  thenSame "saved tools" $'echo\nstream' "$(savedDefinitionNames)"
}

testSaveWritesIntoReferencesBesideScriptsFolderByDefault() {
  whenRunning --url "${serverUrl}/stream" save
  thenSucceeds
  thenSame "saved tools" $'echo\nfail' "$(jq -r '.name // empty' "${fixturesDir}/skill/references/tool-definitions.jsonl")"
}

testSaveKeepsDefinitionsWhenNewOnesCannotBeWritten() {
  givenSavedDefinitions "unwritable" '{"name":"echo","description":"outdated"}'
  mkdir "${definitionsFile}.new"
  whenRunningAgainstFakeServer save
  thenExits "${EXIT_USAGE}" "Cannot write ${definitionsFile}"
  thenDoesNotPrintSynopsis
  thenSame "saved description" "outdated" "$(jq -r '.description // empty' "${definitionsFile}")"
}

testSaveKeepsDefinitionsWhenToolListIsRefused() {
  givenSavedDefinitionsWithUnlistedTool "kept"
  whenRunningAgainstPath "/no-list" save
  thenExits "${EXIT_SERVER}"
  thenSame "saved tools" $'echo\nstream' "$(savedDefinitionNames)"
}

testDescribesToolFromWhatSaveWrote() {
  givenNoSavedDefinitions "roundTrip"
  whenRunningAgainstFakeServer save
  whenRunningAgainstPath "/less" describe fail
  thenSucceeds
  thenStderrIs "${FAKE_SERVER_NAME_AND_VERSION} does not list fail now. This is its saved definition."
  thenSame "name" "fail" "$(jq -r '.name' <<< "${stdoutText}")"
}

# --- call ---

testCallPrintsAnswerOfToolGivenItsArguments() {
  whenRunningAgainstFakeServer call echo '{"q": "it'"'"'s \"quoted\"", "limit": 2}'
  thenSucceeds
  thenPrints '{"limit": 2, "q": "it'"'"'s \"quoted\""}'
}

testCallSendsEmptyArgumentsWhenLeftOut() {
  whenRunningAgainstFakeServer call echo
  thenSucceeds
  thenPrints '{}'
}

testCallRejectsEmptyTool() {
  whenRunningAgainstFakeServer call ""
  thenExits "${EXIT_USAGE}" "TOOL is empty" "Usage:"
}

testCallRejectsSeveralJsonObjectsAsArguments() {
  whenRunningAgainstFakeServer call echo '{"q": "one"} {"q": "two"}'
  thenExits "${EXIT_USAGE}" "ARGUMENTS is not a JSON object"
}

testCallShowsOnlyTheStartOfLargeArgumentsItRejects() {
  local text
  text="$(textOfLength "${MORE_THAN_SHOWN_OF_REJECTED_ARGUMENTS}")"
  whenRunningAgainstFakeServer call echo "[\"start${text}end\"]"
  thenExits "${EXIT_USAGE}" "ARGUMENTS is not a JSON object: [\"start"
  thenSame "end of the arguments on stderr" "" "$(grep -o "end\"\]" <<< "${stderrText}" || true)"
}

testCallRejectsEmptyArguments() {
  whenRunningAgainstFakeServer call echo ""
  thenExits "${EXIT_USAGE}" "ARGUMENTS is not a JSON object"
}

testCallSendsArgumentsTooLargeForOneProgramArgument() {
  local text
  text="$(largeText)"
  whenRunningWithInput "{\"q\": \"${text}\"}" --url "${serverUrl}/stream" --definitions "${definitionsFile}" call echo -
  thenSucceeds
  thenSame "length of the answer" "$(( LARGE_TEXT_LENGTH + ${#ECHO_OF_Q_WITHOUT_TEXT} ))" "${#stdoutText}"
}

testCallRejectsArgumentsFromStandardInputThatAreNotJsonObject() {
  whenRunningWithInput '["q"]' --url "${serverUrl}/stream" --definitions "${definitionsFile}" call echo -
  thenExits "${EXIT_USAGE}" "ARGUMENTS is not a JSON object"
}

testCallRejectsArgumentsThatAreNotJsonObject() {
  whenRunningAgainstFakeServer call echo '["q"]'
  thenExits "${EXIT_USAGE}" "ARGUMENTS is not a JSON object"
  whenRunningAgainstFakeServer call echo '--q text'
  thenExits "${EXIT_USAGE}" "ARGUMENTS is not a JSON object"
}

testCallReportsToolErrorOnStderr() {
  whenRunningAgainstFakeServer call fail
  thenExits "${EXIT_TOOL_FAILED}" "it broke"
  thenPrints ""
}

testCallPrintsContentThatIsNotTextAsJson() {
  whenRunningAgainstFakeServer call picture
  thenSucceeds
  thenPrints '{"type":"image","data":"AAAA","mimeType":"image/png"}'
}

testCallPrintsEveryPartOfAnswer() {
  whenRunningAgainstFakeServer call two-parts
  thenSucceeds
  thenPrints $'first\nsecond'
}

testCallPrintsStructuredContentOfAnswerWithoutOtherContent() {
  whenRunningAgainstFakeServer call structured
  thenSucceeds
  thenPrints '{"modules":["core"]}'
}

testCallReadsAnswerThatSpansSeveralLines() {
  whenRunningAgainstFakeServer call pretty
  thenSucceeds
  thenPrints "over several lines"
}

# A build or a test run can take longer than any limit the script could choose.
testCallWaitsForToolThatAnswersLate() {
  local curlDir
  curlDir="$(impatientCurlDir)"
  PATH="${curlDir}:${PATH}" whenRunningAgainstFakeServer call slow
  thenSucceeds
  thenPrints "answered late"
}

testCallReadsAnswerFromEventStream() {
  whenRunningAgainstFakeServer call stream
  thenSucceeds
  thenPrints "streamed"
}

# --- the server ---

testReportsRefusedRequest() {
  whenRunningAgainstFakeServer call refuse
  thenExits "${EXIT_SERVER}" "The server refused tools/call: refused on purpose"
}

testReportsRequestRefusedWithoutMessage() {
  whenRunningAgainstFakeServer call refuse-silently
  thenExits "${EXIT_SERVER}" 'The server refused tools/call: {"code":-32601}'
  thenPrints ""
}

testReportsRequestRefusedWithEmptyMessage() {
  whenRunningAgainstFakeServer call refuse-blankly
  thenExits "${EXIT_SERVER}" 'The server refused tools/call: {"code":-32000,"message":""}'
  thenPrints ""
}

testReportsAnswerThatIsNoReply() {
  whenRunningAgainstFakeServer call no-reply
  thenExits "${EXIT_SERVER}" "Unexpected answer to tools/call: <html>oops</html>"
  thenPrints ""
}

testOpensSessionWithServerThatAnswersOverSeveralLines() {
  whenRunningAgainstPath "/pretty-start" list
  thenSucceeds
  thenPrints $'echo\nfail'
}

testReportsToolListWithoutTools() {
  whenRunningAgainstPath "/no-tools" list
  thenExits "${EXIT_SERVER}" "gave no list of its tools"
  thenPrints ""
}

testReportsUnreachableServer() {
  whenRunning --url "${UNREACHABLE_URL}" list
  thenExits "${EXIT_SERVER}" "Cannot reach ${UNREACHABLE_URL}"
}

testReportsLostConnectionOnlyOnce() {
  whenRunningAgainstFakeServer call hang-up
  thenExits "${EXIT_SERVER}" "${serverUrl}/stream did not answer" "it may have run, so check before you call it again"
  thenSame "second error message" "" "$(grep "Unexpected answer" <<< "${stderrText}" || true)"
}

testReportsRefusedToolListForEveryCommandThatReadsIt() {
  local command
  for command in list "find echo" "describe echo" save; do
    # shellcheck disable=SC2086 # the command and its tool are two arguments
    whenRunningAgainstPath "/no-list" ${command}
    thenExits "${EXIT_SERVER}"
    thenStderrIs "The server refused tools/list: no list today"
    thenPrints ""
  done
}

testRefusesToolListInSeveralPages() {
  whenRunningAgainstPath "/paged" list
  thenExits "${EXIT_SERVER}" "lists its tools in several pages"
  thenPrints ""
}

# curl before 7.83 has no %header variable for --write-out, so this one refuses it.
testOpensSessionWithCurlThatCannotWriteOutHeaders() {
  local oldCurlDir="${fixturesDir}/old-curl" realCurl
  realCurl="$(command -v curl)"
  mkdir -p "${oldCurlDir}"
  # shellcheck disable=SC2016 # the $names belong to the script that is written
  printf '%s\n' '#!/usr/bin/env bash' 'if [[ "$*" == *%header* ]]; then exit 2; fi' \
    "exec '${realCurl}' \"\$@\"" > "${oldCurlDir}/curl"
  chmod +x "${oldCurlDir}/curl"
  PATH="${oldCurlDir}:${PATH}" whenRunningAgainstFakeServer list
  thenSucceeds
  thenPrints $'echo\nfail'
}

testReportsServerThatNeverAnswers() {
  local curlDir path
  curlDir="$(impatientCurlDir)"
  for path in /silent /silent-list; do
    PATH="${curlDir}:${PATH}" whenRunningAgainstPath "${path}" list
    thenExits "${EXIT_SERVER}" "${serverUrl}${path} did not answer"
  done
}

testReportsServerThatDoesNotSayItsNameAndVersion() {
  whenRunningAgainstPath "/no-server-info" list
  thenExits "${EXIT_SERVER}" "did not say its name and version"
  thenPrints ""
}

testReportsServerThatGivesNoSession() {
  whenRunningAgainstPath "/no-session" list
  thenExits "${EXIT_SERVER}" "gave no MCP session"
}

testClosesItsSession() {
  rm -f "${fixturesDir}/closed-sessions"
  whenRunningAgainstFakeServer list
  thenSucceeds
  thenSame "closed sessions" "${FAKE_SESSION_ID}" "$(closedSessions)"
}

testSucceedsWhenItsSessionCannotBeClosed() {
  local curlDir="${fixturesDir}/curl-that-cannot-close" realCurl
  realCurl="$(command -v curl)"
  mkdir -p "${curlDir}"
  # shellcheck disable=SC2016 # the $names belong to the script that is written
  printf '%s\n' '#!/usr/bin/env bash' 'if [[ " $* " == *" DELETE "* ]]; then exit 7; fi' \
    "exec '${realCurl}' \"\$@\"" > "${curlDir}/curl"
  chmod +x "${curlDir}/curl"
  PATH="${curlDir}:${PATH}" whenRunningAgainstFakeServer list
  thenSucceeds
  thenPrints $'echo\nfail'
}

testClosesItsSessionAfterToolError() {
  rm -f "${fixturesDir}/closed-sessions"
  whenRunningAgainstFakeServer call fail
  thenSame "closed sessions" "${FAKE_SESSION_ID}" "$(closedSessions)"
}

main "$@"
