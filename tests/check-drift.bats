#!/usr/bin/env bats
# Tests for _core/.tooling/template/check_drift.py (the drift of a repository from the template) and the
# commit hook step that runs it.

load helpers

setup_file() {
    export_identity
    mk_template_clone "${BATS_FILE_TMPDIR}/template"
    mk_target "${BATS_FILE_TMPDIR}/repo"
    python3 "${BATS_FILE_TMPDIR}/template/_core/.tooling/template/sync.py" --into "${BATS_FILE_TMPDIR}/repo"
    # the declaration `task init` writes into a repository, which the hook's lint-versions step reads
    mkdir -p "${BATS_FILE_TMPDIR}/repo/.tooling/repo"
    cp "${TEMPLATE_ROOT}/_core/.tooling/repo/versions.yaml" "${BATS_FILE_TMPDIR}/repo/.tooling/repo/"
    cd "${BATS_FILE_TMPDIR}/repo" && commit_all "take the template"
}

setup() {
    export_identity
    cp -R "${BATS_FILE_TMPDIR}/repo" "${BATS_TEST_TMPDIR}/repo"
    cd "${BATS_TEST_TMPDIR}/repo"
    # a secret scan with nothing to find, so the hook's later steps are what a test sees
    mkdir "${BATS_TEST_TMPDIR}/bin"
    printf '#!/bin/sh\nexit 0\n' > "${BATS_TEST_TMPDIR}/bin/gitleaks"
    chmod +x "${BATS_TEST_TMPDIR}/bin/gitleaks"
}

drift() { run python3 .tooling/template/check_drift.py; }
hook() { run env PATH="${BATS_TEST_TMPDIR}/bin:${PATH}" bash .githooks/pre-commit; }

# expect_red <text of a finding> — the check and the hook both refuse and name it.
expect_red() {
    drift
    [ "$status" -eq 1 ] || { echo "$output"; return 1; }
    [[ "$output" == *"$1"* ]] || { echo "$output"; return 1; }
    hook
    [ "$status" -eq 1 ] || { echo "$output"; return 1; }
    [[ "$output" == *"$1"* ]] || { echo "$output"; return 1; }
}

expect_clean() {
    drift
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    hook
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "a repository that just took the template is clean" {
    expect_clean
}

@test "a changed template file is refused, in the work tree and in the index" {
    echo "# mine" >> .tooling/local-ci/clean.sh
    expect_red ".tooling/local-ci/clean.sh: changed in the work tree"
    git add .tooling/local-ci/clean.sh
    git show HEAD:.tooling/local-ci/clean.sh > .tooling/local-ci/clean.sh
    expect_red ".tooling/local-ci/clean.sh: changed in the index"
}

@test "choices changed without taking the template again are refused with the command that fixes it, and the sync clears it" {
    echo 'ci_runner: macos-latest' > .tooling/repo/repo-choices.yaml
    expect_red ".github/workflows/ci.yml: does not hold the values of .tooling/repo/repo-choices.yaml in the work tree; run \`task template:sync\`"
    python3 "${BATS_FILE_TMPDIR}/template/_core/.tooling/template/sync.py" --into "${PWD}"
    expect_clean
}

@test "staged choices whose ci.yml is not staged with them are refused in the index" {
    echo 'ci_runner: macos-latest' > .tooling/repo/repo-choices.yaml
    python3 "${BATS_FILE_TMPDIR}/template/_core/.tooling/template/sync.py" --into "${PWD}"
    git add .tooling/repo/repo-choices.yaml
    expect_red "in the index; run \`task template:sync\` and stage what it wrote"
    git add -A
    expect_clean
}

@test "a choice the sync would not accept is refused with its line" {
    echo 'ci_shards: 21' > .tooling/repo/repo-choices.yaml
    expect_red ".tooling/repo/repo-choices.yaml: ci_shards is not a whole number from 1 to 20: ci_shards: 21"
}

@test "a repository that keeps its own ci.yml is not held to its choices" {
    echo '# mine' >> .github/workflows/ci.yml
    mkdir -p .tooling/repo
    echo '!.github/workflows/ci.yml  # runs on a runner of its own' > .tooling/repo/template-paths.txt
    echo 'ci_runner: macos-latest' > .tooling/repo/repo-choices.yaml
    git add -A
    expect_clean
}

@test "a removed template file and a changed mode are refused" {
    rm .tooling/local-ci/audit.sh
    expect_red ".tooling/local-ci/audit.sh: removed in the work tree"
    git show HEAD:.tooling/local-ci/audit.sh > .tooling/local-ci/audit.sh
    chmod -x .tooling/local-ci/audit.sh
    expect_red ".tooling/local-ci/audit.sh: mode 100644 in the work tree"
}

@test "an exclusion lets the repository keep its own file, and one without a reason is refused" {
    echo "# mine" >> .tooling/local-ci/clean.sh
    mkdir -p .tooling/repo
    echo '!.tooling/local-ci/clean.sh  # this repository cleans more' > .tooling/repo/template-paths.txt
    git add -A
    expect_clean
    echo '!.tooling/local-ci/clean.sh' > .tooling/repo/template-paths.txt
    expect_red "the exclusion of .tooling/local-ci/clean.sh has no reason"
}

@test "a shipped file dropped from the lock is refused" {
    grep -v ' .tooling/local-ci/clean.sh$' .tooling/repo/template-lock.txt > lock.new
    mv lock.new .tooling/repo/template-lock.txt
    expect_red ".tooling/local-ci/clean.sh: shipped by the template and not on the lock"
}

@test "a missing lock is refused, also when only the commit would miss it" {
    mv .tooling/repo/template-lock.txt "${BATS_TEST_TMPDIR}/lock"
    expect_red "no lock"
    mv "${BATS_TEST_TMPDIR}/lock" .tooling/repo/template-lock.txt
    git rm -q --cached .tooling/repo/template-lock.txt
    expect_red "not in the index"
}

@test "a first sync that is not staged yet passes, and staging it without its lock is refused" {
    git update-ref -d HEAD
    git read-tree --empty
    expect_clean
    git add .tooling/template
    expect_red "not in the index"
}

@test "a template task excluded or replaced is refused, also one the root then redefines" {
    sed -i.bak 's/^    flatten: true$/    flatten: true\n    excludes: [lint:template]/' Taskfile.yml
    expect_red "task lint:template: the template's task is not there"
    printf '  lint:template:\n    cmds: [echo ok]\n' >> Taskfile.yml
    expect_red "task lint:template: the template's task is replaced"
}

@test "a repository that no longer includes the common tasks is refused" {
    printf 'version: "3"\ntasks:\n  ci:\n    cmds: [echo ok]\n' > Taskfile.yml
    expect_red "task docs:check: the template's task is not there"
}

@test "audit and gen-notices may be excluded and rewritten" {
    sed -i.bak 's/^    flatten: true$/    flatten: true\n    excludes: [audit, gen-notices]/' Taskfile.yml
    printf '  gen-notices:\n    cmds: [echo mine]\n' >> Taskfile.yml
    # the workflow's README still names `task audit`, which the repository no longer has
    echo "task audit" > .tooling/repo/docs-check-ignore.txt
    expect_clean
}
