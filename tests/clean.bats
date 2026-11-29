#!/usr/bin/env bats
# Tests for .tooling/local-ci/clean.sh: the paths a repository declares for cleaning.

load helpers

setup() {
    mk_derived_repo
    mkdir -p out/cache keep "${BATS_TEST_TMPDIR}/outside/data"
}

run_clean() { run bash .tooling/local-ci/clean.sh "$1"; }

@test "cleaning everything removes the declared paths too" {
    printf '%s\n' '# build output' 'out/cache' 'absent/path  # not there yet' > .tooling/repo/clean-paths.txt
    run_clean all
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [ ! -e out/cache ]
    [ -d keep ]
}

@test "a declared path that leaves the repository stops the cleaning before anything is removed" {
    ln -s "${BATS_TEST_TMPDIR}/outside" link
    mkdir -p dist
    for path in ../outside/data /tmp keep/../.. . .git/objects link/data; do
        printf '%s\n' 'out/cache' "${path}" > .tooling/repo/clean-paths.txt
        run_clean all
        [ "$status" -eq 1 ] || { echo "${path} passed"; false; }
        [ -d out/cache ]
        [ -d dist ]
    done
    [ -d "${BATS_TEST_TMPDIR}/outside/data" ]
}
