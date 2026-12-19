#!/usr/bin/env bats
# Tests for what the shipped ci.yml does after a push to the base branch: it follows the repository's base_branch,
# runs the tests the push's changes need or, by the repository's choice, every test, and is not cancelled by the next push.

CI_YML="${BATS_TEST_DIRNAME}/../_core/.github/workflows/ci.yml"

setup() {
    cd "${BATS_TEST_TMPDIR}" || return 1
    mkdir -p .tooling/repo
}

# step_output <step id> — run the step of ci.yml with that id, in the shell Actions uses, and print what it hands on.
step_output() {
    awk -v id="        id: $1" '$0 == id { step = 1; next }
         step && /^        run: \|$/ { body = 1; next }
         body && /^          / { print substr($0, 11); next }
         body { exit }' "${CI_YML}" > read-step.sh
    [ -s read-step.sh ] || return 1
    : > output
    GITHUB_OUTPUT="${PWD}/output" bash -eo pipefail read-step.sh || return 1
    cat output
}

base_output() { step_output base; }
push_select_output() { step_output push_select; }

@test "the base branch a push follows is the repository's base_branch, develop without one" {
    [ "$(base_output)" = "base_branch=develop" ]
    for line in 'base_branch: master' 'base_branch: "master"  # the trunk' $'base_branch: \'master\'\r'; do
        printf '%s\n' "${line}" > .tooling/repo/repo-choices.yaml
        [ "$(base_output)" = "base_branch=master" ] || { echo "${line}: $(base_output)"; false; }
    done
    for line in 'base_branch:' 'base_branch: two names' $'base_branch: a\nbase_branch: b'; do
        printf '%s\n' "${line}" > .tooling/repo/repo-choices.yaml
        run base_output
        [ "$status" -ne 0 ]
        [[ "$output" == *"base_branch is not one branch name"* ]] || { echo "${output}"; false; }
    done
}

@test "a push runs the gates on the base branch only, with the tests its changes need selected without a choice, and is never cancelled; a run by hand or on a schedule selects every test" {
    grep -qE '^  push:$' "${CI_YML}"
    grep -qF "(github.event_name != 'push' || github.ref_name == needs.choices.outputs.base_branch)" "${CI_YML}"
    grep -qF "TEST_SELECT: \${{ ((github.event_name == 'push' && needs.choices.outputs.push_select == 'all') || github.event_name == 'workflow_dispatch' || github.event_name == 'schedule') && 'all' || '' }}" "${CI_YML}"
    grep -qF "cancel-in-progress: \${{ github.event_name != 'push' }}" "${CI_YML}"
}

@test "what a push selects is diff without a ci_push_select line, and diff or all as the repository writes it" {
    [ "$(push_select_output)" = "push_select=diff" ]
    printf '%s\n' 'ci_runner: macos-latest' > .tooling/repo/repo-choices.yaml
    [ "$(push_select_output)" = "push_select=diff" ]
    for line in 'ci_push_select: diff' 'ci_push_select: "diff"  # the push'"'"'s own changes' $'ci_push_select: \'diff\'\r'; do
        printf '%s\n' "${line}" > .tooling/repo/repo-choices.yaml
        [ "$(push_select_output)" = "push_select=diff" ] || { echo "${line}: $(push_select_output)"; false; }
    done
    printf '%s\n' 'ci_push_select: all' > .tooling/repo/repo-choices.yaml
    [ "$(push_select_output)" = "push_select=all" ]
}

@test "a ci_push_select that is neither diff nor all stops the run" {
    for line in 'ci_push_select:' 'ci_push_select: sometimes' 'ci_push_select: diff all' $'ci_push_select: diff\nci_push_select: all'; do
        printf '%s\n' "${line}" > .tooling/repo/repo-choices.yaml
        run push_select_output
        [ "$status" -ne 0 ]
        [[ "$output" == *"ci_push_select is not diff or all"* ]] || { echo "${line}: ${output}"; false; }
    done
}

@test "with diff, or without a line, a push sets no TEST_SELECT and hands the commit before the push to the selection as TEST_BASE" {
    grep -qF "TEST_BASE: \${{ github.event_name == 'push' && needs.choices.outputs.push_select == 'diff' && github.event.before || '' }}" "${CI_YML}"
    grep -qF "push_select: \${{ steps.push_select.outputs.push_select }}" "${CI_YML}"
}
