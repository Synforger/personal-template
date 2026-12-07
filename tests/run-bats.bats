#!/usr/bin/env bats
# A failed test makes bats 1.14 wait out the whole time limit, so the files that fail here run under a limit of 1.
# Tests for the bats runner (_core/.tooling/runners/run_bats.py): files in parallel, files that run alone, a test
# past the limit that runs again by itself, and what a run prints.

load helpers

setup() {
    TESTS="${BATS_TEST_TMPDIR}/suite"
    mkdir -p "${TESTS}"
    cd "${BATS_TEST_TMPDIR}" || return 1
    RUN=(python3 "${RUNNERS}/run_bats.py")
}

# write_meeting — two files that each wait for the other to start, so they pass only when they run at the same time.
write_meeting() {
    local own other
    for own in a b; do
        other=$([ "${own}" = a ] && echo b || echo a)
        write_bats "${TESTS}/meet-${own}.bats" "touch '${BATS_TEST_TMPDIR}/${own}'
    for _ in \$(seq 15); do if [ -e '${BATS_TEST_TMPDIR}/${other}' ]; then return 0; fi; sleep 0.1; done
    return 1"
    done
}

@test "files run at the same time: two files that wait for each other pass together, and with one job the first is run again" {
    write_meeting
    run "${RUN[@]}" --limit 1 --jobs 2 "${TESTS}"
    [ "$status" -eq 0 ]
    [[ "$output" == *"bats: kind=all files=2 not-selected=0 red=0 again-by-itself=0 jobs=2"* ]]
    rm -f "${BATS_TEST_TMPDIR}/a" "${BATS_TEST_TMPDIR}/b"
    run "${RUN[@]}" --limit 1 --jobs 1 "${TESTS}"
    [[ "$output" == *"again-by-itself=1 jobs=1"* ]]
}

@test "a parallel run is green and red as a serial run is, naming the same red file" {
    write_bats "${TESTS}/good.bats" true
    write_bats "${TESTS}/bad.bats" false
    run "${RUN[@]}" --limit 1 --jobs 1 "${TESTS}"
    serial_status="${status}"
    [[ "$output" == *"bats: red: ${TESTS}/bad.bats"* ]]
    [[ "$output" != *"bats: red: ${TESTS}/good.bats"* ]]
    run "${RUN[@]}" --limit 1 --jobs 4 "${TESTS}"
    [ "${status}" -eq "${serial_status}" ]
    [ "$status" -eq 1 ]
    [[ "$output" == *"bats: red: ${TESTS}/bad.bats"* ]]
    [[ "$output" != *"bats: red: ${TESTS}/good.bats"* ]]
    rm "${TESTS}/bad.bats"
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

# A test that is past the limit only while another file is running.
write_crowded() {
    write_bats "${TESTS}/crowd.bats" "touch '${BATS_TEST_TMPDIR}/busy'; sleep 1.2; rm '${BATS_TEST_TMPDIR}/busy'"
    write_bats "${TESTS}/crowded.bats" "sleep 0.3; if [ -e '${BATS_TEST_TMPDIR}/busy' ]; then sleep 10; fi"
}

@test "a test past the limit beside other files runs again by itself, and is green when it is quick alone" {
    write_crowded
    run "${RUN[@]}" --limit 2 --jobs 2 "${TESTS}"
    [ "$status" -eq 0 ]
    [[ "$output" == *"crowded.bats: past the limit beside other files (crowded); again by itself"* ]]
    [[ "$output" == *"red=0 again-by-itself=1"* ]]
}

@test "a test that is past the limit by itself too is red, and a test that fails is not run again" {
    write_bats "${TESTS}/slow.bats" "sleep 10"
    write_bats "${TESTS}/bad.bats" false
    run "${RUN[@]}" --limit 1 --jobs 2 "${TESTS}"
    [ "$status" -eq 1 ]
    [[ "$output" == *"red=2 again-by-itself=1"* ]]
    [[ "$output" == *"bats: red: ${TESTS}/slow.bats"* ]]
}

@test "a selection from the selector is run, with its line, its notes and the count of files not run" {
    write_bats "${TESTS}/one.bats" true
    run bash -c "printf '%s\n' 'test-select: kind=part areas=x/contracts.txt files=1' '${TESTS}/one.bats' 'note: why' 'not-selected: 4' \
        | python3 '${RUNNERS}/run_bats.py' --limit 5 --selection -"
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "test-select: kind=part areas=x/contracts.txt files=1" ]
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
