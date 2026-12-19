#!/usr/bin/env bats
# Tests for sending a heavy run to the other machine (`--where` of _core/.tooling/runners/heavy_run.py, with
# remote_run.py): `tabs` is a script of the test that records how it is called and ends as the test says, the memory
# is a file (HEAVY_RUN_MEMORY_FILE), and the repository has an origin whose URL names a row of a repository list.

bats_require_minimum_version 1.5.0

load helpers

setup() {
    RUN_PID=""
    export AGENT_PLATFORM_ROOT="${BATS_TEST_TMPDIR}/platform"
    mkdir -p "${AGENT_PLATFORM_ROOT}/config/claude-pwa-client" "${AGENT_PLATFORM_ROOT}/manifest" \
        "${AGENT_PLATFORM_ROOT}/state/platform/heavy-claims"
    printf '{"machine_name": "here", "agent_message_peers": {"there": {"url": "https://there.example"}}}\n' \
        > "${AGENT_PLATFORM_ROOT}/config/claude-pwa-client/config.json"
    printf '[[repo]]\nname = "some-repo"\nurl = "git@github.com:Owner/some-repo.git"\npath = "tools/some-repo"\n' \
        > "${AGENT_PLATFORM_ROOT}/manifest/repos.toml"
    export HEAVY_RUN_MEMORY_FILE="${BATS_TEST_TMPDIR}/memory.json"
    set_memory 8 1
    unset CI HEAVY_RUN_ACTIVE
    mk_fake_tabs
    mk_pushed_repo
}

teardown() {
    if [ -n "${RUN_PID}" ]; then kill "${RUN_PID}" 2>/dev/null || true; fi
}

set_memory() {
    printf '{"free_gb": %s, "level": %s}\n' "$1" "$2" > "${HEAVY_RUN_MEMORY_FILE}"
}

# mk_fake_tabs — a `tabs` first on the path: `--help` lists remote-run unless FAKE_TABS_HELP=none, a remote-run call is
# recorded in tabs.log, says FAKE_TABS_STDERR on the standard error and ends with FAKE_TABS_EXIT.
mk_fake_tabs() {
    mkdir -p "${BATS_TEST_TMPDIR}/bin"
    cat > "${BATS_TEST_TMPDIR}/bin/tabs" <<'SCRIPT'
#!/bin/sh
if [ "$1" = "--help" ]; then
    if [ "${FAKE_TABS_HELP:-}" = none ]; then echo "tabs list"; else echo "tabs remote-run <machine>"; fi
    exit 0
fi
echo "$*" >> "${FAKE_TABS_LOG}"
if [ -n "${FAKE_TABS_STDERR:-}" ]; then echo "${FAKE_TABS_STDERR}" >&2; fi
exit "${FAKE_TABS_EXIT:-0}"
SCRIPT
    chmod +x "${BATS_TEST_TMPDIR}/bin/tabs"
    export PATH="${BATS_TEST_TMPDIR}/bin:${PATH}"
    export FAKE_TABS_LOG="${BATS_TEST_TMPDIR}/tabs.log"
}

# mk_pushed_repo — a repository on a pushed commit, whose origin's URL (an ssh alias for the host) is the list's row.
mk_pushed_repo() {
    export_identity
    REPO="${BATS_TEST_TMPDIR}/repo"
    mkdir -p "${REPO}"
    cd "${REPO}" || return 1
    git init -q -b develop .
    git config core.hooksPath /dev/null
    echo x > file
    commit_all "base"
    local origin="${BATS_TEST_TMPDIR}/origin.git"
    git init -q --bare -b develop "${origin}"
    git remote add origin "${origin}"
    git push -q origin develop
    git remote set-url origin "git@github-alias:Owner/some-repo.git"
    HEAD_COMMIT="$(git rev-parse HEAD)"
}

# heavy [args...] — the gate with short waits, run from the repository.
heavy() {
    python3 "${RUNNERS}/heavy_run.py" --poll-seconds 0.1 --report-seconds 0.3 "$@"
}

wait_for_lines() {
    local count
    for count in $(seq 200); do
        if [ "$(grep -c "$2" "$1" 2>/dev/null)" -ge "$3" ]; then return 0; fi
        sleep 0.1
    done
    echo "less than $3 of '$2' in $1:"; cat "$1"
    return 1
}

@test "a machine named by --where runs the committed HEAD there with tabs remote-run, and its exit code is the exit code" {
    FAKE_TABS_EXIT=3 run heavy --label e2e --where there -- sh -c "touch '${BATS_TEST_TMPDIR}/ran-here'"
    [ "$status" -eq 3 ]
    [ "$(cat "${FAKE_TABS_LOG}")" = "remote-run there --repo some-repo --ref ${HEAD_COMMIT} --label e2e -- sh -c touch '${BATS_TEST_TMPDIR}/ran-here'" ]
    [ ! -e "${BATS_TEST_TMPDIR}/ran-here" ]
}

@test "--remote-timeout-minutes is passed on to tabs remote-run" {
    run heavy --label e2e --where there --remote-timeout-minutes 20 -- true
    [ "$status" -eq 0 ]
    [[ "$(cat "${FAKE_TABS_LOG}")" == *"--label e2e --timeout-minutes 20 -- true"* ]]
}

@test "a run that remote-run did not take (75, 77, 70 named on its standard error) runs here, and a command's own 75 does not" {
    local code
    for code in 75 77 70; do
        FAKE_TABS_EXIT="${code}" FAKE_TABS_STDERR="remote-run: ${code}: not taken" \
            run heavy --label e2e --where there -- sh -c 'echo ran-here; exit 6'
        [ "$status" -eq 6 ] || { echo "${code}: ${output}"; false; }
        [[ "$output" == *"remote-run: ${code}: not taken"* ]]
        [[ "$output" == *"heavy_run: e2e was not taken by there (${code}), so it runs here"* ]]
        [[ "$output" == *"ran-here"* ]]
    done
    FAKE_TABS_EXIT=75 run heavy --label e2e --where there -- true
    [ "$status" -eq 75 ]
}

@test "a run asked to go to another machine runs here, with the reason in one line, when it cannot go" {
    FAKE_TABS_HELP=none run heavy --label e2e --where there -- true
    [ "$status" -eq 0 ]
    [[ "$output" == *"heavy_run: e2e runs here: \`tabs remote-run\` is not there"* ]]
    run heavy --label e2e --where here -- true
    [[ "$output" == *"heavy_run: e2e runs here: here is this machine"* ]]
    run heavy --label E2E --where there -- true
    [[ "$output" == *"heavy_run: E2E runs here: the label E2E is not one remote-run takes"* ]]
    echo y > file
    git add file
    git commit -q -m "not pushed"
    run heavy --label e2e --where there -- true
    [[ "$output" == *"runs here: HEAD "*" is not on origin (not pushed)"* ]]
    git remote set-url origin "git@github-alias:Owner/other-repo.git"
    run heavy --label e2e --where there -- true
    [[ "$output" == *"runs here: origin git@github-alias:Owner/other-repo.git is on no row of the repository list"* ]]
    [ ! -e "${FAKE_TABS_LOG}" ]
}

@test "a command run from a folder under the repository's root goes with --cwd written from the root, and none at the root" {
    mkdir -p frontend/src
    cd frontend/src
    run heavy --label test:frontend --where there -- true
    [ "$status" -eq 0 ]
    [ "$(cat "${FAKE_TABS_LOG}")" = "remote-run there --repo some-repo --ref ${HEAD_COMMIT} --label test:frontend --cwd frontend/src -- true" ]
    cd "${REPO}"
    : > "${FAKE_TABS_LOG}"
    run heavy --label test:frontend --where there -- true
    [[ "$(cat "${FAKE_TABS_LOG}")" != *"--cwd"* ]]
}

@test "a tabs remote-run that has no --cwd refuses a run from a folder with a 77, and the run is here" {
    mkdir frontend
    cd frontend
    FAKE_TABS_EXIT=77 FAKE_TABS_STDERR="remote-run: 77: unknown option --cwd" \
        run heavy --label test:frontend --where there -- sh -c 'echo ran-here'
    [ "$status" -eq 0 ]
    [[ "$output" == *"ran-here"* ]]
    [[ "$output" == *"heavy_run: test:frontend was not taken by there (77), so it runs here"* ]]
}

@test "the host in the origin's URL does not matter, only the owner and the repository" {
    git remote set-url origin "https://example.org/owner/some-repo"
    run heavy --label e2e --where there -- true
    [ "$status" -eq 0 ]
    [[ "$(cat "${FAKE_TABS_LOG}")" == "remote-run there --repo some-repo "* ]]
}

@test "auto and local run here at once when there is room, and never call tabs" {
    run heavy --label e2e -- true
    [ "$status" -eq 0 ]
    run heavy --label e2e --where local -- true
    [ "$status" -eq 0 ]
    [ ! -e "${FAKE_TABS_LOG}" ]
}

@test "auto waits for this machine, then runs on the other one when it takes the run, with its exit code" {
    set_memory 1 1
    FAKE_TABS_EXIT=4 run heavy --label e2e --remote-after-seconds 0.5 -- true
    [ "$status" -eq 4 ]
    [[ "$output" == *"heavy_run: waiting e2e free=1.0 level=1"* ]]
    [[ "$(cat "${FAKE_TABS_LOG}")" == "remote-run there --repo some-repo --ref ${HEAD_COMMIT} --label e2e -- true" ]]
}

@test "auto does not call tabs before the wait passes the time set" {
    set_memory 1 1
    heavy --label e2e --remote-after-seconds 600 -- true > /dev/null 2> "${BATS_TEST_TMPDIR}/err.txt" 3>&- &
    RUN_PID=$!
    wait_for_lines "${BATS_TEST_TMPDIR}/err.txt" "heavy_run: waiting e2e" 3
    [ ! -e "${FAKE_TABS_LOG}" ]
}

@test "auto asks the other machine again at the next report after a 75, and runs here when this machine has room" {
    set_memory 1 1
    FAKE_TABS_EXIT=75 FAKE_TABS_STDERR="remote-run: 75: busy" \
        heavy --label e2e --remote-after-seconds 0.3 -- sh -c "touch '${BATS_TEST_TMPDIR}/ran-here'" \
        > /dev/null 2> "${BATS_TEST_TMPDIR}/err.txt" 3>&- &
    RUN_PID=$!
    wait_for_lines "${FAKE_TABS_LOG}" "remote-run there" 2
    set_memory 8 1
    wait "${RUN_PID}"
    RUN_PID=""
    [ -e "${BATS_TEST_TMPDIR}/ran-here" ]
}

@test "auto does not ask again after a 77 or a 70, and keeps waiting here" {
    set_memory 1 1
    FAKE_TABS_EXIT=77 FAKE_TABS_STDERR="remote-run: 77: refused" \
        heavy --label e2e --remote-after-seconds 0.3 -- true > /dev/null 2> "${BATS_TEST_TMPDIR}/err.txt" 3>&- &
    RUN_PID=$!
    wait_for_lines "${BATS_TEST_TMPDIR}/err.txt" "heavy_run: waiting e2e" 6
    [ "$(wc -l < "${FAKE_TABS_LOG}")" -eq 1 ]
}

@test "auto keeps waiting here when there is no other machine, tabs has no remote-run or HEAD is not pushed, and says nothing of it" {
    set_memory 1 1
    printf '{"machine_name": "here", "agent_message_peers": {}}\n' > "${AGENT_PLATFORM_ROOT}/config/claude-pwa-client/config.json"
    heavy --label e2e --remote-after-seconds 0.3 -- true > /dev/null 2> "${BATS_TEST_TMPDIR}/err.txt" 3>&- &
    RUN_PID=$!
    wait_for_lines "${BATS_TEST_TMPDIR}/err.txt" "heavy_run: waiting e2e" 4
    [ ! -e "${FAKE_TABS_LOG}" ]
    [[ "$(cat "${BATS_TEST_TMPDIR}/err.txt")" != *"runs here"* ]]
}
