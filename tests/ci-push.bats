#!/usr/bin/env bats
# Tests for what the shipped ci.yml does after a push to the base branch: it follows the repository's base_branch,
# runs every test, and is not cancelled by the next push.

CI_YML="${BATS_TEST_DIRNAME}/../_core/.github/workflows/ci.yml"

setup() {
    cd "${BATS_TEST_TMPDIR}" || return 1
    mkdir -p .tooling/repo
}

# base_output — run the step of ci.yml that reads the base branch, in the shell Actions uses, and print what it hands on.
base_output() {
    awk '/^        id: base$/ { step = 1; next }
         step && /^        run: \|$/ { body = 1; next }
         body && /^          / { print substr($0, 11); next }
         body { exit }' "${CI_YML}" > read-base.sh
    [ -s read-base.sh ] || return 1
    : > output
    GITHUB_OUTPUT="${PWD}/output" bash -eo pipefail read-base.sh || return 1
    cat output
}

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

@test "a push runs the gates on the base branch only, with every test selected, and is never cancelled" {
    grep -qE '^  push:$' "${CI_YML}"
    grep -qF "(github.event_name != 'push' || github.ref_name == needs.choices.outputs.base_branch)" "${CI_YML}"
    grep -qF "TEST_SELECT: \${{ github.event_name == 'push' && 'all' || '' }}" "${CI_YML}"
    grep -qF "cancel-in-progress: \${{ github.event_name != 'push' }}" "${CI_YML}"
}
