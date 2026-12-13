#!/usr/bin/env bats
# A failed test makes bats 1.14 wait out the whole time limit, so the files that fail here run under a limit of 1.
# Tests for the bats runner (_core/.tooling/runners/run_bats.py and shards.py): files in parallel, files that run
# alone, a test past the limit that runs again by itself, what a run prints, the shards of a run, the seconds it
# writes, and the count of files at a time it takes from the machine's load line and the claims of other runs.

load helpers

# The limit of a run whose files must meet: far past the time a loaded machine takes to start a file.
MEETING_LIMIT=60

setup() {
    TESTS="${BATS_TEST_TMPDIR}/suite"
    mkdir -p "${TESTS}"
    cd "${BATS_TEST_TMPDIR}" || return 1
    RUN=(python3 "${RUNNERS}/run_bats.py")
}

# cpu_count — the machine's CPUs, as the runner counts them.
cpu_count() {
    python3 -c 'import os; print(os.cpu_count())'
}

# write_meeting — two files that each wait for the other to start, so they pass only when they run at the same time.
# The wait has no count of its own: only the limit ends it, so a file left waiting is past the limit, never just failed.
write_meeting() {
    local own other
    for own in a b; do
        other=$([ "${own}" = a ] && echo b || echo a)
        write_bats "${TESTS}/meet-${own}.bats" "touch '${BATS_TEST_TMPDIR}/${own}'
    until [ -e '${BATS_TEST_TMPDIR}/${other}' ]; do sleep 0.1; done"
    done
}

@test "files run at the same time: two files that wait for each other pass together" {
    write_meeting
    run "${RUN[@]}" --limit "${MEETING_LIMIT}" --jobs 2 "${TESTS}"
    [ "$status" -eq 0 ]
    [[ "$output" == *"bats: kind=all files=2 not-selected=0 red=0 again-by-itself=0 jobs=2"* ]]
}

@test "with one job two files that wait for each other do not meet: the first is past the limit and is run again" {
    write_meeting
    run "${RUN[@]}" --limit 1 --jobs 1 "${TESTS}"
    [[ "$output" == *"again-by-itself=1 jobs=1"* ]]
}

# run_green_and_red <jobs> — a run of one green file and one red file, which must be red and name only the red one.
run_green_and_red() {
    write_bats "${TESTS}/good.bats" true
    write_bats "${TESTS}/bad.bats" false
    run "${RUN[@]}" --limit 1 --jobs "$1" "${TESTS}"
    [ "$status" -eq 1 ] || { echo "$output"; return 1; }
    [[ "$output" == *"bats: red: ${TESTS}/bad.bats"* ]] || { echo "$output"; return 1; }
    [[ "$output" != *"bats: red: ${TESTS}/good.bats"* ]] || { echo "$output"; return 1; }
}

@test "a serial run is red on a red file and names only that file" {
    run_green_and_red 1
}

@test "a parallel run is red on a red file and names only that file, as a serial run does" {
    run_green_and_red 4
}

@test "a run of the default count of files at a time is green when every file is" {
    write_bats "${TESTS}/good.bats" true
    run "${RUN[@]}" --limit 1 "${TESTS}"
    [ "$status" -eq 0 ]
}

@test "a file declared alone runs after the others, with no other file running" {
    mkdir -p "${BATS_TEST_TMPDIR}/.tooling/repo"
    echo "alone | suite/alone.bats" > "${BATS_TEST_TMPDIR}/.tooling/repo/test-select.txt"
    write_bats "${TESTS}/crowd.bats" "touch '${BATS_TEST_TMPDIR}/busy'; sleep 1; rm '${BATS_TEST_TMPDIR}/busy'"
    write_bats "${TESTS}/alone.bats" "[ ! -e '${BATS_TEST_TMPDIR}/busy' ]"
    run "${RUN[@]}" --limit 2 --jobs 4 suite
    [ "$status" -eq 0 ]
    [ "$(grep -n '^===== suite/' <<<"$output" | tail -1 | cut -d: -f2 | cut -d' ' -f2)" = "suite/alone.bats" ]
}

# A test that is past the limit only while another file is running. The other file stays until this one has seen it.
write_crowded() {
    local busy="${BATS_TEST_TMPDIR}/busy" seen="${BATS_TEST_TMPDIR}/seen" gone="${BATS_TEST_TMPDIR}/gone"
    write_bats "${TESTS}/crowd.bats" "touch '${busy}'
    until [ -e '${seen}' ]; do sleep 0.1; done
    rm '${busy}'; touch '${gone}'"
    write_bats "${TESTS}/crowded.bats" "until [ -e '${busy}' ] || [ -e '${gone}' ]; do sleep 0.1; done
    if [ -e '${busy}' ]; then touch '${seen}'; sleep 10; fi"
}

@test "a test past the limit beside other files runs again by itself, and is green when it is quick alone" {
    write_crowded
    run "${RUN[@]}" --limit 2 --jobs 2 "${TESTS}"
    [ "$status" -eq 0 ]
    [[ "$output" == *"crowded.bats: past the limit beside other files (crowded); again by itself"* ]]
    [[ "$output" == *"red=0 again-by-itself=1"* ]]
}

@test "a test that is past the limit by itself too is red" {
    write_bats "${TESTS}/slow.bats" "sleep 10"
    run "${RUN[@]}" --limit 1 --jobs 2 "${TESTS}"
    [ "$status" -eq 1 ]
    [[ "$output" == *"red=1 again-by-itself=1"* ]]
    [[ "$output" == *"bats: red: ${TESTS}/slow.bats"* ]]
}

@test "a test that fails is red and is not run again" {
    write_bats "${TESTS}/bad.bats" false
    run "${RUN[@]}" --limit 1 --jobs 2 "${TESTS}"
    [ "$status" -eq 1 ]
    [[ "$output" == *"red=1 again-by-itself=0"* ]]
    [[ "$output" == *"bats: red: ${TESTS}/bad.bats"* ]]
}

@test "a selection from the selector is run, with its line, its notes and the count of files not run" {
    write_bats "${TESTS}/one.bats" true
    run bash -c "printf '%s\n' 'test-select: kind=part areas=x/contracts.txt files=1' '${TESTS}/one.bats' 'note: why' 'not-selected: 4' \
        | python3 '${RUNNERS}/run_bats.py' --limit 5 --selection -"
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "test-select: kind=part areas=x/contracts.txt files=1 parallel=$(cpu_count)" ]
    [[ "$output" == *"note: why"* ]]
    [[ "$output" == *"bats: kind=part files=1 not-selected=4 red=0"* ]]
    [[ "$output" == *"===== slowest 10 durations ====="* ]]
}

@test "a selection of no file runs nothing, needs no bats, and is green" {
    mkdir -p "${BATS_TEST_TMPDIR}/empty"
    run bash -c "printf '%s\n' 'test-select: kind=none areas=- files=0' 'not-selected: 4' \
        | env PATH='${BATS_TEST_TMPDIR}/empty' $(command -v python3) '${RUNNERS}/run_bats.py' --limit 5 --selection -"
    [ "$status" -eq 0 ]
    [[ "$output" == *"bats: kind=none files=0 not-selected=4 red=0"* ]]
}

@test "an empty selection, the output of a selector that failed, is refused and not read as no test" {
    run bash -c "printf '' | python3 '${RUNNERS}/run_bats.py' --limit 5 --selection -"
    [ "$status" -eq 2 ]
    [[ "$output" == *"no \`test-select:\` line"* ]]
}

@test "a machine without bats, or without timeout, stops with exit 69 and one line" {
    write_bats "${TESTS}/one.bats" true
    local python
    python="$(command -v python3)"
    # PATH holds only folders made here: Linux keeps bats and timeout in /usr/bin, so /usr/bin:/bin hides neither.
    mkdir -p "${BATS_TEST_TMPDIR}/empty" "${BATS_TEST_TMPDIR}/bin"
    run env PATH="${BATS_TEST_TMPDIR}/empty" "${python}" "${RUNNERS}/run_bats.py" --limit 5 "${TESTS}"
    [ "$status" -eq 69 ]
    [[ "$output" == "run_bats: bats is not installed"* ]]
    ln -s "$(command -v bats)" "${BATS_TEST_TMPDIR}/bin/bats"
    run env PATH="${BATS_TEST_TMPDIR}/bin" "${python}" "${RUNNERS}/run_bats.py" --limit 5 "${TESTS}"
    [ "$status" -eq 69 ]
    [[ "$output" == "run_bats: timeout is not installed"* ]]
}

# write_tests <path> <count> — a bats file with <count> tests that pass.
write_tests() {
    mkdir -p "$(dirname "$1")"
    { echo '#!/usr/bin/env bats'; for number in $(seq "$2"); do printf '@test "t%s" {\n    true\n}\n' "${number}"; done; } > "$1"
}

# ran_files — the files a run printed a header for, one on each line, sorted.
ran_files() {
    grep '^===== suite/' <<<"$output" | cut -d' ' -f2 | sort
}

# write_uneven_files — six files of one or two tests each: more files than shards, of unequal weight.
write_uneven_files() {
    local number
    for number in $(seq 6); do write_tests "${TESTS}/f${number}.bats" "$(( number % 2 + 1 ))"; done
}

@test "the shards of a run hold every file once, and the line names the shard" {
    write_uneven_files
    : > "${BATS_TEST_TMPDIR}/all-shards"
    for shard in 1/3 2/3 3/3; do
        run "${RUN[@]}" --limit 5 --shard "${shard}" suite
        [ "$status" -eq 0 ] || { echo "$output"; false; }
        [[ "$output" == *"bats: kind=all shard=${shard} files="* ]] || { echo "$output"; false; }
        [[ "$output" == *"bats: shard=${shard} runs "*" of 6 files, weight "* ]] || { echo "$output"; false; }
        ran_files >> "${BATS_TEST_TMPDIR}/all-shards"
    done
    [ "$(sort "${BATS_TEST_TMPDIR}/all-shards")" = "$(cd "${BATS_TEST_TMPDIR}" && find suite -name '*.bats' | sort)" ]
    [ -z "$(sort "${BATS_TEST_TMPDIR}/all-shards" | uniq -d)" ]
}

@test "the same files split the same way, with the shard from --shard or from TEST_SHARD" {
    write_uneven_files
    run "${RUN[@]}" --limit 5 --shard 2/3 suite
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    local first
    first="$(ran_files)"
    [ -n "${first}" ]
    TEST_SHARD=2/3 run "${RUN[@]}" --limit 5 suite
    [ "$(ran_files)" = "${first}" ]
}

@test "a run with no shard runs every file, and its line names no shard" {
    write_uneven_files
    run "${RUN[@]}" --limit 5 suite
    [[ "$output" == *"bats: kind=all files=6 "* ]]
    [[ "$output" != *"shard="* ]]
}

# write_weighed_files — three files of one test and d.bats of three.
write_weighed_files() {
    local name
    for name in a b c; do write_tests "${TESTS}/${name}.bats" 1; done
    write_tests "${TESTS}/d.bats" 3
}

@test "a file weighs the count of its tests when there is no test-seconds.txt" {
    write_weighed_files
    run "${RUN[@]}" --limit 5 --shard 1/2 suite
    [ "$(ran_files | tr '\n' ' ')" = "suite/d.bats " ] || { echo "$output"; false; }
    [[ "$output" == *"runs 1 of 4 files, weight 3.0 of 6.0"* ]]
}

@test "a file weighs its seconds in test-seconds.txt, and the count of its tests when no line names it" {
    write_weighed_files
    mkdir -p .tooling/repo
    printf '%s\n' '# seconds of one run' '' 'suite/a.bats 10.5' > .tooling/repo/test-seconds.txt
    run "${RUN[@]}" --limit 5 --shard 1/2 suite
    [ "$(ran_files | tr '\n' ' ')" = "suite/a.bats " ] || { echo "$output"; false; }
    [[ "$output" == *"runs 1 of 4 files, weight 10.5 of 15.5"* ]]
}

@test "a shard that is not k/N, a k outside 1 to N and a seconds file of another shape stop with exit 2 and one line" {
    write_tests "${TESTS}/one.bats" 1
    for shard in x 3 0/3 4/3 1/0 "1 / 2"; do
        run "${RUN[@]}" --limit 5 --shard "${shard}" suite
        [ "$status" -eq 2 ] || { echo "${shard}: ${output}"; false; }
        [ "${#lines[@]}" -eq 1 ] && [[ "${lines[0]}" == "run_bats: the shard "* ]] || { echo "${shard}: ${output}"; false; }
    done
    TEST_SHARD=5/4 run "${RUN[@]}" --limit 5 suite
    [ "$status" -eq 2 ]
    mkdir -p .tooling/repo
    echo 'suite/one.bats fast' > .tooling/repo/test-seconds.txt
    run "${RUN[@]}" --limit 5 --shard 1/1 suite
    [ "$status" -eq 2 ]
    [[ "$output" == "run_bats: .tooling/repo/test-seconds.txt:1: not \`<path> <seconds>\`"* ]]
}

@test "a file declared alone takes its place in a shard by its weight and runs by itself in that shard" {
    mkdir -p .tooling/repo
    echo "alone | suite/alone.bats" > .tooling/repo/test-select.txt
    printf '%s\n' 'suite/crowd.bats 5' 'suite/other.bats 5' 'suite/alone.bats 1' > .tooling/repo/test-seconds.txt
    write_bats "${TESTS}/crowd.bats" "touch '${BATS_TEST_TMPDIR}/busy'; sleep 1; rm '${BATS_TEST_TMPDIR}/busy'"
    write_bats "${TESTS}/other.bats" true
    write_bats "${TESTS}/alone.bats" "[ ! -e '${BATS_TEST_TMPDIR}/busy' ]"
    run "${RUN[@]}" --limit 3 --jobs 4 --shard 1/2 suite
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [ "$(ran_files | tr '\n' ' ')" = "suite/alone.bats suite/crowd.bats " ]
    [ "$(grep '^===== suite/' <<<"$output" | tail -1 | cut -d' ' -f2)" = "suite/alone.bats" ]
}

@test "--write-seconds writes a sorted line of <path> <seconds> for each file run, keeps the files not run and drops the gone" {
    write_tests "${TESTS}/b.bats" 1
    write_tests "${TESTS}/a.bats" 2
    write_tests "${TESTS}/kept.bats" 1
    printf '%s\n' 'suite/kept.bats 3.0' 'suite/gone.bats 9.0' 'suite/a.bats 99.0' > seconds.txt
    run "${RUN[@]}" --limit 5 --write-seconds seconds.txt suite/a.bats suite/b.bats
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [[ "$output" == *"bats: wrote the seconds of 2 files to seconds.txt"* ]]
    [ "$(cut -d' ' -f1 seconds.txt | tr '\n' ' ')" = "suite/a.bats suite/b.bats suite/kept.bats " ] || { cat seconds.txt; false; }
    grep -qx 'suite/kept.bats 3.0' seconds.txt
    ! grep -q '99.0' seconds.txt
    ! grep -qvE '^suite/[a-z]+\.bats [0-9]+\.[0-9]$' seconds.txt
}

# --- the count of files at a time: the machine's load line and the claims of other runs ----------------------------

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

# run_selected [runner flags] — run suite/one.bats through a selection, as `task ci` runs the selector's output.
run_selected() {
    run bash -c "printf '%s\n' 'test-select: kind=all areas=- files=1' '${TESTS}/one.bats' \
        | python3 '${RUNNERS}/run_bats.py' --limit 5 --selection - $*"
}

@test "on a narrow or stop load line a run takes one file at a time, and the selection's line names the count" {
    write_bats "${TESTS}/one.bats" true
    for state in narrow stop; do
        use_platform "${state}"
        run_selected
        [ "$status" -eq 0 ] || { echo "$output"; false; }
        [ "${lines[0]}" = "test-select: kind=all areas=- files=1 parallel=1" ] || { echo "${state}: ${output}"; false; }
        [[ "$output" == *"bats: kind=all files=1 not-selected=0 red=0 again-by-itself=0 jobs=1 "* ]]
    done
    use_platform under
    run_selected
    [ "${lines[0]}" = "test-select: kind=all areas=- files=1 parallel=$(cpu_count)" ] || { echo "$output"; false; }
}

@test "a run takes what the CPUs leave after the live claims of other runs, never below 1, and removes a gone run's claim" {
    write_bats "${TESTS}/one.bats" true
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
    run_selected
    local left=$(( cores > 1 ? cores - 1 : 1 ))
    [ "${lines[0]}" = "test-select: kind=all areas=- files=1 parallel=${left}" ] || { echo "$output"; kill "${live}"; false; }
    [ ! -e "${CLAIMS}/${gone}.json" ]
    write_claim "${live}" "$(( cores + 3 ))"
    run_selected
    kill "${live}"
    [ "${lines[0]}" = "test-select: kind=all areas=- files=1 parallel=1" ] || { echo "$output"; false; }
    [ "$(cd "${CLAIMS}" && ls)" = "${live}.json" ]
}

@test "two runs that start together do not both take the cores the other took" {
    # The file of each run waits for the file of the other, so both runs hold their claim at the same time.
    write_bats "${TESTS}/one.bats" "touch '${BATS_TEST_TMPDIR}/running-'\$\$
    until set -- '${BATS_TEST_TMPDIR}'/running-*; [ \$# -ge 2 ]; do sleep 0.1; done"
    use_platform
    local cores live
    cores="$(cpu_count)"
    sleep 30 &
    live=$!
    # Another run holds all the cores but 2, so the two left go to one run and the other runs one file.
    [ "${cores}" -le 2 ] || write_claim "${live}" "$(( cores - 2 ))"
    local runs=()
    for name in first second; do
        printf '%s\n' 'test-select: kind=all areas=- files=1' "${TESTS}/one.bats" \
            | python3 "${RUNNERS}/run_bats.py" --limit 5 --selection - > "${BATS_TEST_TMPDIR}/${name}.out" 2>&1 &
        runs+=("$!")
    done
    wait "${runs[@]}"
    kill "${live}"
    local taken
    taken="$(cd "${BATS_TEST_TMPDIR}" && sed -n 's/^test-select: .* parallel=\([0-9]*\)$/\1/p' first.out second.out \
        | sort -n | tr '\n' ' ')"
    [ "${taken}" = "1 $(( cores < 2 ? 1 : 2 )) " ] || { echo "taken: ${taken}"; cat "${BATS_TEST_TMPDIR}"/*.out; false; }
}

@test "a machine without a platform folder runs as many files at a time as it has CPUs, and so does one with no line or claim" {
    write_bats "${TESTS}/one.bats" true
    run_selected
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "test-select: kind=all areas=- files=1 parallel=$(cpu_count)" ] || { echo "$output"; false; }
    [ ! -e "${BATS_TEST_TMPDIR}/platform" ]
    use_platform
    run_selected
    [ "${lines[0]}" = "test-select: kind=all areas=- files=1 parallel=$(cpu_count)" ] || { echo "$output"; false; }
}

@test "--jobs N runs N at a time on a stop line and claims N while the run lasts, and the claim is gone when it ends" {
    use_platform stop
    write_bats "${TESTS}/one.bats" "cat '${CLAIMS}'/*.json > '${BATS_TEST_TMPDIR}/seen'"
    run_selected --jobs 3
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [ "${lines[0]}" = "test-select: kind=all areas=- files=1 parallel=3" ]
    [[ "$output" == *" jobs=3 "* ]]
    grep -q '"parallel": 3' "${BATS_TEST_TMPDIR}/seen"
    [ -z "$(cd "${CLAIMS}" && ls)" ]
}
