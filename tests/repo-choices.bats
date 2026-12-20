#!/usr/bin/env bats
# Tests for what a repository chooses in .tooling/repo/repo-choices.yaml: the runner the sync writes into the
# shipped ci.yml for the gates, and the base of a pull request that `task pr:create` opens.

load helpers

setup_file() { synced_repo_file; }

setup() { synced_repo_setup; }

CHOICES=.tooling/repo/repo-choices.yaml
CI_YML=.github/workflows/ci.yml

# pr_create [<VAR=value>...] — `task pr:create` with a stand-in for the machine's script, which prints the base.
pr_create() {
    local home="${BATS_TEST_TMPDIR}/home"
    mkdir -p "${home}/.git-hooks/scripts"
    printf '%s\n' 'while [ $# -gt 1 ]; do [ "$1" = --base ] && echo "base=$2"; shift 2; done' \
        > "${home}/.git-hooks/scripts/pr-create.sh"
    run env -u BASE HOME="${home}" task pr:create TITLE=t BODY_FILE=body.md "$@"
}

@test "without the choices file, or without its lines, the gates run on ubuntu-latest and a pull request goes to develop" {
    [ ! -e "${CHOICES}" ]
    cmp "${CI_YML}" "${TEMPLATE}/_core/${CI_YML}"
    [ "$(choice_lines ci_runner)" = "    runs-on: ubuntu-latest   # choice: ci_runner" ]
    pr_create
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [[ "$output" == *"base=develop"* ]] || { echo "${output}"; false; }
    take_choices '# nothing chosen'
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    cmp "${CI_YML}" "${TEMPLATE}/_core/${CI_YML}"
    pr_create
    [[ "$output" == *"base=develop"* ]] || { echo "${output}"; false; }
}

@test "a repository's ci_runner is written into the runner of the gates, however it is quoted" {
    for line in 'ci_runner: macos-latest' 'ci_runner: "macos-latest"  # signs the app' $'ci_runner: \'macos-latest\'\r'; do
        take_choices "${line}"
        [ "$status" -eq 0 ] || { echo "${line}: ${output}"; false; }
        [ "$(choice_lines ci_runner)" = "    runs-on: macos-latest   # choice: ci_runner" ] || { echo "${line}"; false; }
    done
}

@test "a ci_runner that is no label stops the sync and leaves ci.yml and the lock as they were" {
    for line in 'ci_runner:' 'ci_runner: [self-hosted, macos]' $'ci_runner: a\nci_runner: b'; do
        take_choices "${line}"
        [ "$status" -eq 1 ] || { echo "${line} passed: ${output}"; false; }
        [[ "$output" == *"ci_runner is not one runner label"* ]] || { echo "${output}"; false; }
        [[ "$output" == *"nothing was synced"* ]] || { echo "${output}"; false; }
        [ -z "$(git status --porcelain -- "${CI_YML}" .tooling/repo/template-lock.txt)" ]
    done
}

@test "a repository's base_branch is the base of a pull request, and BASE= comes before it" {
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
