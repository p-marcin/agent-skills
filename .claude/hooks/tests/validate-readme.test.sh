#!/usr/bin/env bash
# TESTS FOR validate-readme.sh: BUILD A FIXTURE PROJECT WITH SKILLS AND A README AND ASSERT THE SCRIPT'S EXIT CODE AND MESSAGES.
# Usage: validate-readme.test.sh [testFunctionName...]   (no arguments runs every test*)

set -o errexit  # ABORT ON NON-ZERO EXIT STATUS
set -o nounset  # TREAT UNSET VARIABLES AS AN ERROR AND EXIT
set -o pipefail # DON'T HIDE ERRORS WITHIN PIPES

HOOKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly HOOKS_DIR
readonly SCRIPT="${HOOKS_DIR}/validate-readme.sh"

# shellcheck source-path=SCRIPTDIR source=lib/test-language.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/test-language.sh"

readonly DESCRIPTION="Use when testing the README validator"

project=""

# --- fixture language (givenProject sets project; the others add to it) ---

givenProject() {
  project="${fixturesDir}/${1}"
  mkdir -p "${project}"
  git -C "${project}" init --quiet
}

givenFolderOutsideGit() {
  project="${fixturesDir}/${1}"
  mkdir -p "${project}"
}

givenSkill() {
  local skillName="${1}" description="${2:-${DESCRIPTION}}"
  local file
  file="$(skillFile "${skillName}")"
  addFile "${file}" "---"$'\n'"name: ${skillName}"$'\n'"description: ${description}"$'\n'"---"$'\n'"# Demo"
}

givenEncryptedSkill() {
  givenSkill "${1}"
  printf '.claude/skills/%s/** filter=git-crypt diff=git-crypt\n' "${1}" >> "${project}/.gitattributes"
}

givenReadme() {
  local rows
  rows="$(printf '%s\n' "$@")"
  addFile "${project}/README.md" "## Skills"$'\n\n'"| Skill | Description |"$'\n'"|---|---|"$'\n'"${rows}"
}

row() {
  local skillName="${1}" description="${2:-${DESCRIPTION}}"
  printf '| [%s](.claude/skills/%s/SKILL.md) | %s |\n' "${skillName}" "${skillName}" "${description}"
}

skillFile() {
  printf '%s/.claude/skills/%s/SKILL.md\n' "${project}" "${1}"
}

whenHookRunsOnReadme() {
  whenHookRunsOn "${project}/README.md" "${project}"
}

# --- what the README lists ---

testAcceptsReadmeListingEveryPublicSkill() {
  local rowOne rowTwo
  givenProject "allListed"
  givenSkill "one"
  givenSkill "two" "Use when testing a second skill"
  rowOne="$(row one)"
  rowTwo="$(row two "Use when testing a second skill")"
  givenReadme "${rowOne}" "${rowTwo}"
  whenHookRunsOnReadme
  thenAllowed
}

testRejectsListedEncryptedSkill() {
  local rowOne
  givenProject "encryptedListed"
  givenEncryptedSkill "one"
  rowOne="$(row one)"
  givenReadme "${rowOne}"
  whenHookRunsOnReadme
  thenBlockedOnlyBy "it lists one, which is encrypted: remove the row"
}

testAcceptsUnlistedEncryptedSkill() {
  local rowOne
  givenProject "encryptedUnlisted"
  givenSkill "one"
  givenEncryptedSkill "secret"
  rowOne="$(row one)"
  givenReadme "${rowOne}"
  whenHookRunsOnReadme
  thenAllowed
}

testRejectsUnlistedPublicSkill() {
  local rowOne
  givenProject "publicUnlisted"
  givenSkill "one"
  givenSkill "one-more"
  rowOne="$(row one-more)"
  givenReadme "${rowOne}"
  whenHookRunsOnReadme
  thenBlockedOnlyBy "it does not list the skill one:"
}

testRejectsOutdatedDescription() {
  local rowOne
  givenProject "outdated"
  givenSkill "one"
  rowOne="$(row one "Use when it was described differently")"
  givenReadme "${rowOne}"
  whenHookRunsOnReadme
  thenBlockedOnlyBy "the row of one does not repeat the skill's description"
}

testAcceptsDescriptionWithEscapedPipe() {
  local rowOne
  givenProject "pipe"
  givenSkill "one" "Use when a or b (a | b) applies"
  rowOne="$(row one 'Use when a or b (a \| b) applies')"
  givenReadme "${rowOne}"
  whenHookRunsOnReadme
  thenAllowed
}

testRejectsRowOfMissingSkill() {
  local rowGone
  givenProject "missingSkill"
  rowGone="$(row gone)"
  givenReadme "${rowGone}"
  whenHookRunsOnReadme
  thenBlockedOnlyBy "it lists gone, which has no SKILL.md"
}

testRejectsLinkToAgent() {
  givenProject "agentLink"
  givenReadme "| [planner](.claude/agents/planner.md) | Plans |"
  whenHookRunsOnReadme
  thenBlockedOnlyBy "it links to an agent"
}

testTreatsNothingAsEncryptedOutsideGit() {
  local rowOne
  givenFolderOutsideGit "noGit"
  givenEncryptedSkill "one"
  rowOne="$(row one)"
  givenReadme "${rowOne}"
  GIT_CEILING_DIRECTORIES="${fixturesDir}" whenHookRunsOnReadme
  thenAllowed
}

# --- scope and modes ---

testChecksReadmeWhenSkillFileChanges() {
  local writtenFile
  givenProject "skillWritten"
  givenSkill "one"
  givenReadme
  writtenFile="$(skillFile one)"
  whenHookRunsOn "${writtenFile}" "${project}"
  thenBlocked "it does not list the skill one"
}

testChecksReadmeWhenAttributesChange() {
  local rowOne
  givenProject "attributesWritten"
  givenEncryptedSkill "one"
  rowOne="$(row one)"
  givenReadme "${rowOne}"
  whenHookRunsOn "${project}/.gitattributes" "${project}"
  thenBlocked "which is encrypted"
}

testChecksReadmeWhenSkillFileIsDeleted() {
  local rowOne deletedFile
  givenProject "skillDeleted"
  rowOne="$(row one)"
  givenReadme "${rowOne}"
  deletedFile="$(skillFile one)"
  whenHookRunsOn "${deletedFile}" "${project}"
  thenBlocked "it lists one, which has no SKILL.md"
}

testChecksReadmeOnceForSeveralChangedFiles() {
  local fileOne fileTwo
  givenProject "changedOnce"
  givenSkill "one"
  givenSkill "two"
  givenReadme
  fileOne="$(skillFile one)"
  fileTwo="$(skillFile two)"
  whenChangedFilesAre "${project}" "${fileOne}" "${fileTwo}" "${project}/README.md"
  thenBlockedWithCount 1 "it does not list the skill one"
}

testAllowsChangedFilesThatCannotChangeReadme() {
  givenProject "changedOther"
  givenSkill "one"
  givenReadme
  whenChangedFilesAre "${project}" "${project}/notes.md"
  thenAllowed
}

testIgnoresOtherFiles() {
  givenProject "otherFile"
  givenSkill "one"
  givenReadme
  addFile "${project}/notes.md" "notes"
  whenHookRunsOn "${project}/notes.md" "${project}"
  thenAllowed
}

testIgnoresProjectWithoutReadme() {
  local writtenFile
  givenProject "noReadme"
  givenSkill "one"
  writtenFile="$(skillFile one)"
  whenHookRunsOn "${writtenFile}" "${project}"
  thenAllowed
}

testCliReportsValidReadme() {
  givenProject "cliValid"
  givenReadme
  whenCliRunsWith "${project}"
  thenOutputs "${EXIT_ALLOW}" "Valid README of: ${project}"
}

testCliBlocksProjectWithoutReadme() {
  givenProject "cliNoReadme"
  whenCliRunsWith "${project}"
  thenBlocked "README.md is missing or not readable"
}

testCliShowsHelp() {
  whenCliRunsWith -h
  thenOutputs "${EXIT_ALLOW}" "Usage:"
}

runTests "$@"
