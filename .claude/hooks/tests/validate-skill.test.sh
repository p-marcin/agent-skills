#!/usr/bin/env bash
# TESTS FOR validate-skill.sh: BUILD FIXTURE SKILLS IN A TEMPORARY PROJECT AND ASSERT THE SCRIPT'S EXIT CODE AND MESSAGES.
# Usage: validate-skill.test.sh [testFunctionName...]   (no arguments runs every test*)
# Each test reads as given (sets skillDir) / when (sets exitStatus, stderrText, stdoutText) / then (asserts).

set -o errexit  # ABORT ON NON-ZERO EXIT STATUS
set -o nounset  # TREAT UNSET VARIABLES AS AN ERROR AND EXIT
set -o pipefail # DON'T HIDE ERRORS WITHIN PIPES

HOOKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO_ROOT="$(cd "${HOOKS_DIR}/../.." && pwd)"
readonly HOOKS_DIR REPO_ROOT
readonly SCRIPT="${HOOKS_DIR}/validate-skill.sh"

readonly MAX_LINES=500
readonly MAX_BODY_TOKENS=5000
readonly CHARS_PER_TOKEN=4
readonly MAX_NAME_LENGTH=64
readonly MAX_DESCRIPTION_LENGTH=1024
readonly MAX_COMPATIBILITY_LENGTH=500

readonly SKILL_NAME="demo-skill"
readonly DESCRIPTION_PREFIX="Use when "
readonly MISSING_PREFIX_MESSAGE="description must start with \"Use when\""
readonly USER_ONLY_PREFIX_MESSAGE="description must not start with \"Use when\" when disable-model-invocation is true"
readonly VALID_COMPATIBILITY="Requires bash. Tested on Linux only"
readonly MISSING_REQUIRES_MESSAGE="compatibility must start with \"Requires\""
readonly MISSING_TESTED_MESSAGE="compatibility must contain \"Tested on\""
readonly VALID_DESCRIPTION="${DESCRIPTION_PREFIX}testing the skill validator"
readonly VALID_FRONTMATTER="name: ${SKILL_NAME}"$'\n'"description: ${VALID_DESCRIPTION}"
readonly DELIMITER_LINE_COUNT=2
readonly FRONTMATTER_NEWLINES="${VALID_FRONTMATTER//[!$'\n']/}"
readonly FRONTMATTER_LINE_COUNT=$(( ${#FRONTMATTER_NEWLINES} + 1 + DELIMITER_LINE_COUNT ))

skillDir=""

# shellcheck source-path=SCRIPTDIR source=lib/test-language.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/test-language.sh"

# --- fixture language (each given* sets skillDir) ---

givenSkillFileContent() {
  local caseName="${1}" content="${2}" skillDirName="${3:-${SKILL_NAME}}"
  skillDir="${fixturesDir}/${caseName}/${skillDirName}"
  addFile "${skillDir}/SKILL.md" "${content}"
}

givenSkill() {
  local caseName="${1}" frontmatter="${2}" body="${3}" skillDirName="${4:-${SKILL_NAME}}"
  givenSkillFileContent "${caseName}" "---"$'\n'"${frontmatter}"$'\n'"---"$'\n'"${body}" "${skillDirName}"
}

givenValidSkill() {
  givenSkill "${1}" "${VALID_FRONTMATTER}" "${2:-# Demo}"
}

givenValidSkillWithFields() {
  givenSkill "${1}" "${VALID_FRONTMATTER}"$'\n'"${2}" "# Demo"
}

givenSkillNamed() {
  local caseName="${1}" name="${2}"
  givenSkill "${caseName}" "name: ${name}"$'\n'"description: ${VALID_DESCRIPTION}" "# Demo" "${name}"
}

givenSkillDescribedAs() {
  givenSkill "${1}" "name: ${SKILL_NAME}"$'\n'"description: ${2}" "# Demo"
}

givenSkillWithModelInvocation() {
  local caseName="${1}" isDisabled="${2}" description="${3}"
  givenSkill "${caseName}" \
    "name: ${SKILL_NAME}"$'\n'"description: ${description}"$'\n'"disable-model-invocation: ${isDisabled}" "# Demo"
}

givenSkillWithoutDescription() {
  givenSkill "${1}" "name: ${SKILL_NAME}" "# Demo"
}

repeatChar() {
  local char="${1}" count="${2}" spaces
  printf -v spaces "%${count}s" ""
  printf '%s\n' "${spaces// /${char}}"
}

bodyLinesForTotal() {
  seq -f "- item %g" $(( ${1} - FRONTMATTER_LINE_COUNT ))
}

bodyOfChars() {
  local char="${1}" totalChars="${2}"
  repeatChar "${char}" $(( totalChars - 1 ))
}

pathWithout() {
  local missingCommand="${1}"
  local binDir="${fixturesDir}/path-without-${missingCommand}" pathDir
  mkdir -p "${binDir}"
  for pathDir in ${PATH//:/ }; do
    ln -s "${pathDir}"/* "${binDir}/" 2> /dev/null || true
  done
  rm -f "${binDir}/${missingCommand}"
  printf '%s\n' "${binDir}"
}

pathWithStub() {
  local stubbedCommand="${1}" stubName="${2}" stubScript="${3}"
  local binDir="${fixturesDir}/stub-${stubName}"
  mkdir -p "${binDir}"
  printf '#!/usr/bin/env bash\n%s\n' "${stubScript}" > "${binDir}/${stubbedCommand}"
  chmod +x "${binDir}/${stubbedCommand}"
  printf '%s:%s\n' "${binDir}" "${PATH}"
}

# --- running the script (each when* sets exitStatus, stderrText and stdoutText) ---

whenHookRuns() {
  local filePath="${1:-${skillDir}/SKILL.md}" projectDir="${2:-${fixturesDir}}"
  invokeHook "${filePath}" "" CLAUDE_PROJECT_DIR="${projectDir}"
}

whenHookRunsWithPath() {
  local path="${1}" filePath="${2:-${skillDir}/SKILL.md}"
  invokeHook "${filePath}" "" CLAUDE_PROJECT_DIR="${fixturesDir}" PATH="${path}"
}

whenHookRunsWithCwd() {
  local cwd="${1}"
  invokeHook "${skillDir}/SKILL.md" "${cwd}" -u CLAUDE_PROJECT_DIR
}

whenCliRuns() {
  whenCliRunsFrom "${fixturesDir}" "$@"
}

whenCliRunsFrom() {
  local workDir="${1}"
  shift
  captureCliRun "${workDir}" "${SCRIPT}" "$@"
}

whenCliRunsWithPathFrom() {
  local workDir="${1}" path="${2}"
  shift 2
  captureCliRun "${workDir}" env PATH="${path}" "${SCRIPT}" "$@"
}

whenHookRunsOnTerminalShowingOnlyStderr() {
  local command
  printf -v command '%q 2>&1 > /dev/null' "${SCRIPT}"
  exitStatus=0
  stdoutText=""
  stderrText="$(timeout 10 script -qec "${command}" /dev/null < /dev/null 2>&1)" || exitStatus=$?
}

# --- assertions (labelled by the calling test* function and caseLabel) ---

# --- trigger, scope and reporting (D2, D3, D11, D8) ---

testIgnoresFilesOutsideSkills() {
  addFile "${fixturesDir}/notes/todo.md" "no skill here"
  whenHookRuns "${fixturesDir}/notes/todo.md"
  thenAllowed
}

testChecksSkillWhenFileInsideIsDeleted() {
  givenValidSkill "deletedReference" "[gone](references/deleted.md)"
  whenHookRuns "${skillDir}/references/deleted.md"
  thenBlocked "links to \"references/deleted.md\", which does not exist"
}

testReportsFolderLeftByDeletedSkillFile() {
  givenValidSkill "leftoverFolder"
  addFile "${skillDir}/references/one.md" "one"
  rm "${skillDir}/SKILL.md"
  whenHookRuns
  thenBlocked "Skill ${skillDir} violates" "missing SKILL.md"
}

testIgnoresEmptyFolderLeftByDeletedSkillFile() {
  givenValidSkill "leftoverEmpty"
  rm "${skillDir}/SKILL.md"
  whenHookRuns
  thenAllowed
}

testIgnoresDeletedSkillFileOfProjectItself() {
  givenValidSkill "leftoverProject"
  addFile "${skillDir}/notes.md" "notes"
  rm "${skillDir}/SKILL.md"
  whenHookRuns "${skillDir}/SKILL.md" "${skillDir}"
  thenAllowed
}

testIgnoresFolderLeftOutsideProject() {
  givenValidSkill "leftoverOutside"
  addFile "${skillDir}/project/notes.md" "notes"
  rm "${skillDir}/SKILL.md"
  whenHookRuns "${skillDir}/SKILL.md" "${skillDir}/project"
  thenAllowed
}

testChecksOuterSkillWhenNestedSkillFileIsDeleted() {
  givenSkillWithoutDescription "nestedDeleted"
  addFile "${skillDir}/assets/template/notes.md" "notes"
  whenHookRuns "${skillDir}/assets/template/SKILL.md"
  thenBlocked "Skill ${skillDir} violates" "description is required"
}

testValidatesSkillOnceForSeveralChangedFiles() {
  givenSkillWithoutDescription "changedOnce"
  whenChangedFilesAre "${fixturesDir}" "${skillDir}/SKILL.md" "${skillDir}/references/one.md" "${skillDir}/references/gone.md"
  thenBlockedWithCount 1 "description is required"
}

testValidatesEveryChangedSkill() {
  local firstSkill
  givenSkillWithoutDescription "changedFirst"
  firstSkill="${skillDir}"
  givenSkillWithoutDescription "changedSecond"
  whenChangedFilesAre "${fixturesDir}" "${firstSkill}/SKILL.md" "${skillDir}/SKILL.md"
  thenBlockedWithCount 2 "description is required"
}

testReportsOtherSkillsWhenOneCannotBeValidated() {
  local unreadableSkill
  givenValidSkill "isolatedFirst"
  unreadableSkill="${skillDir}"
  ln -s . "${skillDir}/references"
  givenSkillWithoutDescription "isolatedSecond"
  whenChangedFilesAre "${fixturesDir}" "${unreadableSkill}/SKILL.md" "${skillDir}/SKILL.md"
  thenBlocked "description is required"
}

testAllowsChangedFilesOutsideSkills() {
  addFile "${fixturesDir}/changedOutside/todo.md" "no skill here"
  whenChangedFilesAre "${fixturesDir}" "${fixturesDir}/changedOutside/todo.md" "${fixturesDir}/changedOutside/gone.md"
  thenAllowed
}

testRejectsOperandsAfterChangedOption() {
  whenCliRuns --changed something
  thenExits "${EXIT_USAGE}" "Usage:"
}

testIgnoresDeletedSkill() {
  whenHookRuns "${fixturesDir}/deletedSkill/SKILL.md"
  thenAllowed
}

testIgnoresSkillsAboveProjectDir() {
  givenSkillWithoutDescription "aboveProject"
  addFile "${skillDir}/nested-project/file.md" "text"
  whenHookRuns "${skillDir}/nested-project/file.md" "${skillDir}/nested-project"
  thenAllowed
}

testIgnoresUnresolvableProjectDir() {
  givenSkillWithoutDescription "missingProjectDir"
  whenHookRuns "${skillDir}/SKILL.md" "${fixturesDir}/does-not-exist"
  thenAllowed
}

testFallsBackToCwdWhenProjectDirUnset() {
  givenSkillWithoutDescription "cwdFallback"
  whenHookRunsWithCwd "${fixturesDir}"
  thenBlocked "description is required"
}

testResolvesRelativeFilePathAgainstProjectDir() {
  givenSkillWithoutDescription "relativePath"
  whenHookRuns "relativePath/${SKILL_NAME}/SKILL.md"
  thenBlocked "description is required"
}

testValidatesWholeSkillWhenScriptChanges() {
  givenSkillWithoutDescription "wholeSkill"
  addFile "${skillDir}/scripts/run.sh" "echo hi"
  whenHookRuns "${skillDir}/scripts/run.sh"
  thenBlocked "description is required"
}

testReportsHeaderNamingSkill() {
  givenSkillWithoutDescription "header"
  whenHookRuns
  thenBlocked "Skill ${skillDir} violates the agentskills.io specification:"$'\n'"- "
}

testReportsEveryViolation() {
  givenSkill "allViolations" "name: Bad_Name" "# Demo"
  whenHookRuns
  thenBlocked "name \"Bad_Name\" must contain" "description is required"
}

testRepoSkillsPass() {
  local skillFile
  for skillFile in "${REPO_ROOT}"/.claude/skills/*/SKILL.md; do
    caseLabel="${skillFile#"${REPO_ROOT}/"}"
    whenHookRuns "${skillFile}" "${REPO_ROOT}"
    thenAllowed
  done
}

testValidatesSymlinkedSkillDirByItsLinkName() {
  givenSkill "symlinkedSkill" "${VALID_FRONTMATTER}" "# Demo" "real-dir"
  ln -s real-dir "${fixturesDir}/symlinkedSkill/${SKILL_NAME}"
  whenHookRuns "${fixturesDir}/symlinkedSkill/${SKILL_NAME}/SKILL.md"
  thenAllowed
}

testCountsSymlinkedReferenceFile() {
  givenValidSkill "symlinkedReference"
  addFile "${fixturesDir}/symlinkedReference/outside.md" "outside"
  mkdir -p "${skillDir}/references"
  ln -s ../../outside.md "${skillDir}/references/linked.md"
  whenHookRuns
  thenBlocked "references/linked.md is not mentioned"
}

# --- dependencies (D3, D4, D13, D27) ---

testExitsWithMessageWhenJqMissing() {
  local path
  givenValidSkill "missingJq"
  path="$(pathWithout jq)"
  whenHookRunsWithPath "${path}"
  thenExits "${EXIT_MISSING_DEPENDENCY}" "requires jq"
}

testExitsWithMessageWhenYqMissing() {
  local path
  givenValidSkill "missingYq"
  path="$(pathWithout yq)"
  whenHookRunsWithPath "${path}"
  thenExits "${EXIT_MISSING_DEPENDENCY}" "requires yq"
}

testExitsWithMessageWhenRealpathIsNotGnu() {
  local path
  givenValidSkill "nonGnuRealpath"
  path="$(pathWithStub realpath nonGnuRealpath 'echo "realpath: illegal option -- s" >&2; exit 1')"
  whenHookRunsWithPath "${path}"
  thenExits "${EXIT_MISSING_DEPENDENCY}" "requires GNU realpath"
}

testIgnoresMissingYqOutsideSkills() {
  local path
  addFile "${fixturesDir}/missingYqOutside/notes.md" "no skill here"
  path="$(pathWithout yq)"
  whenHookRunsWithPath "${path}" "${fixturesDir}/missingYqOutside/notes.md"
  thenAllowed
}

testSupportsMikefarahYq() {
  local realYq stub path
  givenValidSkill "mikefarahYq"
  realYq="$(command -v yq)"
  stub="$(cat << STUB
if [[ "\${1}" == --version ]]; then echo "yq (https://github.com/mikefarah/yq/) version v4.44.1"; exit; fi
[[ "\${1}" == -o=json ]] || { echo "unexpected arguments: \$*" >&2; exit 64; }
shift
exec "${realYq}" "\$@"
STUB
)"
  path="$(pathWithStub yq mikefarah "${stub}")"
  whenHookRunsWithPath "${path}"
  thenAllowed
}

# --- D5a, D12, D14, D22 frontmatter ---

testAcceptsValidSkill() {
  givenValidSkill "validSkill"
  whenHookRuns
  thenAllowed
}

testRejectsMissingFrontmatter() {
  givenSkillFileContent "noFrontmatter" "# Demo"
  whenHookRuns
  thenBlocked "must start with a '---' line"
}

testRejectsUnclosedFrontmatter() {
  givenSkillFileContent "unclosedFrontmatter" "---"$'\n'"${VALID_FRONTMATTER}"$'\n'"# Demo"
  whenHookRuns
  thenBlocked "must start with a '---' line"
}

testRejectsNonMappingFrontmatter() {
  givenSkill "listFrontmatter" "- name" "# Demo"
  whenHookRuns
  thenBlocked "frontmatter must be a YAML mapping"
}

testRejectsInvalidYamlWithFirstParserErrorLine() {
  local path
  givenValidSkill "invalidYaml"
  path="$(pathWithStub yq failing 'printf "parser failed here\nsecond line\n" >&2; exit 1')"
  whenHookRunsWithPath "${path}"
  thenBlocked "must be valid YAML (parser failed here)"
}

testAcceptsCrlfLineEndings() {
  givenValidSkill "crlf" "[guide](guide.md)"
  addFile "${skillDir}/guide.md" "guide"
  sed -i 's/$/\r/' "${skillDir}/SKILL.md"
  whenHookRuns
  thenAllowed
}

testAcceptsUtf8Bom() {
  givenValidSkill "bom"
  sed -i '1s/^/\xEF\xBB\xBF/' "${skillDir}/SKILL.md"
  whenHookRuns
  thenAllowed
}

# --- D5b, D21 name ---

testAcceptsNameWithDigitsAndHyphens() {
  givenSkillNamed "nameDigits" "pdf-2-md"
  whenHookRuns
  thenAllowed
}

testRejectsMissingName() {
  givenSkill "missingName" "description: ${VALID_DESCRIPTION}" "# Demo"
  whenHookRuns
  thenBlocked "name is required"
}

testRejectsBlankNameWithSingleViolation() {
  givenSkill "blankName" "name: '  '"$'\n'"description: ${VALID_DESCRIPTION}" "# Demo"
  whenHookRuns
  thenBlockedOnlyBy "name must not be empty"
}

testRejectsNonStringName() {
  givenSkillNamed "numericName" "123"
  whenHookRuns
  thenBlocked "name must be a string"
}

testRejectsInvalidNameCharacters() {
  local invalidName
  for invalidName in "Demo-Skill" "demo--skill" "-demo" "demo-" "demo_skill"; do
    caseLabel="${invalidName}"
    givenSkillNamed "invalidName${invalidName}" "${invalidName}"
    whenHookRuns
    thenBlocked "must contain only lowercase letters"
  done
}

testAcceptsMaxLengthName() {
  local name
  name="$(repeatChar a "${MAX_NAME_LENGTH}")"
  givenSkillNamed "maxName" "${name}"
  whenHookRuns
  thenAllowed
}

testRejectsTooLongName() {
  local name
  name="$(repeatChar a $(( MAX_NAME_LENGTH + 1 )))"
  givenSkillNamed "longName" "${name}"
  whenHookRuns
  thenBlocked "name must be at most ${MAX_NAME_LENGTH} characters (has $(( MAX_NAME_LENGTH + 1 )))"
}

testRejectsNameNotMatchingDirectory() {
  givenSkill "nameMismatch" "name: other-skill"$'\n'"description: ${VALID_DESCRIPTION}" "# Demo"
  whenHookRuns
  thenBlocked "must equal the skill directory name \"${SKILL_NAME}\""
}

testQuotesNameWithNewlineAsJson() {
  givenSkill "newlineName" 'name: "a\nb"'$'\n'"description: ${VALID_DESCRIPTION}" "# Demo"
  whenHookRuns
  thenBlocked 'name "a\nb" must contain'
}

# --- D5c, D5d, D21 description ---

testRejectsMissingDescription() {
  givenSkillWithoutDescription "missingDescription"
  whenHookRuns
  thenBlocked "description is required"
}

testRejectsBlankDescriptionWithSingleViolation() {
  givenSkillDescribedAs "blankDescription" "'   '"
  whenHookRuns
  thenBlockedOnlyBy "description must not be empty"
}

testAcceptsMaxLengthDescription() {
  local padding
  padding="$(repeatChar x $(( MAX_DESCRIPTION_LENGTH - ${#DESCRIPTION_PREFIX} )))"
  givenSkillDescribedAs "maxDescription" "${DESCRIPTION_PREFIX}${padding}"
  whenHookRuns
  thenAllowed
}

testRejectsTooLongDescription() {
  local padding
  padding="$(repeatChar x $(( MAX_DESCRIPTION_LENGTH + 1 - ${#DESCRIPTION_PREFIX} )))"
  givenSkillDescribedAs "longDescription" "${DESCRIPTION_PREFIX}${padding}"
  whenHookRuns
  thenBlocked "description must be at most ${MAX_DESCRIPTION_LENGTH} characters (has $(( MAX_DESCRIPTION_LENGTH + 1 )))"
}

testRejectsAlwaysUseWhenPrefix() {
  givenSkillDescribedAs "alwaysUseWhen" "ALWAYS use when testing the skill validator"
  whenHookRuns
  thenBlocked "${MISSING_PREFIX_MESSAGE}"
}

testRejectsUseThisSkillWhenPrefix() {
  givenSkillDescribedAs "useThisSkill" "Use this skill when testing"
  whenHookRuns
  thenBlocked "${MISSING_PREFIX_MESSAGE}"
}

testRejectsDescriptionWithoutUseWhenPrefix() {
  givenSkillDescribedAs "noPrefix" "Helps with testing"
  whenHookRuns
  thenBlocked "${MISSING_PREFIX_MESSAGE}"
}

testRejectsUseWhenAfterTheStart() {
  givenSkillDescribedAs "lateUseWhen" "Helps. Use when testing"
  whenHookRuns
  thenBlocked "${MISSING_PREFIX_MESSAGE}"
}

testRejectsLowercaseUseWhen() {
  givenSkillDescribedAs "lowercaseUseWhen" "use when testing"
  whenHookRuns
  thenBlocked "${MISSING_PREFIX_MESSAGE}"
}

testRejectsUseWhenPrefixWhenModelInvocationDisabled() {
  givenSkillWithModelInvocation "userOnlyUseWhen" true "${VALID_DESCRIPTION}"
  whenHookRuns
  thenBlocked "${USER_ONLY_PREFIX_MESSAGE}"
}

testAcceptsDescriptionWithoutUseWhenWhenModelInvocationDisabled() {
  givenSkillWithModelInvocation "userOnlyPlain" true "Runs the demo on request"
  whenHookRuns
  thenAllowed
}

testRequiresUseWhenPrefixWhenModelInvocationEnabled() {
  givenSkillWithModelInvocation "modelInvocable" false "Runs the demo on request"
  whenHookRuns
  thenBlocked "${MISSING_PREFIX_MESSAGE}"
}

# --- D5e-i optional fields ---

testAcceptsValidOptionalFields() {
  givenValidSkillWithFields "optionalFields" \
    $'compatibility: Requires bash. Tested on Linux only\nlicense: MIT\nmetadata:\n  author: demo\n  version: "1.0"\nallowed-tools: Bash Read'
  whenHookRuns
  thenAllowed
}

testAcceptsUnknownFields() {
  givenValidSkillWithFields "unknownFields" "argument-hint: '[file]'"
  whenHookRuns
  thenAllowed
}

testAcceptsMaxLengthCompatibility() {
  local compatibility
  compatibility="${VALID_COMPATIBILITY}$(repeatChar x $(( MAX_COMPATIBILITY_LENGTH - ${#VALID_COMPATIBILITY} )))"
  givenValidSkillWithFields "maxCompatibility" "compatibility: ${compatibility}"
  whenHookRuns
  thenAllowed
}

testRejectsTooLongCompatibility() {
  local compatibility
  compatibility="${VALID_COMPATIBILITY}$(repeatChar x $(( MAX_COMPATIBILITY_LENGTH + 1 - ${#VALID_COMPATIBILITY} )))"
  givenValidSkillWithFields "longCompatibility" "compatibility: ${compatibility}"
  whenHookRuns
  thenBlocked "compatibility must be at most ${MAX_COMPATIBILITY_LENGTH} characters (has $(( MAX_COMPATIBILITY_LENGTH + 1 )))"
}

testRejectsEmptyCompatibility() {
  givenValidSkillWithFields "emptyCompatibility" "compatibility: ''"
  whenHookRuns
  thenBlocked "compatibility must not be empty"
}

testRejectsNonStringCompatibility() {
  givenValidSkillWithFields "listCompatibility" "compatibility: [bash]"
  whenHookRuns
  thenBlocked "compatibility must be a string"
}

testRejectsCompatibilityWithoutRequiresPrefix() {
  givenValidSkillWithFields "noRequires" "compatibility: Needs bash. Tested on Linux only"
  whenHookRuns
  thenBlocked "${MISSING_REQUIRES_MESSAGE}"
}

testRejectsRequiresAfterTheStart() {
  givenValidSkillWithFields "lateRequires" "compatibility: Tested on Linux only. Requires bash"
  whenHookRuns
  thenBlocked "${MISSING_REQUIRES_MESSAGE}"
}

testRejectsLowercaseRequires() {
  givenValidSkillWithFields "lowercaseRequires" "compatibility: requires bash. Tested on Linux only"
  whenHookRuns
  thenBlocked "${MISSING_REQUIRES_MESSAGE}"
}

testRejectsCompatibilityWithoutTested() {
  givenValidSkillWithFields "noTested" "compatibility: Requires bash"
  whenHookRuns
  thenBlocked "${MISSING_TESTED_MESSAGE}"
}

testRejectsTestedWithoutOn() {
  givenValidSkillWithFields "testedWithoutOn" "compatibility: Requires bash. Tested with Linux only"
  whenHookRuns
  thenBlocked "${MISSING_TESTED_MESSAGE}"
}

testRejectsEmptyLicense() {
  givenValidSkillWithFields "emptyLicense" "license: ''"
  whenHookRuns
  thenBlocked "license must not be empty"
}

testRejectsNonStringLicense() {
  givenValidSkillWithFields "mappingLicense" "license: {spdx: MIT}"
  whenHookRuns
  thenBlocked "license must be a string"
}

testRejectsNonMappingMetadata() {
  givenValidSkillWithFields "scalarMetadata" "metadata: text"
  whenHookRuns
  thenBlocked "metadata must be a mapping"
}

testRejectsNonStringMetadataValue() {
  givenValidSkillWithFields "numericMetadata" $'metadata:\n  version: 1.0'
  whenHookRuns
  thenBlocked "metadata value for \"version\" must be a string"
}

testRejectsNonStringAllowedTools() {
  givenValidSkillWithFields "listAllowedTools" "allowed-tools: [Bash, Read]"
  whenHookRuns
  thenBlocked "allowed-tools must be a string"
}

# --- D5j, D16 line counts ---

testAcceptsSkillFileUnderLineLimit() {
  local body
  body="$(bodyLinesForTotal $(( MAX_LINES - 1 )))"
  givenValidSkill "skillUnderLines" "${body}"
  whenHookRuns
  thenAllowed
}

testRejectsSkillFileAtLineLimit() {
  local body
  body="$(bodyLinesForTotal "${MAX_LINES}")"
  givenValidSkill "skillAtLines" "${body}"
  whenHookRuns
  thenBlocked "SKILL.md has ${MAX_LINES} lines"
}

testCountsFinalLineWithoutNewline() {
  local body
  body="$(bodyLinesForTotal "${MAX_LINES}")"
  givenValidSkill "noFinalNewline" "${body}"
  truncate -s -1 "${skillDir}/SKILL.md"
  whenHookRuns
  thenBlocked "SKILL.md has ${MAX_LINES} lines"
}

testRejectsFoldedParagraphInSkillFile() {
  givenValidSkill "foldedSkill" "A sentence that starts here"$'\n'"and ends on the next line."
  whenHookRuns
  thenBlockedOnlyBy "SKILL.md folds text over several lines (1 folded, first at line $(( FRONTMATTER_LINE_COUNT + 2 )))"
}

testRejectsFoldedParagraphInReference() {
  givenValidSkill "foldedReference" "See references/folded.md"
  addFile "${skillDir}/references/folded.md" "- An item that starts here"$'\n'"  and ends on the next line."
  whenHookRuns
  thenBlockedOnlyBy "references/folded.md folds text over several lines"
}

testAcceptsReferenceUnderLineLimit() {
  local content
  content="$(seq -f "- item %g" $(( MAX_LINES - 1 )))"
  givenValidSkill "referenceUnderLines" "See references/deep/ok.md"
  addFile "${skillDir}/references/deep/ok.md" "${content}"
  whenHookRuns
  thenAllowed
}

testRejectsReferenceAtLineLimit() {
  local content
  content="$(seq -f "- item %g" "${MAX_LINES}")"
  givenValidSkill "referenceAtLines" "See references/deep/big.md"
  addFile "${skillDir}/references/deep/big.md" "${content}"
  whenHookRuns
  thenBlocked "references/deep/big.md has ${MAX_LINES} lines"
}

testAcceptsLongNonMarkdownReference() {
  local content
  content="$(seq -f "- item %g" $(( MAX_LINES + 100 )))"
  givenValidSkill "longDataReference" "See references/data.csv"
  addFile "${skillDir}/references/data.csv" "${content}"
  whenHookRuns
  thenAllowed
}

# --- D5k body tokens (estimated as ceil(chars / CHARS_PER_TOKEN)) ---

testAcceptsBodyUnderTokenLimit() {
  local body
  body="$(bodyOfChars x $(( (MAX_BODY_TOKENS - 1) * CHARS_PER_TOKEN )))"
  givenValidSkill "bodyUnderTokens" "${body}"
  whenHookRuns
  thenAllowed
}

testCountsCharactersNotBytes() {
  local body
  body="$(bodyOfChars é $(( (MAX_BODY_TOKENS - 1) * CHARS_PER_TOKEN )))"
  givenValidSkill "multibyteBody" "${body}"
  whenHookRuns
  thenAllowed
}

testRoundsPartialTokensUpToTheLimit() {
  local body
  body="$(bodyOfChars x $(( (MAX_BODY_TOKENS - 1) * CHARS_PER_TOKEN + 1 )))"
  givenValidSkill "bodyAtTokens" "${body}"
  whenHookRuns
  thenBlocked "body has an estimated ${MAX_BODY_TOKENS} tokens"
}

# --- D5l, D10, D24 links ---

testAcceptsExternalAndAnchorLinks() {
  givenValidSkill "externalLinks" '[site](https://example.com) [mail](mailto:a@b.c) [top](#demo)'
  whenHookRuns
  thenAllowed
}

testAcceptsLinksWithFragmentsAndTitles() {
  givenValidSkill "titledLinks" "[a](guide.md#part \"Double\") [b](guide.md 'Single') [c](guide.md (Paren))"
  addFile "${skillDir}/guide.md" "guide"
  whenHookRuns
  thenAllowed
}

testAcceptsAngleBracketTarget() {
  givenValidSkill "angleLink" "[guide](<my guide.md>)"
  addFile "${skillDir}/my guide.md" "guide"
  whenHookRuns
  thenAllowed
}

testAcceptsPercentEncodedTarget() {
  givenValidSkill "encodedLink" "[guide](my%20guide.md)"
  addFile "${skillDir}/my guide.md" "guide"
  whenHookRuns
  thenAllowed
}

testIgnoresLinksInBacktickFences() {
  givenValidSkill "backtickFence" $'```md\n[gone](missing.md)\n```'
  whenHookRuns
  thenAllowed
}

testIgnoresLinksInTildeFences() {
  givenValidSkill "tildeFence" $'~~~\n```\n[gone](missing.md)\n~~~'
  whenHookRuns
  thenAllowed
}

testIgnoresLinksInInlineCode() {
  givenValidSkill "inlineCode" "Write \`[gone](missing.md)\` for links"
  whenHookRuns
  thenAllowed
}

testResolvesLinksRelativeToContainingFile() {
  givenValidSkill "relativeToFile" "See references/guide.md and references/diagram.png"
  addFile "${skillDir}/references/guide.md" "![diagram](diagram.png)"
  addFile "${skillDir}/references/diagram.png" "png"
  whenHookRuns
  thenAllowed
}

testAcceptsReferenceLinkToScript() {
  givenValidSkill "referenceToScript" "See references/guide.md"
  addFile "${skillDir}/references/guide.md" "Run [it](../scripts/x.sh)"
  addFile "${skillDir}/scripts/x.sh" "echo hi"
  whenHookRuns
  thenAllowed
}

testRejectsAbsoluteLink() {
  givenValidSkill "absoluteLink" "[hosts](/etc/hosts)"
  whenHookRuns
  thenBlocked "links to absolute path \"/etc/hosts\""
}

testRejectsLinkOutsideSkill() {
  givenValidSkill "escapingLink" "[outside](../outside.md)"
  addFile "${skillDir}/../outside.md" "outside"
  whenHookRuns
  thenBlocked "links to \"../outside.md\", which is outside the skill directory"
}

testRejectsLinkIntoSiblingWithSharedPrefix() {
  givenValidSkill "siblingPrefix" "[old](../${SKILL_NAME}-old/x.md)"
  addFile "${skillDir}-old/x.md" "old"
  whenHookRuns
  thenBlocked "links to \"../${SKILL_NAME}-old/x.md\", which is outside the skill directory"
}

testRejectsMissingLinkTarget() {
  givenValidSkill "missingTarget" "[gone](missing.md#part)"
  whenHookRuns
  thenBlocked "links to \"missing.md\", which does not exist"
}

testRejectsBrokenLinkInReference() {
  givenValidSkill "brokenReferenceLink" "See references/guide.md"
  addFile "${skillDir}/references/guide.md" "[gone](missing.txt)"
  whenHookRuns
  thenBlocked "references/guide.md links to \"missing.txt\", which does not exist"
}

# --- D5m one level deep ---

testAcceptsReferenceLinkToSkillFile() {
  givenValidSkill "referenceToSkill" "See references/guide.md"
  addFile "${skillDir}/references/guide.md" "Back to [the skill](../SKILL.md) or [this part](guide.md#part)"
  whenHookRuns
  thenAllowed
}

testRejectsReferenceLinkingAnotherReference() {
  givenValidSkill "nestedReference" "See references/a.md and references/b.md"
  addFile "${skillDir}/references/a.md" "Continue in [b](b.md)"
  addFile "${skillDir}/references/b.md" "End"
  whenHookRuns "${skillDir}/references/b.md"
  thenBlocked "references/a.md links to \"b.md\"; reference files must link only to SKILL.md"
}

# --- D5n, D15, D26 orphaned references ---

testAcceptsMentionFollowedByPeriod() {
  givenValidSkill "mentionWithPeriod" "Details are in references/a.md."
  addFile "${skillDir}/references/a.md" "A"
  whenHookRuns
  thenAllowed
}

testAcceptsReferenceMentionedOnlyByEncodedLink() {
  givenValidSkill "encodedReferenceLink" "[guide](references/my%20guide.md)"
  addFile "${skillDir}/references/my guide.md" "guide"
  whenHookRuns
  thenAllowed
}

testAcceptsEncodedLinkFromSymlinkedSkillDir() {
  givenSkill "symlinkedEncodedLink" "${VALID_FRONTMATTER}" "[guide](references/my%20guide.md)" "real-dir"
  addFile "${skillDir}/references/my guide.md" "guide"
  ln -s real-dir "${fixturesDir}/symlinkedEncodedLink/${SKILL_NAME}"
  whenHookRuns "${fixturesDir}/symlinkedEncodedLink/${SKILL_NAME}/SKILL.md"
  thenAllowed
}

testAcceptsNonCanonicalEncodedLink() {
  givenValidSkill "nonCanonicalLink" "[guide](./references/../references/my%20guide.md)"
  addFile "${skillDir}/references/my guide.md" "guide"
  whenHookRuns
  thenAllowed
}

testRejectsLinkToLongerNameAsMention() {
  givenValidSkill "longerNameLink" "[old](references/a.md.bak)"
  addFile "${skillDir}/references/a.md" "A"
  addFile "${skillDir}/references/a.md.bak" "old"
  whenHookRuns
  thenBlocked "references/a.md is not mentioned"
}

testRejectsLinkWithTrailingSlashToFile() {
  givenValidSkill "trailingSlashLink" "[a](references/a.md/)"
  addFile "${skillDir}/references/a.md" "A"
  whenHookRuns
  thenBlocked "links to \"references/a.md/\", which does not exist"
}

testDoesNotCountTrailingSlashLinkAsMention() {
  givenValidSkill "trailingSlashMention" "[a](references/a.md/)"
  addFile "${skillDir}/references/a.md" "A"
  whenHookRuns
  thenBlocked "references/a.md is not mentioned"
}

testResolvesLinksThroughSymlinkedReferencesDirLexically() {
  givenValidSkill "symlinkedReferencesDir" "[guide](references/my%20guide.md)"
  addFile "${fixturesDir}/symlinkedReferencesDir/shared/my guide.md" "guide"
  ln -s ../shared "${skillDir}/references"
  whenHookRuns
  thenAllowed
}

testResolvesSymlinkedReferenceFileLexically() {
  givenValidSkill "symlinkedEncodedReference" "[guide](references/my%20guide.md)"
  addFile "${fixturesDir}/symlinkedEncodedReference/outside.md" "guide"
  mkdir -p "${skillDir}/references"
  ln -s ../../outside.md "${skillDir}/references/my guide.md"
  whenHookRuns
  thenAllowed
}

testRejectsUnmentionedReference() {
  givenValidSkill "orphanReference"
  addFile "${skillDir}/references/data.csv" "a,b"
  whenHookRuns
  thenBlocked "references/data.csv is not mentioned in SKILL.md"
}

testIgnoresHiddenReferenceFiles() {
  givenValidSkill "hiddenReference"
  addFile "${skillDir}/references/.DS_Store" "junk"
  whenHookRuns
  thenAllowed
}

testRejectsMentionWithLongerExtension() {
  givenValidSkill "longerExtension" "See references/a.md2"
  addFile "${skillDir}/references/a.md" "A"
  whenHookRuns
  thenBlocked "references/a.md is not mentioned"
}

testRejectsMentionWithExtraSuffix() {
  givenValidSkill "extraSuffix" "See references/a.md.old"
  addFile "${skillDir}/references/a.md" "A"
  whenHookRuns
  thenBlocked "references/a.md is not mentioned"
}

# --- D32 CLI mode ---

testCliAcceptsValidSkillDir() {
  givenValidSkill "cliValid"
  whenCliRuns "${skillDir}"
  thenOutputs "${EXIT_ALLOW}" "Valid skill: ${skillDir}"
}

testCliRejectsInvalidSkillDir() {
  givenSkillWithoutDescription "cliInvalid"
  whenCliRuns "${skillDir}"
  thenBlocked "Skill ${skillDir} violates" "description is required"
}

testCliReportsValidSkillsAmongInvalidOnes() {
  local validDir
  givenValidSkill "cliMixedValid"
  validDir="${skillDir}"
  givenSkillWithoutDescription "cliMixedInvalid"
  whenCliRuns "${validDir}" "${skillDir}"
  thenOutputs "${EXIT_BLOCK}" "Valid skill: ${validDir}"
}

testCliResetsViolationsBetweenSkills() {
  local invalidDir
  givenSkillWithoutDescription "cliMixedInvalidFirst"
  invalidDir="${skillDir}"
  givenValidSkill "cliMixedValidSecond"
  whenCliRuns "${invalidDir}" "${skillDir}"
  thenOutputs "${EXIT_BLOCK}" "Valid skill: ${skillDir}"
}

testCliRejectsDirWithoutSkillFile() {
  mkdir -p "${fixturesDir}/cliNoSkillFile/${SKILL_NAME}"
  whenCliRuns "${fixturesDir}/cliNoSkillFile/${SKILL_NAME}"
  thenBlocked "missing SKILL.md"
}

testCliChecksNameAgainstRealDirNameOfDot() {
  givenValidSkill "cliDot"
  whenCliRunsFrom "${skillDir}" .
  thenOutputs "${EXIT_ALLOW}" "Valid skill: ${skillDir}"
}

testCliPrintsUsageForHelp() {
  whenCliRuns --help
  thenOutputs "${EXIT_ALLOW}" "Usage:"
}

testHookModePrintsUsageToStderrWhenStdinIsTerminal() {
  local scriptVersion
  scriptVersion="$(script --version 2>&1)" || true
  if [[ "${scriptVersion}" != *util-linux* ]] || ! command -v timeout > /dev/null; then
    skip "needs util-linux script and timeout to provide a terminal"
    return
  fi
  whenHookRunsOnTerminalShowingOnlyStderr
  thenExits "${EXIT_USAGE}" "Usage:"
}

testCliRejectsEmptyOperandInsteadOfRunningHookMode() {
  givenSkillWithoutDescription "cliEmptyOperand"
  whenCliRuns "" "${skillDir}"
  thenExits "${EXIT_USAGE}" "Usage:"
}

testCliRejectsUnknownOption() {
  givenValidSkill "cliUnknownOption"
  whenCliRuns -x "${skillDir}"
  thenExits "${EXIT_USAGE}" "Usage:"
}


testCliPrintsUsageForShortHelp() {
  whenCliRuns -h
  thenOutputs "${EXIT_ALLOW}" "Usage:"
}

testCliReportsNonexistentPath() {
  whenCliRuns "${fixturesDir}/does-not-exist"
  thenBlocked "${fixturesDir}/does-not-exist does not exist"
}

testCliValidatesSkillFileOperandAsItsDir() {
  givenValidSkill "cliSkillFileOperand"
  whenCliRuns "${skillDir}/SKILL.md"
  thenOutputs "${EXIT_ALLOW}" "Valid skill: ${skillDir}"
}

testCliReportsInvalidSkillFileOperandByItsDir() {
  givenSkillWithoutDescription "cliInvalidSkillFileOperand"
  whenCliRuns "${skillDir}/SKILL.md"
  thenBlocked "Skill ${skillDir} violates" "description is required"
}

testCliRejectsOtherFileOperand() {
  givenValidSkill "cliOtherFileOperand"
  addFile "${skillDir}/notes.txt" "notes"
  whenCliRuns "${skillDir}/notes.txt"
  thenBlocked "${skillDir}/notes.txt is not a skill directory or its SKILL.md"
}

testCliValidatesSymlinkedDirByLinkName() {
  givenSkill "cliSymlinkedDir" "${VALID_FRONTMATTER}" "# Demo" "real-dir"
  ln -s real-dir "${fixturesDir}/cliSymlinkedDir/${SKILL_NAME}"
  whenCliRuns "cliSymlinkedDir/${SKILL_NAME}"
  thenOutputs "${EXIT_ALLOW}" "Valid skill: ${fixturesDir}/cliSymlinkedDir/${SKILL_NAME}"
}

testCliValidatesDotInsideSymlinkedDirByLinkName() {
  givenSkill "cliSymlinkedDot" "${VALID_FRONTMATTER}" "# Demo" "real-dir"
  ln -s real-dir "${fixturesDir}/cliSymlinkedDot/${SKILL_NAME}"
  whenCliRunsFrom "${fixturesDir}/cliSymlinkedDot/${SKILL_NAME}" .
  thenOutputs "${EXIT_ALLOW}" "Valid skill: ${fixturesDir}/cliSymlinkedDot/${SKILL_NAME}"
}

testCliExitsWithMessageWhenYqMissing() {
  local path
  givenValidSkill "cliMissingYq"
  path="$(pathWithout yq)"
  whenCliRunsWithPathFrom "${fixturesDir}" "${path}" "${skillDir}"
  thenExits "${EXIT_MISSING_DEPENDENCY}" "requires yq"
}

testCliReportsUnreadableSkillFileAndContinues() {
  local unreadableDir
  if (( EUID == 0 )); then
    skip "root can read files without read permission"
    return
  fi
  givenValidSkill "cliUnreadable"
  unreadableDir="${skillDir}"
  chmod 000 "${unreadableDir}/SKILL.md"
  givenValidSkill "cliReadableAfterUnreadable"
  whenCliRuns "${unreadableDir}" "${skillDir}"
  thenOutputs "${EXIT_BLOCK}" "Valid skill: ${skillDir}"
}

testCliReportsUnreadableSkillFile() {
  if (( EUID == 0 )); then
    skip "root can read files without read permission"
    return
  fi
  givenValidSkill "cliUnreadableOnly"
  chmod 000 "${skillDir}/SKILL.md"
  whenCliRuns "${skillDir}"
  thenBlocked "SKILL.md is not readable"
}





testCliExitsWithMessageWhenJqMissing() {
  local path
  givenValidSkill "cliMissingJq"
  path="$(pathWithout jq)"
  whenCliRunsWithPathFrom "${fixturesDir}" "${path}" "${skillDir}"
  thenExits "${EXIT_MISSING_DEPENDENCY}" "requires jq"
}

testCliRejectsOptionAfterDir() {
  givenValidSkill "cliOptionAfterDir"
  whenCliRuns "${skillDir}" -x
  thenExits "${EXIT_USAGE}" "Usage:"
}

testCliPrintsUsageForHelpAfterDir() {
  givenSkillWithoutDescription "cliHelpAfterDir"
  whenCliRuns "${skillDir}" -h
  thenOutputs "${EXIT_ALLOW}" "Usage:"
}

testCliRejectsSingleDash() {
  whenCliRuns -
  thenExits "${EXIT_USAGE}" "Usage:"
}

runTests "$@"
