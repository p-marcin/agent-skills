#!/usr/bin/env bash
# TESTS FOR validate-agent.sh: BUILD FIXTURE AGENT FILES IN A TEMPORARY PROJECT AND ASSERT THE SCRIPT'S EXIT CODE AND MESSAGES.
# Usage: validate-agent.test.sh [testFunctionName...]   (no arguments runs every test*)

set -o errexit  # ABORT ON NON-ZERO EXIT STATUS
set -o nounset  # TREAT UNSET VARIABLES AS AN ERROR AND EXIT
set -o pipefail # DON'T HIDE ERRORS WITHIN PIPES

HOOKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly HOOKS_DIR
readonly SCRIPT="${HOOKS_DIR}/validate-agent.sh"

# shellcheck source-path=SCRIPTDIR source=lib/test-language.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/test-language.sh"

readonly AGENT_NAME="demo-agent"
readonly NAME_FIELD="name: ${AGENT_NAME}"
readonly DESCRIPTION_FIELD="description: Use when the demo skill needs a second opinion"
readonly MODEL_FIELD="model: sonnet"
readonly TOOLS_FIELD="tools: Read, Grep"
readonly FOLD_MESSAGE="folds text over several lines"

project=""
agentFile=""

# --- fixture language (each given* sets project and agentFile) ---

givenAgentFileContent() {
  local caseName="${1}" content="${2}" folder="${3:-.claude/agents}"
  project="${fixturesDir}/${caseName}"
  agentFile="${project}/${folder}/${AGENT_NAME}.md"
  addFile "${agentFile}" "${content}"
}

givenAgent() {
  local caseName="${1}" body="${2}" field frontmatter=""
  shift 2
  for field in "$@"; do
    frontmatter+="${field}"$'\n'
  done
  givenAgentFileContent "${caseName}" "---"$'\n'"${frontmatter}---"$'\n'"${body}"
}

givenAgentWithFields() {
  local caseName="${1}"
  shift
  givenAgent "${caseName}" "# Demo" "$@"
}

givenAgentWithBody() {
  givenAgent "${1}" "${2}" "${NAME_FIELD}" "${DESCRIPTION_FIELD}" "${MODEL_FIELD}" "${TOOLS_FIELD}"
}

whenHookRunsOnAgent() {
  whenHookRunsOn "${agentFile}" "${project}"
}

# --- frontmatter ---

testAcceptsValidAgent() {
  givenAgentWithFields "valid" "${NAME_FIELD}" "${DESCRIPTION_FIELD}" "${MODEL_FIELD}" "${TOOLS_FIELD}"
  whenHookRunsOnAgent
  thenAllowed
}

testAcceptsDisallowedToolsInsteadOfTools() {
  givenAgentWithFields "disallowedTools" "${NAME_FIELD}" "${DESCRIPTION_FIELD}" "${MODEL_FIELD}" "disallowedTools: Agent"
  whenHookRunsOnAgent
  thenAllowed
}

testRejectsNameUnlikeFileName() {
  givenAgentWithFields "otherName" "name: other-agent" "${DESCRIPTION_FIELD}" "${MODEL_FIELD}" "${TOOLS_FIELD}"
  whenHookRunsOnAgent
  thenBlockedOnlyBy "name must equal the file name: ${AGENT_NAME}"
}

testRejectsDescriptionWithoutUseWhen() {
  givenAgentWithFields "plainDescription" "${NAME_FIELD}" "description: Reviews code" "${MODEL_FIELD}" "${TOOLS_FIELD}"
  whenHookRunsOnAgent
  thenBlockedOnlyBy "description must start with \"Use when\""
}

testRejectsMissingDescription() {
  givenAgentWithFields "noDescription" "${NAME_FIELD}" "${MODEL_FIELD}" "${TOOLS_FIELD}"
  whenHookRunsOnAgent
  thenBlockedOnlyBy "description must start with \"Use when\""
}

testRejectsMissingModel() {
  givenAgentWithFields "noModel" "${NAME_FIELD}" "${DESCRIPTION_FIELD}" "${TOOLS_FIELD}"
  whenHookRunsOnAgent
  thenBlockedOnlyBy "model is missing"
}

testRejectsMissingToolList() {
  givenAgentWithFields "noTools" "${NAME_FIELD}" "${DESCRIPTION_FIELD}" "${MODEL_FIELD}"
  whenHookRunsOnAgent
  thenBlockedOnlyBy "tools or disallowedTools is missing"
}

testRejectsMissingFrontmatter() {
  givenAgentFileContent "noFrontmatter" "# Demo"
  whenHookRunsOnAgent
  thenBlockedOnlyBy "frontmatter is missing or is not a YAML mapping"
}

testRejectsNonMappingFrontmatter() {
  givenAgentWithFields "listFrontmatter" "- one" "- two"
  whenHookRunsOnAgent
  thenBlockedOnlyBy "frontmatter is missing or is not a YAML mapping"
}

testReportsEveryViolation() {
  givenAgent "manyViolations" "First line"$'\n'"second line" "name: other-agent" "${DESCRIPTION_FIELD}"
  whenHookRunsOnAgent
  thenBlocked "name must equal" "model is missing" "tools or disallowedTools is missing" "${FOLD_MESSAGE}"
}

# --- folded lines ---

testRejectsFoldedParagraph() {
  givenAgentWithBody "foldedParagraph" "# Demo"$'\n\n'"A sentence that starts here"$'\n'"and ends on the next line."
  whenHookRunsOnAgent
  thenBlockedOnlyBy "${AGENT_NAME}.md ${FOLD_MESSAGE} (1 folded, first at line 10)"
}

testRejectsFoldedListItem() {
  givenAgentWithBody "foldedItem" "- An item that starts here"$'\n'"  and ends on the next line."
  whenHookRunsOnAgent
  thenBlockedOnlyBy "${FOLD_MESSAGE}"
}

testAcceptsMarkdownWithoutFolds() {
  local body
  body="$(printf '%s\n' "# Demo" "Text under a heading." "" "- one" "- two" "  1. nested" "" "| a | b |" "|---|---|" "| 1 | 2 |" \
    "" '```' "first code line" "second code line" '```' "" "> quoted" "> more" "" "A hard break  " "continues here." "" "---" "After a rule.")"
  givenAgentWithBody "noFolds" "${body}"
  whenHookRunsOnAgent
  thenAllowed
}

testAcceptsFoldedYamlInFrontmatter() {
  givenAgentWithFields "foldedYaml" "${NAME_FIELD}" "description: >" "  Use when the demo skill" "  needs a second opinion" "${MODEL_FIELD}" "${TOOLS_FIELD}"
  whenHookRunsOnAgent
  thenAllowed
}

# --- scope and modes ---

testIgnoresMarkdownOutsideAgentsFolder() {
  givenAgentFileContent "outside" "# Not an agent" "docs"
  whenHookRunsOnAgent
  thenAllowed
}

testIgnoresFilesInFoldersBelowAgents() {
  givenAgentFileContent "nested" "# Notes" ".claude/agents/notes"
  whenHookRunsOnAgent
  thenAllowed
}

testIgnoresOtherFilesInAgentsFolder() {
  givenAgentFileContent "otherFile" "# Demo"
  mv "${agentFile}" "${agentFile%.md}.txt"
  whenHookRunsOn "${agentFile%.md}.txt" "${project}"
  thenAllowed
}

testIgnoresDeletedAgentFile() {
  givenAgentFileContent "deleted" "# Demo"
  rm "${agentFile}"
  whenHookRunsOnAgent
  thenAllowed
}

testValidatesEveryChangedAgent() {
  givenAgentFileContent "changedSeveral" "# Demo"
  addFile "${project}/.claude/agents/other.md" "# Other"
  whenChangedFilesAre "${project}" "${agentFile}" "${project}/.claude/agents/other.md"
  thenBlockedWithCount 2 "frontmatter is missing or is not a YAML mapping"
}

testAllowsChangedFilesThatAreNoAgents() {
  givenAgentFileContent "changedOther" "# Demo" "docs"
  whenChangedFilesAre "${project}" "${agentFile}"
  thenAllowed
}

testCliReportsValidAgent() {
  givenAgentWithBody "cliValid" "# Demo"
  whenCliRunsWith "${agentFile}"
  thenOutputs "${EXIT_ALLOW}" "Valid agent: ${agentFile}"
}

testCliBlocksInvalidAgent() {
  givenAgentFileContent "cliInvalid" "# Demo"
  whenCliRunsWith "${agentFile}"
  thenBlocked "Agent ${agentFile} breaks the rules of this repository" "frontmatter is missing"
}

testCliBlocksMissingFile() {
  whenCliRunsWith "${fixturesDir}/no-such-agent.md"
  thenBlocked "it is not a readable file"
}

testCliShowsHelp() {
  whenCliRunsWith --help
  thenOutputs "${EXIT_ALLOW}" "Usage:"
}

testCliRejectsUnknownOption() {
  whenCliRunsWith --verbose
  thenExits "${EXIT_USAGE}" "Usage:"
}

runTests "$@"
