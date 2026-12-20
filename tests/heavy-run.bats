#!/usr/bin/env bats
# Tests for the heavy-run gate (_core/.tooling/runners/heavy_run.py, with memory_reading.py, heavy_admission.py and the
# claim of heavy_claim.py): the memory is a file the test writes (HEAVY_RUN_MEMORY_FILE) before and while a run waits,
# so no test needs a machine short of memory.

bats_require_minimum_version 1.5.0

load helpers

setup() {
    # The pid of a run left in the background; a name of its own, emptied here, so teardown stops only what this test started.
    RUN_PID=""
    HOLDER_PID=""
    export AGENT_PLATFORM_ROOT="${BATS_TEST_TMPDIR}/platform"
    CLAIMS="${AGENT_PLATFORM_ROOT}/state/platform/heavy-claims"
    mkdir -p "${CLAIMS}"
    export HEAVY_RUN_MEMORY_FILE="${BATS_TEST_TMPDIR}/memory.json"
    export PWA_SID="ses_fixture"
    unset CI HEAVY_RUN_ACTIVE
    set_memory 8 1
    cd "${BATS_TEST_TMPDIR}" || return 1
}

teardown() {
    if [ -n "${RUN_PID}" ]; then kill "${RUN_PID}" 2>/dev/null || true; fi
    if [ -n "${HOLDER_PID}" ]; then kill "${HOLDER_PID}" 2>/dev/null || true; fi
}

# set_memory <free GB> <level> — what the gate reads as the machine's memory.
# The reading is put in place whole (a temporary file, then mv): the gate reads it every 0.1 s, and a file caught
# emptied by `>` reads as no reading at all, which lets the command start without its waiting and entered lines.
set_memory() {
    printf '{"free_gb": %s, "level": %s}\n' "$1" "$2" > "${HEAVY_RUN_MEMORY_FILE}.tmp"
    mv "${HEAVY_RUN_MEMORY_FILE}.tmp" "${HEAVY_RUN_MEMORY_FILE}"
}

# heavy [args...] — the gate, with short waits. A run left in the background is started as "${HEAVY[@]}", not through
# this function, so the pid kept is the gate's own.
HEAVY=(python3 "${RUNNERS}/heavy_run.py" --poll-seconds 0.1 --report-seconds 0.3)
heavy() {
    "${HEAVY[@]}" "$@"
}

# wait_for <file> <text> — until the file holds the text, at most 20 seconds.
wait_for() {
    local count
    for count in $(seq 200); do
        if grep -qF -- "$2" "$1" 2>/dev/null; then return 0; fi
        sleep 0.1
    done
    echo "no '$2' in $1:"; cat "$1"
    return 1
}

# start_heavy <label> <command...> — a gated run left in the background, its output in err.txt and out.txt.
start_heavy() {
    local label="$1"
    shift
    "${HEAVY[@]}" --label "${label}" -- "$@" > "${BATS_TEST_TMPDIR}/out.txt" 2> "${BATS_TEST_TMPDIR}/err.txt" 3>&- &
    RUN_PID=$!
}

# hold_claim <seconds before now it started> — the claim of another live heavy run, held by a process of this test.
hold_claim() {
    sleep 120 3>&- &
    HOLDER_PID=$!
    python3 - "${CLAIMS}/${HOLDER_PID}.json" "${HOLDER_PID}" "$1" <<'PYTHON'
import json, sys
from datetime import datetime, timedelta
started = datetime.now().astimezone() - timedelta(seconds=float(sys.argv[3]))
open(sys.argv[1], "w").write(json.dumps({"pid": int(sys.argv[2]), "parallel": 1, "cwd": "/", "label": "other",
    "sid": "", "command_pid": 1, "started": started.isoformat(timespec="seconds")}))
PYTHON
}

@test "a run with room starts its command at once and returns the command's exit code" {
    run heavy --label e2e -- sh -c 'exit 7'
    [ "$status" -eq 7 ]
    [[ "$output" != *"heavy_run:"* ]] || { echo "$output"; false; }
    run heavy --label e2e -- true
    [ "$status" -eq 0 ]
}

@test "the claim names the run, the tab and the command's pid while it runs, and is gone after" {
    run heavy --label test:backend -- sh -c "for i in \$(seq 50); do grep -qs command_pid '${CLAIMS}'/*.json && break; sleep 0.1; done; cat '${CLAIMS}'/*.json; echo; echo \$\$ > '${BATS_TEST_TMPDIR}/pid'"
    [ "$status" -eq 0 ]
    [[ "$output" == *'"label": "test:backend"'* ]] || { echo "$output"; false; }
    [[ "$output" == *'"sid": "ses_fixture"'* ]]
    [[ "$output" == *"\"command_pid\": $(cat "${BATS_TEST_TMPDIR}/pid")"* ]]
    [ -z "$(ls "${CLAIMS}"/*.json 2>/dev/null)" ]
}

@test "a run without a tab's id writes an empty sid" {
    unset PWA_SID
    run heavy --label build -- sh -c "for i in \$(seq 50); do grep -qs command_pid '${CLAIMS}'/*.json && break; sleep 0.1; done; cat '${CLAIMS}'/*.json"
    [[ "$output" == *'"sid": ""'* ]] || { echo "$output"; false; }
}

@test "free memory under 3 GB makes a run wait and say so, and the command starts when the memory has room" {
    set_memory 1.5 1
    start_heavy test:frontend sh -c "echo started > '${BATS_TEST_TMPDIR}/started'"
    wait_for "${BATS_TEST_TMPDIR}/err.txt" "heavy_run: waiting test:frontend free=1.5 level=1"
    [ ! -e "${BATS_TEST_TMPDIR}/started" ]
    set_memory 3.0 1
    wait "${RUN_PID}"
    [ "$(cat "${BATS_TEST_TMPDIR}/started")" = "started" ]
    [[ "$(cat "${BATS_TEST_TMPDIR}/err.txt")" == *"heavy_run: entered test:frontend after "* ]]
}

@test "a pressure level over 1 makes a run wait however much memory is free" {
    local level
    for level in 2 4; do
        set_memory 9.5 "${level}"
        start_heavy build sh -c "echo started > '${BATS_TEST_TMPDIR}/started'"
        wait_for "${BATS_TEST_TMPDIR}/err.txt" "heavy_run: waiting build free=9.5 level=${level}"
        [ ! -e "${BATS_TEST_TMPDIR}/started" ]
        kill "${RUN_PID}"
        wait "${RUN_PID}" || true
        RUN_PID=""
    done
}

@test "a waiting run says its line again after each report interval" {
    set_memory 0.5 4
    start_heavy e2e true
    wait_for "${BATS_TEST_TMPDIR}/err.txt" "heavy_run: waiting e2e free=0.5 level=4"
    sleep 1
    [ "$(grep -c 'heavy_run: waiting e2e' "${BATS_TEST_TMPDIR}/err.txt")" -ge 2 ]
}

@test "the lines of a wait come every 30 seconds unless told otherwise" {
    run python3 "${RUNNERS}/heavy_run.py" --help
    [[ "$output" == *"--report-seconds REPORT_SECONDS"* ]]
    [[ "$output" == *"[30.0]"* ]]
}

@test "a run waits while another heavy run entered less than the settle time ago, says why, and starts after" {
    hold_claim 1
    start_heavy build true
    kill "${RUN_PID}"; wait "${RUN_PID}" || true; RUN_PID=""
    "${HEAVY[@]}" --label build --settle-seconds 60 -- true > /dev/null 2> "${BATS_TEST_TMPDIR}/err.txt" 3>&- &
    RUN_PID=$!
    wait_for "${BATS_TEST_TMPDIR}/err.txt" "heavy_run: waiting build free=8.0 level=1 reason=settle"
    kill "${RUN_PID}"; wait "${RUN_PID}" || true; RUN_PID=""
    run heavy --label build --settle-seconds 0.5 -- true
    [ "$status" -eq 0 ]
}

@test "on a narrow or stop load line a run waits for the heavy run that is live, and not on an under line" {
    local state
    hold_claim 3600
    for state in narrow stop; do
        printf '{"state": "%s"}\n' "${state}" > "${AGENT_PLATFORM_ROOT}/state/platform/load-line.json"
        : > "${BATS_TEST_TMPDIR}/err.txt"
        "${HEAVY[@]}" --label build --settle-seconds 0 -- true > /dev/null 2> "${BATS_TEST_TMPDIR}/err.txt" 3>&- &
        RUN_PID=$!
        wait_for "${BATS_TEST_TMPDIR}/err.txt" "heavy_run: waiting build free=8.0 level=1 reason=line"
        kill "${RUN_PID}"; wait "${RUN_PID}" || true; RUN_PID=""
    done
    printf '{"state": "under"}\n' > "${AGENT_PLATFORM_ROOT}/state/platform/load-line.json"
    run heavy --label build --settle-seconds 0 -- true
    [ "$status" -eq 0 ]
}

@test "the claims of a run_bats run are not heavy runs: they do not make a run wait on a narrow line" {
    printf '{"state": "narrow"}\n' > "${AGENT_PLATFORM_ROOT}/state/platform/load-line.json"
    sleep 120 3>&- &
    HOLDER_PID=$!
    printf '{"pid": %s, "parallel": 4, "started": "2026-12-07T19:00:00+09:00", "cwd": "/"}\n' "${HOLDER_PID}" \
        > "${CLAIMS}/${HOLDER_PID}.json"
    run heavy --label build --settle-seconds 0 -- true
    [ "$status" -eq 0 ]
}

@test "without a platform folder, in CI, and inside another heavy run the command runs as it is, whatever the memory" {
    set_memory 0.1 4
    run env AGENT_PLATFORM_ROOT= python3 "${RUNNERS}/heavy_run.py" --label e2e -- sh -c 'exit 3'
    [ "$status" -eq 3 ]
    run env CI=true python3 "${RUNNERS}/heavy_run.py" --label e2e -- sh -c 'exit 4'
    [ "$status" -eq 4 ]
    run env HEAVY_RUN_ACTIVE=outer python3 "${RUNNERS}/heavy_run.py" --label e2e -- sh -c 'exit 5'
    [ "$status" -eq 5 ]
}

@test "a CI set to false or 0 is no CI: the run goes through the gate" {
    set_memory 0.1 4
    local value
    for value in false 0; do
        CI="${value}" start_heavy e2e true
        wait_for "${BATS_TEST_TMPDIR}/err.txt" "heavy_run: waiting e2e free=0.1 level=4"
        kill "${RUN_PID}"; wait "${RUN_PID}" || true; RUN_PID=""
    done
}

@test "the command of a gated run is marked as inside a heavy run, so a gate it calls does not wait for the memory" {
    cat > "${BATS_TEST_TMPDIR}/outer.sh" <<SCRIPT
echo "inside=\${HEAVY_RUN_ACTIVE}"
printf '{"free_gb": 0.1, "level": 4}\n' > "${HEAVY_RUN_MEMORY_FILE}"
python3 "${RUNNERS}/heavy_run.py" --label inner -- sh -c 'exit 8'
SCRIPT
    run heavy --label outer -- sh "${BATS_TEST_TMPDIR}/outer.sh"
    [ "$status" -eq 8 ]
    [[ "$output" == *"inside=outer"* ]]
    [[ "$output" != *"heavy_run: waiting"* ]]
}

@test "a memory that cannot be read runs the command without waiting, and says so" {
    rm "${HEAVY_RUN_MEMORY_FILE}"
    run heavy --label e2e -- sh -c 'exit 9'
    [ "$status" -eq 9 ]
    [[ "$output" == *"heavy_run: the memory cannot be read, so e2e runs without waiting"* ]]
}

@test "a command that is not found or cannot run exits 127 or 126, with and without the gate" {
    run -127 heavy --label e2e -- no-such-command-here
    run -127 env AGENT_PLATFORM_ROOT= python3 "${RUNNERS}/heavy_run.py" --label e2e -- no-such-command-here
    : > "${BATS_TEST_TMPDIR}/not-executable"
    run -126 heavy --label e2e -- "${BATS_TEST_TMPDIR}/not-executable"
}

@test "a terminate to the run goes on to the command, and the claim is gone after" {
    start_heavy e2e sh -c "echo \$\$ > '${BATS_TEST_TMPDIR}/pid'; sleep 60"
    local count
    for count in $(seq 200); do
        if [ -s "${BATS_TEST_TMPDIR}/pid" ]; then break; fi
        sleep 0.1
    done
    [ -s "${BATS_TEST_TMPDIR}/pid" ]
    kill -TERM "${RUN_PID}"
    local code=0
    wait "${RUN_PID}" || code=$?
    RUN_PID=""
    [ "${code}" -eq 143 ]
    [ -z "$(ls "${CLAIMS}"/*.json 2>/dev/null)" ]
}

@test "the claim of a gone run is removed by the next, and a missing label or command is a usage error" {
    printf '{"pid": 99999999, "parallel": 1, "label": "gone", "started": "2026-12-07T19:00:00+09:00"}\n' \
        > "${CLAIMS}/99999999.json"
    run heavy --label e2e -- true
    [ "$status" -eq 0 ]
    [ ! -e "${CLAIMS}/99999999.json" ]
    run heavy --label e2e
    [ "$status" -eq 2 ]
    run heavy -- true
    [ "$status" -eq 2 ]
}
