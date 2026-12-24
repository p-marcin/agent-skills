#!/usr/bin/env bash
# LIST, FIND, DESCRIBE, CALL OR SAVE THE TOOLS OF THE IDE'S MCP SERVER OVER HTTP (SEE --help)
# shellcheck disable=SC2310 # predicates and lookups are meant to run in conditions and handle their own failures

set -o errexit  # ABORT ON NON-ZERO EXIT STATUS
set -o nounset  # TREAT UNSET VARIABLES AS AN ERROR AND EXIT
set -o pipefail # DON'T HIDE ERRORS WITHIN PIPES

SCRIPT_NAME="$(basename "$0")"
readonly SCRIPT_NAME
readonly DEFAULT_URL="http://127.0.0.1:64342/stream"
readonly PROTOCOL_VERSION="2025-06-18"
readonly CONNECT_TIMEOUT_SECONDS=10
# For the requests that no tool answers: the start and the end of the session, and the tool list.
readonly SERVER_ANSWER_TIMEOUT_SECONDS=60
readonly EXIT_TOOL_FAILED=1
readonly EXIT_USAGE=2
readonly EXIT_SERVER=3
# The exit statuses of curl that say no connection was made, so the server received nothing.
readonly CURL_COULD_NOT_RESOLVE_HOST=6
readonly CURL_COULD_NOT_CONNECT=7
readonly NO_ARGUMENTS="{}"
readonly ARGUMENTS_FROM_STDIN="-"
readonly ROUTER_TOOL="execute_tool"
readonly MAX_NAMED_TOOLS=5
readonly MAX_SHOWN_ARGUMENT_LENGTH=200
# No project has this path, so the server refuses it, and its refusal ends with the open projects as JSON.
readonly NO_PROJECT_PATH="/no-open-project-has-this-path"
readonly OPEN_PROJECTS_FILTER='
  (capture("Currently open projects: (?<projects>\\{.*\\})").projects // error("no projects")) | fromjson
  | .projects[] | (.path // error("no path"))
'
readonly REQUEST_HEADERS=(-H "Content-Type: application/json" -H "Accept: application/json, text/event-stream")
# A sentence ends at a full stop before a capital letter or at the end of the paragraph, so "e.g. this" does not end one.
# The search text is matched against every word of a definition, with line breaks read as spaces.
# shellcheck disable=SC2016 # the $names belong to jq
readonly MATCHING_TOOLS_FILTER='
  def firstSentence:
    [splits("\n\\s*\n") | gsub("\\s+"; " ") | gsub("^ | $"; "") | select(length > 0)][0] // ""
    | (capture("^(?<sentence>.*?\\.)( [A-Z]|$)").sentence // .);
  def searchable:
    [.. | strings, (objects | keys_unsorted[])] | join(" ") | gsub("\\s+"; " ") | ascii_downcase;
  select(searchable | contains($text | gsub("\\s+"; " ") | ascii_downcase))
  | [.name, (.description // "" | firstSentence | select(length > 0))] | join(": ")
'

serverUrl="${DEFAULT_URL}"
definitionsFile="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/references/tool-definitions.jsonl"
sessionId=""
serverNameAndVersion=""

usage() {
  synopsis
  cat << EOF

Talk to the MCP server of a running JetBrains IDE over HTTP: to call its
tools from a session that has none of them, to find and describe the
tools that the server does not list, and to see which projects are open.

Commands:
  list           Print the name of each tool the server lists, one per line.
  find TEXT      Print the name and the first sentence of the description of
                 each tool that has TEXT anywhere in its definition, whatever
                 the case of the letters. Searches the tools the server lists
                 and the saved ones.
  describe TOOL  Print the definition of a tool as JSON: its description and
                 its schemas, which name the required parameters. For a tool
                 the server does not list now, print the saved definition,
                 and say so on stderr.
  call TOOL [ARGUMENTS]
                 Call a listed tool and print its answer.
                 ARGUMENTS is a JSON object, ${NO_ARGUMENTS} when left out. Pass ${ARGUMENTS_FROM_STDIN} to
                 read it from standard input, which has no size limit.
  projects       Print the root folder of each project that is open in the
                 IDE, one per line: the values that projectPath takes.
  save           Save the definitions of the tools the server lists now, for
                 the time when it lists fewer. Refuses when the server lists
                 no tool but ${ROUTER_TOOL}, or not every saved tool, and says
                 what to do then.

find and describe say on stderr to stop and ask the user for a refresh of
the saved definitions, and how to do it:
  - when they match no tool, and no definitions are saved or they were
    saved from another version of the server;
  - when describe prints a definition saved from another version.
find also says how to save them when it matches a tool and none are saved.

Options:
  --url URL           The server's address. Default: ${DEFAULT_URL}
  --definitions FILE  Where the definitions are saved. Default:
                      references/tool-definitions.jsonl, beside the folder
                      of this script.
  -h, --help          Show this help and exit.

Requires curl and jq.

Exit status:
  0  Done, or help shown.
  ${EXIT_TOOL_FAILED}  The tool ran and answered with an error; its message is on stderr.
  ${EXIT_USAGE}  Invalid arguments, an empty TEXT or TOOL, describe of a tool that is
     neither listed nor saved (find without a match is no error), save
     while the server lists too few tools, a definitions file that cannot
     be read or written, or a missing program.
  ${EXIT_SERVER}  The server cannot be reached, or the connection was lost or the answer
     took too long (a called tool may then have run), it refused the
     request, it lists its tools in several pages, which this script does
     not read, or it did not say its name and version, its tools or its
     open projects.
EOF
}

synopsis() {
  cat << EOF
Usage: ${SCRIPT_NAME} [OPTIONS] list
       ${SCRIPT_NAME} [OPTIONS] find TEXT
       ${SCRIPT_NAME} [OPTIONS] describe TOOL
       ${SCRIPT_NAME} [OPTIONS] call TOOL [ARGUMENTS]
       ${SCRIPT_NAME} [OPTIONS] projects
       ${SCRIPT_NAME} [OPTIONS] save
       ${SCRIPT_NAME} -h | --help
EOF
}

main() {
  local argument
  for argument in "$@"; do
    if [[ "${argument}" == "-h" || "${argument}" == "--help" ]]; then
      usage
      exit 0
    fi
  done
  while [[ "${1-}" == --* ]]; do
    (( $# >= 2 )) || exitWithUsageError "${1} needs a value"
    case "${1}" in
      --url) serverUrl="${2}" ;;
      --definitions) definitionsFile="${2}" ;;
      *) exitWithUsageError "Unknown option ${1}" ;;
    esac
    shift 2
  done
  requireProgram curl
  requireProgram jq

  local command="${1-}"
  shift || true
  case "${command}:$#" in
    list:0) listTools ;;
    find:1) findTools "$@" ;;
    describe:1) describeTool "$@" ;;
    call:1 | call:2) callTool "$@" ;;
    projects:0) listOpenProjects ;;
    save:0) saveDefinitions ;;
    *) exitWithUsageError "Invalid arguments" ;;
  esac
}

listTools() {
  local listed
  openSession
  listed="$(listedTools)"
  jq -r '.tools[].name' <<< "${listed}"
}

findTools() {
  local text="${1}" listed known matches
  [[ -n "${text}" ]] || exitWithUsageError "TEXT is empty"
  openSession
  listed="$(listedTools)"
  known="$(knownTools "${listed}")"
  matches="$(jq -r --arg text "${text}" "${MATCHING_TOOLS_FILTER}" <<< "${known}")"
  if [[ -z "${matches}" ]]; then
    printf 'No tool has "%s" in its definition.\n' "${text}" >&2
    sayToAskUserAfterNoMatch
    return
  fi
  warnIfNoDefinitionsAreSaved
  printf '%s\n' "${matches}"
}

# The server has no tool that lists the open projects. It names them only when it refuses a project path, and it
# refuses that path before it reads the command, so the router is asked to run nothing in no project.
listOpenProjects() {
  local params answer refusal
  params="$(jq -cn --arg router "${ROUTER_TOOL}" --arg path "${NO_PROJECT_PATH}" \
    '{name: $router, arguments: {command: "", projectPath: $path}}')"
  openSession
  answer="$(request "tools/call" "${params}")"
  local projectPaths
  refusal="$(answerContent "${answer}")"
  projectPaths="$(jq -Rsr "${OPEN_PROJECTS_FILTER}" <<< "${refusal}" 2> /dev/null)" \
    || exitWithServerError "The server did not name its open projects. It answered: ${refusal}"
  if [[ -n "${projectPaths}" ]]; then
    printf '%s\n' "${projectPaths}"
  fi
}

# Prints the definition of each listed tool, then of each saved tool that is not listed, one per line.
knownTools() {
  local listed="${1}" savedFile="/dev/null"
  if [[ -e "${definitionsFile}" ]]; then
    savedFile="${definitionsFile}"
  fi
  jq -c --slurpfile saved "${savedFile}" '
      (.tools | map(.name)) as $listed
      | .tools[], ($saved[] | select(has("name") and (.name | IN($listed[]) | not)))
    ' <<< "${listed}" || exitBecauseDefinitionsAreUnreadable
}

describeTool() {
  local tool="${1}" listed definition
  [[ -n "${tool}" ]] || exitWithUsageError "TOOL is empty"
  openSession
  listed="$(listedTools)"
  definition="$(jq --arg tool "${tool}" '.tools[] | select(.name == $tool)' <<< "${listed}")"
  if [[ -n "${definition}" ]]; then
    printf '%s\n' "${definition}"
    return
  fi
  definition="$(savedDefinition "${tool}")"
  if [[ -z "${definition}" ]]; then
    printf 'No tool named %s is listed or saved.\n' "${tool}" >&2
    sayToAskUserAfterNoMatch
    exit "${EXIT_USAGE}"
  fi
  printf '%s does not list %s now. This is its saved definition.\n' "${serverNameAndVersion}" "${tool}" >&2
  printf '%s\n' "${definition}"
  sayToAskUserBeforeUseOfSavedDefinition
}

# Prints nothing when no definitions are saved, or none of the tool.
savedDefinition() {
  local tool="${1}"
  [[ -e "${definitionsFile}" ]] || return 0
  jq --arg tool "${tool}" 'select(.name == $tool)' "${definitionsFile}" || exitBecauseDefinitionsAreUnreadable
}

# The reader is an agent that is about to pick another way, so the texts say what to do and not only what is wrong.
sayToAskUserAfterNoMatch() {
  sayToAskUserUnlessDefinitionsAreCurrent "fall back" \
    "STOP: ask the user to refresh the tool definitions before you try another way." \
    "The tool may exist, but it cannot be looked up until then."
}

sayToAskUserBeforeUseOfSavedDefinition() {
  sayToAskUserUnlessDefinitionsAreCurrent "go on with the saved definition" \
    "STOP: ask the user to refresh the tool definitions before you go on."
}

# Takes what to do without a refresh, and the first lines of the request. A second request in a session, or one that
# nobody can answer, would only hold the agent up, so the last line covers them.
sayToAskUserUnlessDefinitionsAreCurrent() {
  local withoutRefresh="${1}" problem
  shift
  problem="$(problemWithSavedDefinitions)"
  [[ -n "${problem}" ]] || return 0
  printf '%s\n' "$@" "${problem}" >&2
  explainHowToSaveDefinitions >&2
  printf 'If the user declines or has already declined, or you are a subagent with no user to ask, %s and say so.\n' \
    "${withoutRefresh}" >&2
}

# Without saved definitions, only the tools the server lists now can be found and described.
warnIfNoDefinitionsAreSaved() {
  [[ ! -e "${definitionsFile}" ]] || return 0
  problemWithSavedDefinitions >&2
  explainHowToSaveDefinitions >&2
}

# Prints nothing when the definitions were saved from the server as it is now. An update of the IDE can add, remove
# or change tools, which the saved definitions then describe wrongly.
problemWithSavedDefinitions() {
  local savedFrom
  if [[ ! -e "${definitionsFile}" ]]; then
    printf 'No definitions are saved in %s, so only the tools the server lists now are known.\n' "${definitionsFile}"
    return
  fi
  savedFrom="$(jq -rn '[inputs | .savedFrom // empty][0] // empty' "${definitionsFile}")" || exitBecauseDefinitionsAreUnreadable
  [[ "${savedFrom}" != "${serverNameAndVersion}" ]] || return 0
  printf 'The definitions in %s were saved from %s, and the server is now %s, so a tool may have changed or be missing from them.\n' \
    "${definitionsFile}" "${savedFrom:-an unknown server}" "${serverNameAndVersion}"
}

# Router-only mode then no longer covers this script, which is no ACP agent, so the server lists every tool to it.
explainHowToSaveDefinitions() {
  cat << EOF
To save the definitions of all tools:
  1. The user sets "Enable router-only mode for" to "ACP agents only" under Settings | AI | MCP Server | Exposed Tools.
  2. You run: ${SCRIPT_NAME} save
  3. The user sets it back.
EOF
}

exitBecauseDefinitionsAreUnreadable() {
  exitWithError "Cannot read ${definitionsFile}. Delete it and run ${SCRIPT_NAME} save again."
}

saveDefinitions() {
  local listed definitions toolCount
  openSession
  listed="$(listedTools)"
  refuseToSaveRouterAlone "${listed}"
  refuseToDropSavedTools "${listed}"
  definitions="$(jq -c --arg server "${serverNameAndVersion}" '{savedFrom: $server}, .tools[]' <<< "${listed}")"
  writeDefinitions "${definitions}" || exitWithError "Cannot write ${definitionsFile}"
  toolCount="$(jq '.tools | length' <<< "${listed}")"
  printf 'Saved %s tools of %s in %s\n' "${toolCount}" "${serverNameAndVersion}" "${definitionsFile}"
  printf 'If the user changed "Enable router-only mode for" for this, tell the user to set it back now.\n'
}

# Saved as they are, the definitions of the router alone would pass for those of every tool.
refuseToSaveRouterAlone() {
  local listed="${1}" howToSave
  if jq -e --arg router "${ROUTER_TOOL}" '.tools | all(.name == $router)' <<< "${listed}" > /dev/null; then
    howToSave="$(explainHowToSaveDefinitions)"
    exitWithError "The server lists no tool but ${ROUTER_TOOL}, so the others are still router-only." "${howToSave}"
  fi
}

# A server lists fewer tools while some are router-only, and saving that list would lose the definitions of the others.
# Only the first names are printed, because the definitions are saved to keep them out of the agent's context.
refuseToDropSavedTools() {
  local listed="${1}" droppedTools
  [[ -e "${definitionsFile}" ]] || return 0
  droppedTools="$(jq -r --slurpfile saved "${definitionsFile}" --argjson max "${MAX_NAMED_TOOLS}" '
      ([$saved[] | .name // empty] - [.tools[].name]) as $dropped
      | ($dropped | length - $max) as $unnamed
      | ($dropped[:$max] | join(", ")) + (if $unnamed > 0 then " and \($unnamed) more" else "" end)
    ' <<< "${listed}")" || exitBecauseDefinitionsAreUnreadable
  [[ -n "${droppedTools}" ]] || return 0
  exitWithError "The server does not list these saved tools: ${droppedTools}." \
    "Ask the user whether \"Enable router-only mode for\" is set to \"ACP agents only\" now." \
    "If it is not, the user sets it and you run ${SCRIPT_NAME} save again." \
    "If the user confirms that it is, the server no longer has these tools:" \
    "delete ${definitionsFile} and run ${SCRIPT_NAME} save again."
}

# Writes beside the saved file and then moves the new one over it, so a failed write leaves the saved one whole.
writeDefinitions() {
  local definitions="${1}"
  mkdir -p "$(dirname "${definitionsFile}")" \
    && printf '%s\n' "${definitions}" > "${definitionsFile}.new" \
    && mv "${definitionsFile}.new" "${definitionsFile}"
}

callTool() {
  local tool="${1}" arguments="${2-${NO_ARGUMENTS}}" params answer
  [[ -n "${tool}" ]] || exitWithUsageError "TOOL is empty"
  if [[ "${arguments}" == "${ARGUMENTS_FROM_STDIN}" ]]; then
    arguments="$(cat)"
  fi
  # Read as a list, so that two objects in a row do not become two requests.
  params="$(jq -cs --arg tool "${tool}" 'select(length == 1) | {name: $tool, arguments: (.[0] | objects)}' \
    <<< "${arguments}" 2> /dev/null || true)"
  [[ -n "${params}" ]] || exitWithUsageError "ARGUMENTS is not a JSON object: ${arguments:0:${MAX_SHOWN_ARGUMENT_LENGTH}}"

  openSession
  answer="$(request "tools/call" "${params}")"
  if isToolError "${answer}"; then
    answerContent "${answer}" >&2
    exit "${EXIT_TOOL_FAILED}"
  fi
  answerContent "${answer}"
}

isToolError() {
  jq -e '.isError == true' <<< "${1}" > /dev/null
}

# Prints the text of an answer, and any other content, such as an image, as JSON. An answer without content may
# still hold structured content, which is then printed as JSON.
answerContent() {
  jq -r 'if (.content // []) == [] then .structuredContent | values | tojson
    else .content[] | if .type == "text" then .text else tojson end end' <<< "${1}"
}

# Prints the answer to tools/list. A list in several pages would look complete while it is not, so it is refused.
listedTools() {
  local listed
  # errexit is off inside the command substitutions that call this function, so a failed request has to end it here.
  listed="$(request "tools/list" "{}" --max-time "${SERVER_ANSWER_TIMEOUT_SECONDS}")" || exit
  if ! jq -e '.tools | type == "array"' <<< "${listed}" > /dev/null; then
    exitWithServerError "${serverUrl} gave no list of its tools: ${listed}"
  fi
  if jq -e 'has("nextCursor")' <<< "${listed}" > /dev/null; then
    exitWithServerError "The server lists its tools in several pages, which ${SCRIPT_NAME} does not read"
  fi
  printf '%s\n' "${listed}"
}

# Starts an MCP session that lasts until the script exits.
openSession() {
  local clientInfo initialize answer body
  clientInfo="$(jq -cn --arg version "${PROTOCOL_VERSION}" --arg name "${SCRIPT_NAME}" \
    '{protocolVersion: $version, capabilities: {}, clientInfo: {name: $name, version: "1"}}')"
  initialize="$(message "initialize" "${clientInfo}" 0)"
  # --include prints the headers before the body in every version of curl; the %header variable needs 7.83.
  answer="$(post "${initialize}" --max-time "${SERVER_ANSWER_TIMEOUT_SECONDS}" --include)"
  sessionId="$(headerValue "mcp-session-id" "${answer}")"
  [[ -n "${sessionId}" ]] || exitWithServerError "${serverUrl} gave no MCP session. Is it the IDE's MCP server?"
  trap closeSession EXIT
  body="$(withoutHeaders "${answer}")"
  body="$(replyTo 0 "${body}")"
  # The saved definitions are compared with this text, so a server without it would pass for every other one.
  serverNameAndVersion="$(jq -r '.result.serverInfo | select(.name and .version) | "\(.name) \(.version)"' <<< "${body}")"
  [[ -n "${serverNameAndVersion}" ]] || exitWithServerError "${serverUrl} did not say its name and version"
  post '{"jsonrpc":"2.0","method":"notifications/initialized"}' --max-time "${SERVER_ANSWER_TIMEOUT_SECONDS}" --output /dev/null
}

# Takes the name of a header in lower case, and a response with its headers. Prints nothing without that header.
headerValue() {
  local name="${1}" response="${2}"
  awk -v name="${name}" '
    tolower($0) ~ "^" name ":" {
      sub(/^[^:]*:[ \t]*/, "")
      sub(/[ \t\r]*$/, "")
      print
      exit
    }' <<< "${response}"
}

# Takes a response with its headers, which end at the first empty line.
withoutHeaders() {
  awk 'isBody { print } /^\r?$/ { isBody = 1 }' <<< "${1}"
}

closeSession() {
  curl --silent --max-time "${SERVER_ANSWER_TIMEOUT_SECONDS}" --output /dev/null \
    --request DELETE -H "mcp-session-id: ${sessionId}" "${serverUrl}" || true
}

# Prints the result of one MCP request. Takes the method, its params and extra curl options.
request() {
  local method="${1}" params="${2}" requestId=1 messageBody body reply refusal
  shift 2
  messageBody="$(message "${method}" "${params}" "${requestId}")"
  # errexit is off inside the command substitutions that call this function, so a failed post has to end it here.
  body="$(post "${messageBody}" "$@")" || exit
  reply="$(replyTo "${requestId}" "${body}")"
  [[ -n "${reply}" ]] || exitWithServerError "Unexpected answer to ${method}: ${body}"
  refusal="$(jq -r '.error | values | (.message | strings | select(. != "")) // tojson' <<< "${reply}")"
  [[ -z "${refusal}" ]] || exitWithServerError "The server refused ${method}: ${refusal}"
  jq -c '.result' <<< "${reply}"
}

message() {
  local method="${1}" params="${2}" requestId="${3}"
  jq -c --arg method "${method}" --argjson id "${requestId}" \
    '{jsonrpc: "2.0", id: $id, method: $method, params: .}' <<< "${params}"
}

# The server answers with one JSON message, or with a stream of events that each hold one after "data:".
# A stream can also hold the server's own notifications and requests, which are not the reply, and the answer to
# initialize comes with its headers. Every line that is not the reply is skipped.
replyTo() {
  local requestId="${1}" body="${2}"
  jq -Rsc --argjson id "${requestId}" '[
      (fromjson?, (split("\n")[] | sub("^data: ?"; "") | fromjson?))
      | objects | select(.id == $id and (has("result") or has("error")))
    ][0] // empty' <<< "${body}"
}

# Takes the message and extra curl options. A tool may run long, so by default only the connection has a time limit.
# The message goes through standard input, because one program argument cannot hold a large one.
post() {
  local messageBody="${1}" sessionHeader=() curlStatus=0
  shift
  if [[ -n "${sessionId}" ]]; then
    sessionHeader=(-H "mcp-session-id: ${sessionId}")
  fi
  # The ${array[@]+...} form is for bash before 4.4, where an empty array counts as unset.
  curl --silent --show-error --connect-timeout "${CONNECT_TIMEOUT_SECONDS}" "${REQUEST_HEADERS[@]}" \
    ${sessionHeader[@]+"${sessionHeader[@]}"} --data-binary @- "$@" "${serverUrl}" <<< "${messageBody}" \
    || curlStatus=$?
  case "${curlStatus}" in
    0) ;;
    "${CURL_COULD_NOT_RESOLVE_HOST}" | "${CURL_COULD_NOT_CONNECT}")
      exitWithServerError "Cannot reach ${serverUrl}. Is the IDE running with its MCP server enabled?"
      ;;
    *)
      exitWithServerError "${serverUrl} did not answer: the connection was lost, or the answer took too long." \
        "If this was a call of a tool, it may have run, so check before you call it again."
      ;;
  esac
}

requireProgram() {
  command -v "${1}" > /dev/null || exitWithError "${1} is required but not installed"
}

# For a command line that is wrong, so with the synopsis.
exitWithUsageError() {
  printf '%s\n' "${1}" >&2
  synopsis >&2
  exit "${EXIT_USAGE}"
}

# Takes the lines of the message. For an error that the command line did not cause, so without the synopsis.
exitWithError() {
  printf '%s\n' "$@" >&2
  exit "${EXIT_USAGE}"
}

# Takes the lines of the message.
exitWithServerError() {
  printf '%s\n' "$@" >&2
  exit "${EXIT_SERVER}"
}

main "$@"
