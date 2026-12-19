#!/usr/bin/env bats
# Tests for the light first steps of `task ci` that the commit hook runs (_core/.githooks/pre-commit step 4,
# _core/.tooling/local-ci/commit_gate_checks.py): the contract table, docs-check and lint-versions.

load helpers

HOOK="${TEMPLATE_ROOT}/_core/.githooks/pre-commit"
LOCAL_CI="${TEMPLATE_ROOT}/_core/.tooling/local-ci"

# A derived repository on a feature branch that has the gate script and the three checks, a contract table that
# names its one test file, and a secret scan with nothing to find.
setup() {
    mk_derived_repo
    git checkout -q -b feature/work
    cp "${LOCAL_CI}/commit_gate_checks.py" "${LOCAL_CI}/check_test_contracts.py" "${LOCAL_CI}/lint-versions.sh" \
        .tooling/local-ci/
    cp "${TEMPLATE_ROOT}/_core/.tooling/repo/versions.yaml" .tooling/repo/
    mkdir tests "${BATS_TEST_TMPDIR}/bin"
    echo '#!/usr/bin/env bats' > tests/a.bats
    echo 'tests/contracts.txt | . | tests/**/*.bats' > .tooling/repo/test-areas.txt
    echo 'src/a.py | tests/a.bats | A holds.' > tests/contracts.txt
    mkdir src && touch src/a.py
    printf '#!/bin/sh\nexit 0\n' > "${BATS_TEST_TMPDIR}/bin/gitleaks"
    chmod +x "${BATS_TEST_TMPDIR}/bin/gitleaks"
    git add -A
}

run_hook() { run env PATH="${BATS_TEST_TMPDIR}/bin:${PATH}" bash "${HOOK}"; }

@test "a test file on no row of the contract table refuses the commit and names the task that runs the same check" {
    echo '#!/usr/bin/env bats' > tests/b.bats
    git add -A
    run_hook
    [ "$status" -eq 1 ]
    [[ "$output" == *"test file on no row: tests/b.bats"* ]] || return 1
    [[ "$output" == *"lint:test-contracts FAILED"* ]] || return 1
    [[ "$output" == *"Run \`task lint:test-contracts\` (or \`task ci\`)"* ]] || return 1
}

@test "a dead path in a document refuses the commit and the other steps still run" {
    echo 'See `src/gone.py` for details.' > README.md
    git add -A
    run_hook
    [ "$status" -eq 1 ]
    [[ "$output" == *"docs:check FAILED"* ]] || return 1
    [[ "$output" == *"lint:test-contracts passed"* ]] || return 1
    [[ "$output" == *"lint:versions passed"* ]] || return 1
}

@test "a repository with none of the three check files passes as before" {
    rm .tooling/local-ci/check_test_contracts.py .tooling/local-ci/docs-check.sh .tooling/local-ci/lint-versions.sh
    echo '#!/usr/bin/env bats' > tests/b.bats
    git add -A
    run_hook
    [ "$status" -eq 0 ]
    [[ "$output" != *"commit gate"* ]] || return 1
}

@test "a repository that does not have the gate script passes as before" {
    rm .tooling/local-ci/commit_gate_checks.py
    echo '#!/usr/bin/env bats' > tests/b.bats
    git add -A
    run_hook
    [ "$status" -eq 0 ]
}

@test "when every check passes the commit is made" {
    run_hook
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [[ "$output" == *"lint:test-contracts passed"* ]] || return 1
    [[ "$output" == *"docs:check passed"* ]] || return 1
    [[ "$output" == *"lint:versions passed"* ]] || return 1
    git config core.hooksPath "${BATS_TEST_TMPDIR}/hooks"
    mkdir "${BATS_TEST_TMPDIR}/hooks"
    cp "${HOOK}" "${BATS_TEST_TMPDIR}/hooks/pre-commit"
    PATH="${BATS_TEST_TMPDIR}/bin:${PATH}" git commit -q -m "feat: a"
    [ "$(git rev-list --count HEAD)" -eq 1 ]
}
