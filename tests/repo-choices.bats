#!/usr/bin/env bats
# Tests for what a repository chooses in .tooling/repo/repo-choices.yaml: the runner the shipped ci.yml
# runs the gates on, and the base of a pull request that `task pr:create` opens.

load helpers

setup_file() {
    export_identity
    mk_template_clone "${BATS_FILE_TMPDIR}/template"
}

setup() {
    export_identity
    TEMPLATE="${BATS_FILE_TMPDIR}/template"
    REPO="${BATS_TEST_TMPDIR}/repo"
    mk_target "${REPO}"
    cd "${REPO}"
}

CHOICES=.tooling/repo/repo-choices.yaml

# ci_output — run the step of the shipped ci.yml that reads the runner, in the shell Actions uses, and
# print what it hands to the gates job.
ci_output() {
    awk '/^        id: read$/ { step = 1; next }
         step && /^        run: \|$/ { body = 1; next }
         body && /^          / { print substr($0, 11); next }
         body { exit }' .github/workflows/ci.yml > "${BATS_TEST_TMPDIR}/read.sh"
    [ -s "${BATS_TEST_TMPDIR}/read.sh" ] || return 1
    : > "${BATS_TEST_TMPDIR}/output"
    GITHUB_OUTPUT="${BATS_TEST_TMPDIR}/output" bash -eo pipefail "${BATS_TEST_TMPDIR}/read.sh" || return 1
    cat "${BATS_TEST_TMPDIR}/output"
}

# pr_create [<VAR=value>...] — `task pr:create` with a stand-in for the machine's script, which prints the base.
pr_create() {
    local home="${BATS_TEST_TMPDIR}/home"
    mkdir -p "${home}/.git-hooks/scripts"
    printf '%s\n' 'while [ $# -gt 1 ]; do [ "$1" = --base ] && echo "base=$2"; shift 2; done' \
        > "${home}/.git-hooks/scripts/pr-create.sh"
    run env -u BASE HOME="${home}" task pr:create TITLE=t BODY_FILE=body.md "$@"
}

@test "without the choices file, or without its lines, the gates run on ubuntu-latest and a pull request goes to develop" {
    first_sync
    [ ! -e "${CHOICES}" ]
    for content in none '# nothing chosen'; do
        if [ "${content}" != none ]; then mkdir -p "${CHOICES%/*}" && echo "${content}" > "${CHOICES}"; fi
        [ "$(ci_output)" = "ci_runner=ubuntu-latest" ] || { echo "${content}: $(ci_output)"; false; }
        pr_create
        [ "$status" -eq 0 ] || { echo "$output"; false; }
        [[ "$output" == *"base=develop"* ]] || { echo "${content}: ${output}"; false; }
    done
}

@test "a repository's ci_runner is the runner of the gates, and a value that is no label stops the run" {
    first_sync
    grep -qF 'runs-on: ${{ needs.choices.outputs.ci_runner }}' .github/workflows/ci.yml
    for line in 'ci_runner: macos-latest' 'ci_runner: "macos-latest"  # signs the app' $'ci_runner: \'macos-latest\'\r'; do
        printf '%s\n' "${line}" > "${CHOICES}"
        [ "$(ci_output)" = "ci_runner=macos-latest" ] || { echo "${line}: $(ci_output)"; false; }
    done
    for line in 'ci_runner:' 'ci_runner: [self-hosted, macos]' $'ci_runner: a\nci_runner: b'; do
        printf '%s\n' "${line}" > "${CHOICES}"
        run ci_output
        [ "$status" -eq 1 ] || { echo "${line} passed: ${output}"; false; }
        [[ "$output" == *"ci_runner is not one runner label"* ]] || { echo "${output}"; false; }
    done
}

@test "a repository's base_branch is the base of a pull request, and BASE= comes before it" {
    first_sync
    for line in 'base_branch: main' 'base_branch: "main"  # one branch'; do
        printf '%s\n' "${line}" > "${CHOICES}"
        pr_create
        [ "$status" -eq 0 ] || { echo "$output"; false; }
        [[ "$output" == *"base=main"* ]] || { echo "${line}: ${output}"; false; }
    done
    pr_create BASE=release/next
    [[ "$output" == *"base=release/next"* ]] || { echo "$output"; false; }
    echo 'base_branch: two words' > "${CHOICES}"
    pr_create
    [ "$status" -ne 0 ] || { echo "$output"; false; }
    [[ "$output" == *"base_branch is not one branch name"* ]] || return 1
    [[ "$output" != *"base="[a-z]* ]] || { echo "$output"; false; }
}
