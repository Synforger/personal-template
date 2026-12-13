#!/usr/bin/env bats
# Tests for the shell-script runner (_core/.tooling/runners/run_scripts.py and running_scripts.py): scripts in
# parallel, scripts that run alone, the shards of a run, the limit per script, the stop after a red script, what a run
# prints, and the count of scripts at a time it takes from the machine's load line and the claims of other runs
# (the rules are those of the bats runner, whose tests are in run-bats.bats).

load helpers

# The limit of a run whose scripts must meet: far past the time a loaded machine takes to start a script.
MEETING_LIMIT=60

setup() {
    TESTS="${BATS_TEST_TMPDIR}/suite"
    mkdir -p "${TESTS}"
    cd "${BATS_TEST_TMPDIR}" || return 1
    RUN=(python3 "${RUNNERS}/run_scripts.py")
}

# cpu_count — the machine's CPUs, as the runner counts them.
cpu_count() {
    python3 -c 'import os; print(os.cpu_count())'
}

# write_script <path> <body> — a shell script whose body is <body>.
write_script() {
    mkdir -p "$(dirname "$1")"
    printf '%s\n' "$2" > "$1"
}

# write_meeting — two scripts that each wait for the other to start, so they pass only when they run at the same time.
# The wait has no count of its own: only the limit ends it, so a script left waiting is past the limit, never just failed.
write_meeting() {
    local own other
    for own in a b; do
        other=$([ "${own}" = a ] && echo b || echo a)
        write_script "${TESTS}/meet-${own}.sh" "touch '${BATS_TEST_TMPDIR}/${own}'
until [ -e '${BATS_TEST_TMPDIR}/${other}' ]; do sleep 0.1; done"
    done
}

# ran_scripts — the scripts a run printed a header for, one on each line, sorted.
ran_scripts() {
    grep '^===== suite/' <<<"$output" | cut -d' ' -f2 | sort
}

@test "scripts run at the same time: two scripts that wait for each other pass together" {
    write_meeting
    run "${RUN[@]}" --limit "${MEETING_LIMIT}" --jobs 2 suite/*.sh
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [[ "$output" == *"scripts: files=2 not-started=0 red=0 jobs=2 "* ]]
}

@test "with one job the scripts do not meet: they run one at a time, so the first of two that wait for each other is past the limit" {
    write_meeting
    run "${RUN[@]}" --limit 1 --jobs 1 suite/*.sh
    [ "$status" -eq 1 ]
    [[ "$output" == *"TIMEOUT "*"meet-a.sh: stopped after 1s"* ]] || { echo "$output"; false; }
}

@test "with one job no script starts while another runs" {
    local number
    for number in 1 2 3; do
        write_script "${TESTS}/s${number}.sh" "[ ! -e '${BATS_TEST_TMPDIR}/busy' ] || exit 7
touch '${BATS_TEST_TMPDIR}/busy'; sleep 0.2; rm '${BATS_TEST_TMPDIR}/busy'"
    done
    run "${RUN[@]}" --limit 10 --jobs 1 suite/*.sh
    [ "$status" -eq 0 ] || { echo "$output"; false; }
}

@test "a script declared alone runs after the others, with no other script running" {
    mkdir -p .tooling/repo
    echo "alone | suite/alone.sh" > .tooling/repo/test-select.txt
    write_script "${TESTS}/crowd-1.sh" "touch '${BATS_TEST_TMPDIR}/busy-1'; sleep 1; rm '${BATS_TEST_TMPDIR}/busy-1'"
    write_script "${TESTS}/crowd-2.sh" "touch '${BATS_TEST_TMPDIR}/busy-2'; sleep 1; rm '${BATS_TEST_TMPDIR}/busy-2'"
    write_script "${TESTS}/alone.sh" "[ ! -e '${BATS_TEST_TMPDIR}/busy-1' ] && [ ! -e '${BATS_TEST_TMPDIR}/busy-2' ]"
    # The declared script is named first and still runs last.
    run "${RUN[@]}" --limit 10 --jobs 4 suite/alone.sh suite/crowd-1.sh suite/crowd-2.sh
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [ "$(grep '^===== suite/' <<<"$output" | tail -1 | cut -d' ' -f2)" = "suite/alone.sh" ]
}

# write_uneven_scripts — six scripts that pass and write their own name to the file `ran`.
write_uneven_scripts() {
    local number
    for number in $(seq 6); do write_script "${TESTS}/f${number}.sh" "echo f${number} >> '${BATS_TEST_TMPDIR}/ran'"; done
}

@test "the shards of a run hold every script once, and the line names the shard" {
    write_uneven_scripts
    : > "${BATS_TEST_TMPDIR}/all-shards"
    for shard in 1/3 2/3 3/3; do
        run "${RUN[@]}" --limit 5 --shard "${shard}" suite/*.sh
        [ "$status" -eq 0 ] || { echo "$output"; false; }
        [[ "$output" == *"scripts: shard=${shard} files="* ]] || { echo "$output"; false; }
        [[ "$output" == *"scripts: shard=${shard} runs 2 of 6 files, weight 2.0 of 6.0"* ]] || { echo "$output"; false; }
        ran_scripts >> "${BATS_TEST_TMPDIR}/all-shards"
    done
    [ "$(sort "${BATS_TEST_TMPDIR}/all-shards")" = "$(cd "${BATS_TEST_TMPDIR}" && find suite -name '*.sh' | sort)" ]
    [ -z "$(sort "${BATS_TEST_TMPDIR}/all-shards" | uniq -d)" ]
}

@test "the same scripts split the same way, with the shard from --shard or from TEST_SHARD, and no shard runs every script" {
    write_uneven_scripts
    run "${RUN[@]}" --limit 5 --shard 2/3 suite/*.sh
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    local first
    first="$(ran_scripts)"
    [ -n "${first}" ]
    TEST_SHARD=2/3 run "${RUN[@]}" --limit 5 suite/*.sh
    [ "$(ran_scripts)" = "${first}" ]
    run "${RUN[@]}" --limit 5 suite/*.sh
    [ "$(ran_scripts | wc -l | tr -d ' ')" = 6 ]
    [[ "$output" == *"scripts: files=6 "* ]]
}

@test "a script weighs its seconds in test-seconds.txt, and 1 when no line names it" {
    write_uneven_scripts
    mkdir -p .tooling/repo
    echo "suite/f1.sh 100" > .tooling/repo/test-seconds.txt
    run "${RUN[@]}" --limit 5 --shard 1/2 suite/*.sh
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [ "$(ran_scripts)" = "suite/f1.sh" ]
    [[ "$output" == *"runs 1 of 6 files, weight 100.0 of 105.0"* ]]
}

@test "a shard that is not k/N, a k outside 1 to N and a seconds file of another shape stop with exit 2 and one line" {
    write_uneven_scripts
    for shard in 2 0/2 3/2 a/b; do
        run "${RUN[@]}" --limit 5 --shard "${shard}" suite/*.sh
        [ "$status" -eq 2 ] || { echo "${shard}: ${output}"; false; }
        [ "${#lines[@]}" -eq 1 ]
    done
    mkdir -p .tooling/repo
    echo "not a seconds line" > .tooling/repo/test-seconds.txt
    run "${RUN[@]}" --limit 5 --shard 1/2 suite/*.sh
    [ "$status" -eq 2 ]
    [ "${#lines[@]}" -eq 1 ]
    [ ! -e "${BATS_TEST_TMPDIR}/ran" ]
}

@test "a script past the limit is stopped with what it started, and the run is red" {
    write_script "${TESTS}/slow.sh" "sleep 30 &
echo \$! > '${BATS_TEST_TMPDIR}/child'
wait"
    run "${RUN[@]}" --limit 1 "${TESTS}/slow.sh"
    [ "$status" -eq 1 ]
    [[ "$output" == *"TIMEOUT ${TESTS}/slow.sh: stopped after 1s (the limit per script)"* ]] || { echo "$output"; false; }
    local child tries
    child="$(cat "${BATS_TEST_TMPDIR}/child")"
    for tries in $(seq 30); do kill -0 "${child}" 2>/dev/null || break; sleep 0.1; done
    ! kill -0 "${child}" 2>/dev/null || { kill "${child}"; false; }
}

@test "after a red script no other script starts, and the run names it" {
    write_script "${TESTS}/a-bad.sh" "exit 3"
    write_script "${TESTS}/b-good.sh" "touch '${BATS_TEST_TMPDIR}/started'"
    run "${RUN[@]}" --limit 5 --jobs 1 "${TESTS}/a-bad.sh" "${TESTS}/b-good.sh"
    [ "$status" -eq 1 ]
    [[ "$output" == *"FAIL ${TESTS}/a-bad.sh: exit 3"* ]]
    [[ "$output" == *"scripts: files=2 not-started=1 red=1 jobs=1 "* ]]
    [[ "$output" == *"scripts: red: ${TESTS}/a-bad.sh"* ]]
    [ ! -e "${BATS_TEST_TMPDIR}/started" ]
}

@test "the scripts running when one turns red end by themselves, and the ones waiting for a place do not start" {
    write_script "${TESTS}/b-running.sh" "touch '${BATS_TEST_TMPDIR}/running'
until [ -e '${BATS_TEST_TMPDIR}/bad-done' ]; do sleep 0.1; done
echo finished-after-the-red"
    write_script "${TESTS}/c-waiting.sh" "touch '${BATS_TEST_TMPDIR}/started'"
    # b is running before a starts, so a is the red one and c has no place until one ends.
    write_script "${TESTS}/a-bad.sh" "until [ -e '${BATS_TEST_TMPDIR}/running' ]; do sleep 0.1; done
touch '${BATS_TEST_TMPDIR}/bad-done'; exit 1"
    run "${RUN[@]}" --limit "${MEETING_LIMIT}" --jobs 2 "${TESTS}/a-bad.sh" "${TESTS}/b-running.sh" "${TESTS}/c-waiting.sh"
    [ "$status" -eq 1 ]
    [[ "$output" == *"finished-after-the-red"* ]] || { echo "$output"; false; }
    [[ "$output" == *"not-started=1 red=1"* ]] || { echo "$output"; false; }
    [ ! -e "${BATS_TEST_TMPDIR}/started" ]
}

@test "a script's output is printed whole under its header, not mixed with the output of a script that ran beside it" {
    local own other
    for own in a b; do
        other=$([ "${own}" = a ] && echo b || echo a)
        write_script "${TESTS}/${own}.sh" "touch '${BATS_TEST_TMPDIR}/${own}'
until [ -e '${BATS_TEST_TMPDIR}/${other}' ]; do sleep 0.1; done
for number in 1 2 3 4 5; do echo ${own}\${number}; sleep 0.05; done"
    done
    run "${RUN[@]}" --limit "${MEETING_LIMIT}" --jobs 2 "${TESTS}/a.sh" "${TESTS}/b.sh"
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    local order
    order="$(grep -E '^[ab][1-5]$' <<<"$output" | cut -c1 | tr -d '\n')"
    [[ "${order}" == "aaaaabbbbb" || "${order}" == "bbbbbaaaaa" ]] || { echo "${order}"; echo "$output"; false; }
    [[ "$output" == *"===== ${TESTS}/a.sh ("*"s) ====="* ]]
}

@test "a run prints the slowest scripts in pytest's durations form" {
    write_script "${TESTS}/quick.sh" "true"
    run "${RUN[@]}" --limit 5 "${TESTS}/quick.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"===== slowest 10 durations ====="* ]]
    grep -Eq "^[0-9]+\.[0-9]{2}s call .*quick\.sh$" <<<"$output"
}

# --- the count of scripts at a time: the machine's load line and the claims of other runs -------------------------

# use_platform [state] — a platform folder of this test, with a load line in <state> when one is named.
use_platform() {
    export AGENT_PLATFORM_ROOT="${BATS_TEST_TMPDIR}/platform"
    CLAIMS="${AGENT_PLATFORM_ROOT}/state/platform/heavy-claims"
    mkdir -p "${CLAIMS}"
    if [ -n "${1:-}" ]; then
        printf '{"at": "2026-12-07T19:00:00+09:00", "cores": 8, "load1": 13.2, "pressure": 1, "state": "%s"}\n' "$1" \
            > "${AGENT_PLATFORM_ROOT}/state/platform/load-line.json"
    fi
}

# write_claim <pid> <parallel> — the claim of another run.
write_claim() {
    printf '{"pid": %s, "parallel": %s, "started": "2026-12-07T19:00:00+09:00", "cwd": "/"}\n' "$1" "$2" \
        > "${CLAIMS}/$1.json"
}

@test "on a narrow or stop load line a run takes one script at a time, else as many as the CPUs, and a machine without a platform folder as many as its CPUs" {
    write_script "${TESTS}/one.sh" "true"
    for state in narrow stop; do
        use_platform "${state}"
        run "${RUN[@]}" --limit 5 "${TESTS}/one.sh"
        [ "$status" -eq 0 ] || { echo "$output"; false; }
        [[ "$output" == *"scripts: files=1 not-started=0 red=0 jobs=1 "* ]] || { echo "${state}: ${output}"; false; }
    done
    use_platform under
    run "${RUN[@]}" --limit 5 "${TESTS}/one.sh"
    [[ "$output" == *" jobs=$(cpu_count) "* ]] || { echo "$output"; false; }
    unset AGENT_PLATFORM_ROOT
    run "${RUN[@]}" --limit 5 "${TESTS}/one.sh"
    [[ "$output" == *" jobs=$(cpu_count) "* ]] || { echo "$output"; false; }
}

@test "a run takes what the CPUs leave after the live claims of other runs, never below 1, and removes a gone run's claim" {
    write_script "${TESTS}/one.sh" "true"
    use_platform
    local cores live gone
    cores="$(cpu_count)"
    sleep 30 &
    live=$!
    true &
    gone=$!
    wait "${gone}"
    write_claim "${live}" 1
    write_claim "${gone}" "${cores}"
    run "${RUN[@]}" --limit 5 "${TESTS}/one.sh"
    local left=$(( cores > 1 ? cores - 1 : 1 ))
    [[ "$output" == *" jobs=${left} "* ]] || { echo "$output"; kill "${live}"; false; }
    [ ! -e "${CLAIMS}/${gone}.json" ]
    write_claim "${live}" "$(( cores + 3 ))"
    run "${RUN[@]}" --limit 5 "${TESTS}/one.sh"
    kill "${live}"
    [[ "$output" == *" jobs=1 "* ]] || { echo "$output"; false; }
    [ "$(cd "${CLAIMS}" && ls)" = "${live}.json" ]
}

@test "--jobs N runs N at a time on a stop line and claims N while the run lasts, and the claim is gone when it ends" {
    use_platform stop
    write_script "${TESTS}/one.sh" "cat '${CLAIMS}'/*.json > '${BATS_TEST_TMPDIR}/seen'"
    run "${RUN[@]}" --limit 5 --jobs 3 "${TESTS}/one.sh"
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [[ "$output" == *" jobs=3 "* ]]
    grep -q '"parallel": 3' "${BATS_TEST_TMPDIR}/seen"
    [ -z "$(cd "${CLAIMS}" && ls)" ]
}
