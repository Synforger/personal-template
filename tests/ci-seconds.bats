#!/usr/bin/env bats
# Tests for ci_seconds.py: the seconds of each test file read from the logs of a CI run's jobs, in the form of
# .tooling/repo/test-seconds.txt. A `gh` of the test's own stands in for GitHub and prints a sample log, so nothing
# goes to the network.

load helpers

# `run --separate-stderr` keeps the seconds file apart from the lines about the jobs.
bats_require_minimum_version 1.5.0

setup() {
    cd "${BATS_TEST_TMPDIR}" || return 1
    mkdir -p bin
    # The stand-in gh: it notes its arguments and prints the sample log, or fails as gh does when FAKE_GH_FAILS is set.
    cat > bin/gh <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" > "${BATS_TEST_TMPDIR}/gh-arguments"
if [ -n "${FAKE_GH_FAILS:-}" ]; then echo 'run 1 is still in progress; logs will be available when it is complete' >&2; exit 1; fi
cat "${BATS_TEST_TMPDIR}/run.log"
EOF
    chmod +x bin/gh
    PATH="${BATS_TEST_TMPDIR}/bin:${PATH}"
    RUN=(python3 "${RUNNERS}/ci_seconds.py")
}

# log_line <job> <text> — one line of `gh run view --log`: the job, the step and the time before the text.
log_line() {
    printf '%s\tRun the local gate suite\t2026-12-07T06:36:09.7120956Z %s\n' "$1" "$2"
}

# write_sample_log — two green jobs, with the lines around a file's header that are not one.
write_sample_log() {
    {
        log_line 'gates (1/2)' 'bats: shard=1/2 runs 2 of 3 files, weight 30.0 of 45.0'
        log_line 'gates (1/2)' '===== tests/a.bats (20.5s) ====='
        log_line 'gates (1/2)' 'ok 1 a'
        log_line 'gates (1/2)' '===== tests/b.bats (9.5s) ====='
        log_line 'gates (1/2)' '===== slowest 10 durations ====='
        log_line 'gates (1/2)' 'bats: kind=all shard=1/2 files=2 not-selected=0 red=0 again-by-itself=0 jobs=4 seconds=21.0'
        log_line 'gates (2/2)' '===== tests/c.bats (15.0s) ====='
        log_line 'gates (2/2)' 'echo ===== tests/d.bats (3.0s) ====='
        # A header with no job, step or time before it, and one with a job and no step or time.
        printf '%s\n' '===== tests/e.bats (4.0s) =====' $'gates (2/2)\t===== tests/f.bats (5.0s) ====='
    } > run.log
}

@test "the seconds of every file come from the headers in the log of each job, sorted by path as test-seconds.txt" {
    write_sample_log
    run --separate-stderr "${RUN[@]}" --run 47764948468 --repo owner/name
    [ "$status" -eq 0 ] || { echo "$output $stderr"; false; }
    [ "$output" = $'tests/a.bats 20.5\ntests/b.bats 9.5\ntests/c.bats 15.0' ]
    [ "$(cat gh-arguments)" = 'run view 47764948468 --log --repo owner/name' ]
    [[ "$stderr" == *"ci_seconds: gates (1/2): 2 files, 30.0s"* ]]
    [[ "$stderr" == *"ci_seconds: gates (2/2): 1 files, 15.0s"* ]]
    [[ "$stderr" == *"ci_seconds: run 47764948468: 3 files from 2 jobs"* ]]
}

@test "a line without the log's head or without a file's header is not read as a file's seconds" {
    write_sample_log
    run --separate-stderr "${RUN[@]}" --run 1
    [ "$status" -eq 0 ]
    for path in tests/d.bats tests/e.bats tests/f.bats; do
        [[ "$output" != *"${path}"* ]] || { echo "${path} was read: ${output}"; false; }
    done
}

@test "a red job still gives its green files, a file run again takes the later seconds, and one in two jobs the larger" {
    {
        log_line 'gates (1/2)' '===== tests/a.bats (3.0s) ====='
        log_line 'gates (1/2)' '===== tests/slow.bats (40.0s) ====='
        log_line 'gates (1/2)' '===== tests/slow.bats: past the limit beside other files (t1); again by itself ====='
        log_line 'gates (1/2)' '===== tests/slow.bats (12.0s) again by itself ====='
        log_line 'gates (1/2)' '===== tests/bad.bats (8.0s) ====='
        log_line 'gates (1/2)' 'bats: red: tests/bad.bats'
        log_line 'gates (2/2)' '===== tests/a.bats (4.0s) ====='
    } > run.log
    run --separate-stderr "${RUN[@]}" --run 1
    [ "$status" -eq 0 ]
    [ "$output" = $'tests/a.bats 4.0\ntests/slow.bats 12.0' ] || { echo "$output"; false; }
    [[ "$stderr" == *"ci_seconds: gates (1/2): 2 files, 15.0s, 1 red left out"* ]]
}

@test "a script run_scripts.py names red is left out too" {
    {
        log_line 'gates (1/1)' '===== tests/test-a.sh (2.0s) ====='
        log_line 'gates (1/1)' '===== tests/test-bad.sh (9.0s) ====='
        log_line 'gates (1/1)' 'scripts: red: tests/test-bad.sh'
    } > run.log
    run --separate-stderr "${RUN[@]}" --run 1
    [ "$status" -eq 0 ]
    [ "$output" = 'tests/test-a.sh 2.0' ] || { echo "$output"; false; }
    [[ "$stderr" == *"1 red left out"* ]]
}

@test "the headers run_bats.py prints are the ones read, and a file it names red is left out" {
    write_bats suite/good.bats true
    write_bats suite/bad.bats false
    run python3 "${RUNNERS}/run_bats.py" --limit 1 suite
    [ "$status" -eq 1 ]
    while IFS= read -r line; do log_line 'gates' "${line}"; done <<<"$output" > run.log
    run --separate-stderr "${RUN[@]}" --run 1
    [ "$status" -eq 0 ]
    [[ "$output" =~ ^suite/good\.bats\ [0-9]+\.[0-9]$ ]] || { echo "$output"; false; }
}

@test "--write keeps a line the run did not replace while its file is there, and drops the line of a file gone" {
    write_sample_log
    mkdir -p tests
    touch tests/a.bats tests/kept.bats
    printf '%s\n' 'tests/a.bats 99.0' 'tests/kept.bats 7.0' 'tests/gone.bats 9.0' > seconds.txt
    run "${RUN[@]}" --run 1 --write seconds.txt
    [ "$status" -eq 0 ]
    [ "$(cat seconds.txt)" = $'tests/a.bats 20.5\ntests/b.bats 9.5\ntests/c.bats 15.0\ntests/kept.bats 7.0' ] \
        || { cat seconds.txt; false; }
    [[ "$output" == *"ci_seconds: wrote 4 lines to seconds.txt (3 from the run, 1 kept)"* ]]
}

@test "a gh that fails, a log with no file's seconds and a machine without gh each stop with their code and one line" {
    FAKE_GH_FAILS=1 run "${RUN[@]}" --run 1
    [ "$status" -eq 1 ]
    [[ "$output" == *"ci_seconds: gh could not print the log of run 1: run 1 is still in progress"* ]]
    log_line 'gates' 'bats: kind=all files=0 not-selected=0 red=0' > run.log
    run "${RUN[@]}" --run 1 --write seconds.txt
    [ "$status" -eq 1 ]
    [[ "$output" == *"ci_seconds: the log of run 1 names no green file's seconds"* ]]
    [ ! -e seconds.txt ]
    run "${RUN[@]}" --run latest
    [ "$status" -eq 2 ]
    mkdir -p only-python
    ln -s "$(command -v python3)" only-python/python3
    PATH="${BATS_TEST_TMPDIR}/only-python" run python3 "${RUNNERS}/ci_seconds.py" --run 1
    [ "$status" -eq 69 ]
    [[ "$output" == *"ci_seconds: gh is not installed"* ]]
}
