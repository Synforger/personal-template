#!/usr/bin/env bats
# Tests for how the shipped ci.yml splits its gates over jobs: the count of shards a repository chooses in
# .tooling/repo/repo-choices.yaml, and the job of each shard handing TEST_SHARD to `task ci`.

CI_YML="${BATS_TEST_DIRNAME}/../_core/.github/workflows/ci.yml"

setup() {
    cd "${BATS_TEST_TMPDIR}" || return 1
    mkdir -p .tooling/repo
}

# shards_output — run the step of ci.yml that reads the count of shards, in the shell Actions uses, and print what it
# hands on.
shards_output() {
    awk '/^        id: shards$/ { step = 1; next }
         step && /^        run: \|$/ { body = 1; next }
         body && /^          / { print substr($0, 11); next }
         body { exit }' "${CI_YML}" > read-shards.sh
    [ -s read-shards.sh ] || return 1
    : > output
    GITHUB_OUTPUT="${PWD}/output" bash -eo pipefail read-shards.sh || return 1
    cat output
}

@test "without a choice the gates are one job with no shard, and a repository's ci_shards is the count of jobs" {
    [ "$(shards_output)" = 'shards=[""]' ]
    echo '# nothing chosen' > .tooling/repo/repo-choices.yaml
    [ "$(shards_output)" = 'shards=[""]' ]
    echo 'ci_shards: 1' > .tooling/repo/repo-choices.yaml
    [ "$(shards_output)" = 'shards=[""]' ]
    for line in 'ci_shards: 3' 'ci_shards: "3"  # the guard suite' $'ci_shards: \'3\'\r'; do
        printf '%s\n' "${line}" > .tooling/repo/repo-choices.yaml
        [ "$(shards_output)" = 'shards=["1/3","2/3","3/3"]' ] || { echo "${line}: $(shards_output)"; false; }
    done
    echo 'ci_shards: 20' > .tooling/repo/repo-choices.yaml
    expected='shards=["1/20"' shard=1
    while [ "${shard}" -lt 20 ]; do shard=$((shard + 1)); expected="${expected},\"${shard}/20\""; done
    [ "$(shards_output)" = "${expected}]" ]
}

@test "a ci_shards that is no whole number from 1 to 20 stops the run" {
    for line in 'ci_shards:' 'ci_shards: 0' 'ci_shards: 21' 'ci_shards: 05' 'ci_shards: two' 'ci_shards: 2.5' \
        $'ci_shards: 2\nci_shards: 3'; do
        printf '%s\n' "${line}" > .tooling/repo/repo-choices.yaml
        run shards_output
        [ "$status" -ne 0 ] || { echo "${line} passed: ${output}"; false; }
        [[ "$output" == *"ci_shards is not a whole number from 1 to 20"* ]] || { echo "${output}"; false; }
    done
}

@test "each job runs its shard: a matrix of the shards that does not stop the others, named gates when there is one" {
    grep -qF 'shard: ${{ fromJSON(needs.choices.outputs.shards) }}' "${CI_YML}"
    grep -qE '^      fail-fast: false$' "${CI_YML}"
    grep -qF 'TEST_SHARD: ${{ matrix.shard }}' "${CI_YML}"
    [ "$(grep -c 'run: task ci$' "${CI_YML}")" -eq 1 ]
}

@test "the gates job's name is literal, so a skipped run shows gates and not the expression" {
    # Actions evaluates `if` before the matrix and leaves the name of a skipped job unevaluated; a literal name gets
    # the matrix value added in brackets, `gates (k/N)`, and an empty value adds nothing.
    names="$(awk '/^  gates:$/ { job = 1; next } job && /^  [^ ]/ { exit } job && /^    name:/' "${CI_YML}")"
    [ "${names}" = '    name: gates' ] || { echo "${names}"; false; }
}
