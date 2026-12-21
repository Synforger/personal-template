#!/usr/bin/env bats
# Tests for running the tests a change needs (_core/.tooling/runners/run_selected.py, with the reasons of select_rules.py
# and the read of select_tests.py), in throwaway repositories of two areas, `app` and `lib`, each with its own origin.

load helpers

setup() {
    mk_select_repo
    unset CI HEAVY_RUN_ACTIVE
    RAN="${BATS_TEST_TMPDIR}/ran"
    # The test command: keeps what it was given on its standard input, and exits with the code in `exit-code`.
    echo 0 > "${BATS_TEST_TMPDIR}/exit-code"
    set_run_command "sh -c 'cat > ${RAN}; exit \$(cat ${BATS_TEST_TMPDIR}/exit-code)'"
}

# set_run_command [<command>] — the repository's test-run-command as part of the base branch (a repository has it
# committed), so it is no change of the work; with no command the file is removed. Back on the feature branch after.
set_run_command() {
    git checkout -q develop
    if [ $# -gt 0 ]; then
        printf '%s\n' "$1" > .tooling/repo/test-run-command
    else
        rm -f .tooling/repo/test-run-command
    fi
    commit_all "run command"
    git push -q origin develop
    git checkout -q -B feature/work develop
}

# selected [args...] — run_selected in the current repository; the output is in $output.
selected() {
    run python3 .tooling/runners/run_selected.py "$@"
}

@test "each changed path is named with the tests it hit, a document with no test" {
    echo 'x = 2' > app/main.py
    echo 'more' >> README.md
    selected --dry-run
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "test-select: kind=part areas=app/contracts.txt files=2" ]
    [[ "$output" == *"app/main.py -> app/tests/a.bats app/tests/b.bats"* ]] || { echo "$output"; false; }
    [[ "$output" == *"README.md -> no test (a document)"* ]]
}

@test "the selection is the one select_tests.py makes, and a path that selects every test says why" {
    echo 'x = 2' > app/main.py
    echo 'z = 2' > src/app.py
    echo '# changed' >> tests/helpers.bash
    select_report --line
    local line="${output}"
    selected --dry-run
    [ "${lines[0]}" = "${line}" ] || { echo "${line} / ${output}"; false; }
    [ "${lines[0]}" = "test-select: kind=all areas=app/contracts.txt,lib/contracts.txt files=3" ]
    [[ "$output" == *"src/app.py -> every test (no area and no declaration holds this path)"* ]] || { echo "$output"; false; }
    [[ "$output" == *"tests/helpers.bash -> every test (declared to run every test)"* ]]
}

@test "a dry run runs no test, and nothing is run for a change of documents only" {
    echo 'x = 2' > app/main.py
    selected --dry-run
    [ "$status" -eq 0 ]
    [ ! -e "${RAN}" ]
    git stash -q -u
    echo 'more' >> docs/guide.md
    selected
    [ "$status" -eq 0 ]
    [ ! -e "${RAN}" ]
    [[ "$output" == *"test-select: kind=none areas=- files=0"* ]]
}

@test "the selected tests are run by the repository's command with the selection on its standard input" {
    echo 'x = 2' > app/main.py
    selected
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [ "$(cat "${RAN}")" = "$(printf 'test-select: kind=part areas=app/contracts.txt files=2\napp/tests/a.bats\napp/tests/b.bats\nnot-selected: 1')" ]
    [[ "$output" == *"run_selected: sh -c "* ]]
}

@test "the test command's exit code is the exit code" {
    echo 'x = 2' > app/main.py
    echo 5 > "${BATS_TEST_TMPDIR}/exit-code"
    selected
    [ "$status" -eq 5 ]
}

@test "the run goes through the heavy-run gate: the command is marked as inside a heavy run, under the label asked for" {
    export AGENT_PLATFORM_ROOT="${BATS_TEST_TMPDIR}/platform"
    mkdir -p "${AGENT_PLATFORM_ROOT}"
    export HEAVY_RUN_MEMORY_FILE="${BATS_TEST_TMPDIR}/memory.json"
    printf '{"free_gb": 6, "level": 1}\n' > "${HEAVY_RUN_MEMORY_FILE}"
    set_run_command "sh -c 'cat > ${RAN}; echo \$HEAVY_RUN_ACTIVE > ${RAN}.label'"
    echo 'x = 2' > app/main.py
    selected
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [ "$(cat "${RAN}.label")" = "test:changed" ]
    selected --label test:mine
    [ "$(cat "${RAN}.label")" = "test:mine" ]
}

@test "a selection of every test is not run, with exit 3 and the reason" {
    echo '# changed' >> tests/helpers.bash
    selected
    [ "$status" -eq 3 ]
    [ ! -e "${RAN}" ]
    [[ "$output" == *"run_selected: every test is needed"* ]]
    TEST_SELECT=all selected
    [ "$status" -eq 3 ]
    [[ "$output" == *"every test: TEST_SELECT=all is set"* ]]
}

@test "a base branch that cannot be fetched selects every test and says so, and --no-fetch compares with the ref held" {
    echo 'x = 2' > app/main.py
    git remote set-url origin "${BATS_TEST_TMPDIR}/no-such-origin.git"
    selected
    [ "$status" -eq 3 ]
    [[ "$output" == *"every test: could not fetch origin/develop"* ]] || { echo "$output"; false; }
    selected --no-fetch --dry-run
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "test-select: kind=part areas=app/contracts.txt files=2" ]
}

@test "a missing or empty test-run-command stops the run with exit 2, and a dry run does not need one" {
    set_run_command
    echo 'x = 2' > app/main.py
    selected
    [ "$status" -eq 2 ]
    [[ "$output" == *".tooling/repo/test-run-command: not there"* ]]
    git stash -q -u
    set_run_command ""
    echo 'x = 3' > app/main.py
    selected
    [ "$status" -eq 2 ]
    [[ "$output" == *".tooling/repo/test-run-command: empty"* ]]
    selected --dry-run
    [ "$status" -eq 0 ]
}

@test "the bats runner on a selection with no bats file stops with exit 2 and says to write the repository's own command" {
    git checkout -q develop
    printf '%s\n' 'py/contracts.txt | py | py/tests/test_*.py' >> .tooling/repo/test-areas.txt
    mkdir -p py/tests
    printf '# table\n' > py/contracts.txt
    echo 'def test_a(): pass' > py/tests/test_a.py
    echo 'w = 1' > py/main.py
    commit_all "a pytest area"
    git push -q origin develop
    set_run_command "python3 .tooling/runners/run_bats.py --limit 6 --selection -"
    echo 'w = 2' > py/main.py
    selected
    [ "$status" -eq 2 ] || { echo "$output"; false; }
    [[ "$output" == *"test-run-command: runs the bats runner, but none of the 1 selected tests is a .bats file (first: py/tests/test_a.py)"* ]] || { echo "$output"; false; }
    [[ "$output" == *"xargs python3 -m pytest"* ]]
    git stash -q -u
    echo 'x = 2' > app/main.py
    selected --dry-run
    [ "$status" -eq 0 ]
}

@test "a declaration this cannot read stops with exit 2 and names its line" {
    printf 'nonsense\n' >> .tooling/repo/test-select.txt
    selected
    [ "$status" -eq 2 ]
    [[ "$output" == *"test-select.txt"* ]]
}

@test "the shipped test-run-command runs the bats runner on a selection" {
    cp "${TEMPLATE_ROOT}/_core/.tooling/repo/test-run-command" .tooling/repo/
    run grep -c 'run_bats.py .*--selection -' .tooling/repo/test-run-command
    [ "$output" = "1" ]
}
