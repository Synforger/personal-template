#!/usr/bin/env bats
# Tests for _core/.tooling/local-ci/check_test_contracts.py (every test file is tied to a promise).

load helpers

CHECK="${TEMPLATE_ROOT}/_core/.tooling/local-ci/check_test_contracts.py"

# A repository with a source file and a test for the root and for a screen under frontend/.
setup() {
    cd "${BATS_TEST_TMPDIR}"
    git init -q .
    mkdir -p src tests/deep .tooling/repo frontend/src frontend/tests
    touch src/a.py tests/test_a.py tests/deep/test_b.py frontend/src/a.js frontend/tests/a.test.js
    printf '%s\n' '# areas' \
        'tests/contracts.txt | . | tests/**/test_*.py' \
        'frontend/tests/contracts.txt | frontend | frontend/tests/**/*.test.js' > .tooling/repo/test-areas.txt
    printf '%s\n' '# comment' \
        'src/a.py | tests/test_a.py | A holds.' \
        'GET /a b | tests/deep/test_b.py | A door answers.' > tests/contracts.txt
    echo 'src/a.js | tests/a.test.js | The screen holds.' > frontend/tests/contracts.txt
}

check() { run python3 "${CHECK}" --root .; }

@test "tables that name every test file pass, each with paths from its own base" {
    check
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [[ "$output" == *"tests/contracts.txt: 2 of 2 test files named by 2 rows"* ]] || return 1
    [[ "$output" == *"frontend/tests/contracts.txt: 1 of 1 test files named by 1 rows"* ]] || return 1
}

@test "a test file on no row is named, also one git has not been told of" {
    touch tests/test_new.py
    check
    [ "$status" -eq 1 ]
    [[ "$output" == *"test file on no row: tests/test_new.py"* ]]
}

@test "a row naming a test file or a guarded path that is not there is named" {
    printf '%s\n' 'src/gone.py | tests/test_gone.py | Gone holds.' >> tests/contracts.txt
    check
    [ "$status" -eq 1 ]
    [[ "$output" == *"no such test file: tests/test_gone.py"* ]] || return 1
    [[ "$output" == *"the guarded path is not there: src/gone.py"* ]] || return 1
}

@test "a line of another shape is named: too few fields, an empty one, a bar inside a field" {
    printf '%s\n' 'src/a.py | tests/test_a.py' 'src/a.py |  | A holds.' \
        'src/a.py | tests/test_a.py | A | B.' >> tests/contracts.txt
    check
    [ "$status" -eq 1 ]
    [[ "$output" == *"tests/contracts.txt:4: not"* ]] || return 1
    [[ "$output" == *"tests/contracts.txt:5: not"* ]] || return 1
    [[ "$output" == *"tests/contracts.txt:6: not"* ]] || return 1
}

@test "a row without a test passes with a reason, counted and listed" {
    echo 'the release | - only a published release shows it | The release is signed.' >> tests/contracts.txt
    check
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [[ "$output" == *"1 row(s) without a test"* ]] || return 1
    [[ "$output" == *"the release: only a published release shows it"* ]] || return 1
}

@test "a dash without a reason is named" {
    echo 'the release | - | The release is signed.' >> tests/contracts.txt
    check
    [ "$status" -eq 1 ]
    [[ "$output" == *"tests/contracts.txt:4: a row without a test says why"* ]]
}

@test "a declared table that is not there, and a broken area line, are named" {
    rm frontend/tests/contracts.txt
    echo 'tests/other.txt | nowhere | tests/*.py' >> .tooling/repo/test-areas.txt
    echo 'tests/short.txt | tests/*.py' >> .tooling/repo/test-areas.txt
    check
    [ "$status" -eq 1 ]
    [[ "$output" == *"frontend/tests/contracts.txt: declared in"* ]] || return 1
    [[ "$output" == *"no such folder: nowhere"* ]] || return 1
    [[ "$output" == *"test-areas.txt:5: not"* ]] || return 1
}

@test "a repository that declares no area passes and says nothing was checked" {
    echo '# none yet' > .tooling/repo/test-areas.txt
    check
    [ "$status" -eq 0 ]
    [[ "$output" == *"not checked: no area declared"* ]] || return 1
    rm .tooling/repo/test-areas.txt
    check
    [ "$status" -eq 0 ]
}

@test "a ? before a guarded path lets it be missing, and the row's test file is still named" {
    printf '%s\n' '?src/gone.py | tests/deep/test_b.py | Gone holds where it is.' >> tests/contracts.txt
    check
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [[ "$output" == *"tests/contracts.txt: 2 of 2 test files named by 3 rows"* ]] || return 1
    printf '%s\n' '?src/gone.py | tests/test_gone.py | Gone holds.' >> tests/contracts.txt
    check
    [ "$status" -eq 1 ]
    [[ "$output" == *"no such test file: tests/test_gone.py"* ]] || return 1
    [[ "$output" != *"the guarded path is not there"* ]] || return 1
}

@test "a row whose test field is a dash may guard a path that is not here, a dash without a reason still is named" {
    printf '%s\n' 'src/gone.py | - tried in another repository | Gone holds elsewhere.' >> tests/contracts.txt
    check
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [[ "$output" != *"the guarded path is not there"* ]] || return 1
    printf '%s\n' 'src/gone2.py | - | Gone holds.' >> tests/contracts.txt
    check
    [ "$status" -eq 1 ]
    [[ "$output" == *"a row without a test says why"* ]] || return 1
}
