#!/usr/bin/env bats
# Tests for _core/.tooling/template/sync.py (taking the template's files), for the template's own check
# of its shipped list (.tooling/local-ci/check_paths_list.py), and for what a repository chooses in
# .tooling/repo/repo-choices.yaml for the shipped ci.yml and `task pr:create`.

load helpers

LOCK=.tooling/repo/template-lock.txt
SHIPPED=.tooling/local-ci/clean.sh

setup_file() {
    export_identity
    mk_template_clone "${BATS_FILE_TMPDIR}/template"
}

setup() {
    export_identity
    TEMPLATE="${BATS_TEST_TMPDIR}/template"
    REPO="${BATS_TEST_TMPDIR}/repo"
    cp -R "${BATS_FILE_TMPDIR}/template" "${TEMPLATE}"
    mk_target "${REPO}"
    cd "${REPO}"
}

# first_sync — take the template and commit it.
first_sync() {
    sync_into "${TEMPLATE}" "${REPO}"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    commit_all "take the template"
}

# template_commit_all <message>
template_commit_all() { (cd "${TEMPLATE}" && commit_all "$1"); }

shipped_paths() { grep -vE '^(#|!|\?|$)' "${TEMPLATE}/_core/.tooling/template/paths.base.txt"; }

@test "a first sync writes the shipped files, adds the missing ones, writes the lock and names the commit" {
    sync_into "${TEMPLATE}" "${REPO}"
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [ "$(head -1 "${LOCK}")" = "# template: $(git -C "${TEMPLATE}" rev-parse HEAD)" ]
    [ "$(grep -v '^#' "${LOCK}" | cut -d' ' -f3)" = "$(shipped_paths | LC_ALL=C sort)" ]
    cmp "${SHIPPED}" "${TEMPLATE}/_core/${SHIPPED}"
    [ -x .githooks/pre-commit ]
    [ -f .github/actions/setup/action.yml ]
    [ ! -e README.md ]
    [[ "$output" == *"--pathspec-from-file="* ]] || return 1
}

@test "an old version of a template file is updated, one the template never had stops the sync" {
    mkdir -p "$(dirname "${SHIPPED}")"
    cp "${TEMPLATE}/_core/${SHIPPED}" "${SHIPPED}"
    echo "# newer" >> "${TEMPLATE}/_core/${SHIPPED}"
    template_commit_all "newer clean"
    echo "# mine" > .tooling/local-ci/audit.sh
    sync_into "${TEMPLATE}" "${REPO}"
    [ "$status" -eq 1 ]
    [[ "$output" == *".tooling/local-ci/audit.sh: holds a version the template never had"* ]] || return 1
    [[ "$output" != *"clean.sh: holds"* ]] || return 1
    [ ! -e "${LOCK}" ]
    [ ! -e .githooks/pre-commit ]
    run env TEMPLATE_OVERWRITE=1 python3 "${TEMPLATE}/_core/.tooling/template/sync.py" --into "${REPO}"
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    cmp "${SHIPPED}" "${TEMPLATE}/_core/${SHIPPED}"
    cmp .tooling/local-ci/audit.sh "${TEMPLATE}/_core/.tooling/local-ci/audit.sh"
}

@test "a file changed or removed since the last sync is named and nothing is written" {
    first_sync
    echo "# mine" >> .tooling/local-ci/audit.sh
    rm .tooling/local-ci/doctor.sh
    echo "# newer" >> "${TEMPLATE}/_core/${SHIPPED}"
    template_commit_all "newer clean"
    before="$(cat "${LOCK}")"
    sync_into "${TEMPLATE}" "${REPO}"
    [ "$status" -eq 1 ]
    [[ "$output" == *"audit.sh: changed here since the last sync"* ]] || return 1
    [[ "$output" == *"doctor.sh: removed here since the last sync"* ]] || return 1
    ! grep -q '# newer' "${SHIPPED}"
    [ "$(cat "${LOCK}")" = "${before}" ]
}

@test "a later sync follows the template: updated, added and removed files, the repository's own left alone" {
    first_sync
    echo "mine" > .github/actions/setup/action.yml
    (cd "${TEMPLATE}/_core" && echo "# newer" >> "${SHIPPED}" && rm .tooling/runners/run_scripts.py \
        && echo "new" > .tooling/local-ci/new.sh \
        && sed -i.bak -e 's|^.tooling/runners/run_scripts.py$|.tooling/local-ci/new.sh|' .tooling/template/paths.base.txt \
        && rm .tooling/template/paths.base.txt.bak)
    template_commit_all "newer template"
    sync_into "${TEMPLATE}" "${REPO}"
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    grep -q '# newer' "${SHIPPED}"
    [ -f .tooling/local-ci/new.sh ]
    [ ! -e .tooling/runners/run_scripts.py ]
    ! grep -q 'run_scripts.py' "${LOCK}"
    [ "$(cat .github/actions/setup/action.yml)" = "mine" ]
    run git status --porcelain
    [[ "$output" == *"D .tooling/runners/run_scripts.py"* ]] || return 1
    # the printed command commits what the sync touched, removal included
    git add -A --pathspec-from-file=.git/template-sync.pathspec
    run git status --porcelain
    [[ "$output" != *"??"* ]] || return 1
}

@test "a file the repository keeps as its own is left alone and leaves the lock" {
    first_sync
    echo "# mine" >> "${SHIPPED}"
    echo "!${SHIPPED}  # this repository cleans more" > .tooling/repo/template-paths.txt
    sync_into "${TEMPLATE}" "${REPO}"
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    grep -q '# mine' "${SHIPPED}"
    ! grep -q " ${SHIPPED}\$" "${LOCK}"
    [[ "$output" == *"this repository cleans more"* ]] || return 1
}

@test "an exclusion without a reason stops the sync" {
    mkdir -p .tooling/repo
    echo "!${SHIPPED}" > .tooling/repo/template-paths.txt
    sync_into "${TEMPLATE}" "${REPO}"
    [ "$status" -eq 1 ]
    [[ "$output" == *"has no reason"* ]] || return 1
    [ ! -e "${SHIPPED}" ]
}

@test "the repository's own sync hands over to the template it is pointed at" {
    first_sync
    echo "# newer" >> "${TEMPLATE}/_core/${SHIPPED}"
    template_commit_all "newer clean"
    run env TEMPLATE_PATH="${TEMPLATE}" python3 .tooling/template/sync.py
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    grep -q '# newer' "${SHIPPED}"
}

@test "without a local template, the sync clones the template's develop" {
    first_sync
    echo "# newer" >> "${TEMPLATE}/_core/${SHIPPED}"
    template_commit_all "newer clean"
    # the template's address answered by the fixture, so no network is used
    run env GIT_CONFIG_COUNT=1 "GIT_CONFIG_KEY_0=url.file://${TEMPLATE}.insteadOf" \
        GIT_CONFIG_VALUE_0=https://github.com/Synforger/personal-template.git \
        python3 .tooling/template/sync.py
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    grep -q '# newer' "${SHIPPED}"
}

@test "the sync refuses the template itself and a folder that is not a repository" {
    sync_into "${TEMPLATE}" "${TEMPLATE}"
    [ "$status" -eq 1 ]
    [[ "$output" == *"the template itself"* ]] || return 1
    mkdir "${BATS_TEST_TMPDIR}/plain"
    sync_into "${TEMPLATE}" "${BATS_TEST_TMPDIR}/plain"
    [ "$status" -eq 1 ]
    [[ "$output" == *"not the root of a git repository"* ]] || return 1
}

@test "the template's list check names an unlisted file, a lost one, a placeholder and a drifted root copy" {
    local tree="${BATS_TEST_TMPDIR}/tree"
    copy_template "${tree}"
    git -C "${tree}" init -q .
    run python3 "${tree}/.tooling/local-ci/check_paths_list.py"
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    touch "${tree}/_core/unlisted.txt"
    rm "${tree}/_core/docs/logo.png"
    echo '{{repo_name}}' >> "${tree}/_core/CONTRIBUTING.md"
    echo '# drifted' >> "${tree}/.githooks/pre-commit"
    run python3 "${tree}/.tooling/local-ci/check_paths_list.py"
    [ "$status" -eq 1 ]
    [[ "$output" == *"_core/unlisted.txt: on no line"* ]] || return 1
    [[ "$output" == *"does not have: docs/logo.png"* ]] || return 1
    [[ "$output" == *"_core/CONTRIBUTING.md: a shipped file holds a placeholder"* ]] || return 1
    [[ "$output" == *".githooks/pre-commit: differs from _core/.githooks/pre-commit"* ]] || return 1
}

# --- the repository's choices: the CI runner and the base of a pull request -------------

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
