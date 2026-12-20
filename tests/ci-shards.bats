#!/usr/bin/env bats
# Tests for how the shipped ci.yml splits its gates over jobs: the count of shards a repository chooses in
# .tooling/repo/repo-choices.yaml, which the sync writes into the matrix, and the job of each shard handing TEST_SHARD
# to `task ci`.

load helpers

setup_file() { synced_repo_file; }

setup() { synced_repo_setup; }

TEMPLATE_CI_YML="${BATS_TEST_DIRNAME}/../_core/.github/workflows/ci.yml"

# matrix_line — the line of the repository's ci.yml that holds the shards.
matrix_line() { choice_lines ci_shards | sed -E 's/^ +shard: (.*[]]) +# choice: ci_shards$/\1/'; }

@test "without a choice the gates are one job with no shard, and a repository's ci_shards is the count of jobs" {
    [ "$(matrix_line)" = '[""]' ]
    take_choices '# nothing chosen'
    [ "$(matrix_line)" = '[""]' ]
    take_choices 'ci_shards: 1'
    [ "$(matrix_line)" = '[""]' ]
    for line in 'ci_shards: 3' 'ci_shards: "3"  # the guard suite' $'ci_shards: \'3\'\r'; do
        take_choices "${line}"
        [ "$status" -eq 0 ] || { echo "${line}: ${output}"; false; }
        [ "$(matrix_line)" = '["1/3","2/3","3/3"]' ] || { echo "${line}: $(matrix_line)"; false; }
    done
}

@test "twenty shards are twenty jobs, the last count that is accepted" {
    take_choices 'ci_shards: 20'
    [ "$status" -eq 0 ] || { echo "${output}"; false; }
    expected='["1/20"' shard=1
    while [ "${shard}" -lt 20 ]; do shard=$((shard + 1)); expected="${expected},\"${shard}/20\""; done
    [ "$(matrix_line)" = "${expected}]" ]
}

@test "a ci_shards that is no whole number from 1 to 20 stops the sync and changes nothing" {
    for line in 'ci_shards:' 'ci_shards: 0' 'ci_shards: 21' 'ci_shards: 05' 'ci_shards: two' 'ci_shards: 2.5' \
        $'ci_shards: 2\nci_shards: 3'; do
        take_choices "${line}"
        [ "$status" -eq 1 ] || { echo "${line} passed: ${output}"; false; }
        [[ "$output" == *"ci_shards is not a whole number from 1 to 20"* ]] || { echo "${output}"; false; }
        [ -z "$(git status --porcelain -- .github .tooling/repo/template-lock.txt)" ]
    done
}

@test "each job runs its shard: a matrix of the shards that does not stop the others, named gates when there is one" {
    grep -qE '^        shard: \[""\] +# choice: ci_shards$' "${TEMPLATE_CI_YML}"
    grep -qE '^      fail-fast: false$' "${TEMPLATE_CI_YML}"
    grep -qF 'TEST_SHARD: ${{ matrix.shard }}' "${TEMPLATE_CI_YML}"
    [ "$(grep -c 'run: task ci$' "${TEMPLATE_CI_YML}")" -eq 1 ]
}

@test "the gates job's name is literal, so a skipped run shows gates and not the expression" {
    # Actions evaluates `if` before the matrix and leaves the name of a skipped job unevaluated; a literal name gets
    # the matrix value added in brackets, `gates (k/N)`, and an empty value adds nothing.
    names="$(awk '/^  gates:$/ { job = 1; next } job && /^  [^ ]/ { exit } job && /^    name:/' "${TEMPLATE_CI_YML}")"
    [ "${names}" = '    name: gates' ] || { echo "${names}"; false; }
}
