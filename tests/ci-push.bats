#!/usr/bin/env bats
# Tests for what the shipped ci.yml does after a push to the base branch: it follows the repository's base_branch,
# runs the tests the push's changes need or, by the repository's choice, every test, and is not cancelled by the next
# push. The sync writes the two choices into the lines of ci.yml that end with their mark.

load helpers

setup_file() { synced_repo_file; }

setup() { synced_repo_setup; }

TEMPLATE_CI_YML="${BATS_TEST_DIRNAME}/../_core/.github/workflows/ci.yml"

@test "the base branch a push follows is the repository's base_branch, develop without one" {
    [[ "$(choice_lines base_branch)" == *"|| 'develop' == github.ref_name) }}"* ]]
    for line in 'base_branch: master' 'base_branch: "master"  # the trunk' $'base_branch: \'master\'\r'; do
        take_choices "${line}"
        [ "$status" -eq 0 ] || { echo "${line}: ${output}"; false; }
        [[ "$(choice_lines base_branch)" == *"|| 'master' == github.ref_name) }}"* ]] || { echo "${line}"; false; }
    done
}

@test "a base_branch that is not one branch name stops the sync and changes nothing" {
    for line in 'base_branch:' 'base_branch: two names' $'base_branch: a\nbase_branch: b'; do
        take_choices "${line}"
        [ "$status" -eq 1 ] || { echo "${line} passed: ${output}"; false; }
        [[ "$output" == *"base_branch is not one branch name"* ]] || { echo "${output}"; false; }
        [ -z "$(git status --porcelain -- .github .tooling/repo/template-lock.txt)" ]
    done
}

@test "a push runs the gates on the base branch only, with the tests its changes need selected without a choice, and is never cancelled; a run by hand or on a schedule selects every test" {
    grep -qE '^  push:$' "${TEMPLATE_CI_YML}"
    grep -qF "(github.event_name != 'push' || 'develop' == github.ref_name)" "${TEMPLATE_CI_YML}"
    grep -qF "TEST_SELECT: \${{ ((github.event_name == 'push' && 'diff' == 'all') || github.event_name == 'workflow_dispatch' || github.event_name == 'schedule') && 'all' || '' }}" "${TEMPLATE_CI_YML}"
    grep -qF "cancel-in-progress: \${{ github.event_name != 'push' }}" "${TEMPLATE_CI_YML}"
}

@test "what a push selects is diff without a ci_push_select line, and diff or all as the repository writes it" {
    [[ "$(choice_lines ci_push_select)" == *"'diff' == 'all'"*"'diff' == 'diff'"* ]]
    take_choices 'ci_runner: macos-latest'
    [ "$status" -eq 0 ] || { echo "${output}"; false; }
    [ "$(choice_lines ci_push_select | grep -c "'diff' == '")" -eq 2 ]
    for line in 'ci_push_select: diff' 'ci_push_select: "diff"  # the push'"'"'s own changes' $'ci_push_select: \'diff\'\r'; do
        take_choices "${line}"
        [ "$status" -eq 0 ] || { echo "${line}: ${output}"; false; }
        [ "$(choice_lines ci_push_select | grep -c "'diff' == '")" -eq 2 ] || { echo "${line}"; false; }
    done
    take_choices 'ci_push_select: all'
    [ "$status" -eq 0 ] || { echo "${output}"; false; }
    # TEST_SELECT is `all` after a push, and TEST_BASE is empty: the push reads no change.
    [[ "$(choice_lines ci_push_select)" == *"&& 'all' == 'all')"*"&& 'all' == 'diff' &&"* ]] || { choice_lines ci_push_select; false; }
}

@test "a ci_push_select that is neither diff nor all stops the sync and changes nothing" {
    for line in 'ci_push_select:' 'ci_push_select: sometimes' 'ci_push_select: diff all' $'ci_push_select: diff\nci_push_select: all'; do
        take_choices "${line}"
        [ "$status" -eq 1 ] || { echo "${line} passed: ${output}"; false; }
        [[ "$output" == *"ci_push_select is not diff or all"* ]] || { echo "${line}: ${output}"; false; }
        [ -z "$(git status --porcelain -- .github .tooling/repo/template-lock.txt)" ]
    done
}

@test "with diff, or without a line, a push sets no TEST_SELECT and hands the commit before the push to the selection as TEST_BASE" {
    grep -qF "TEST_BASE: \${{ github.event_name == 'push' && 'diff' == 'diff' && github.event.before || '' }}" "${TEMPLATE_CI_YML}"
}
