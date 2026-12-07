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

@test "without a choice the gates are one shard, and a repository's ci_shards is the count of jobs" {
    [ "$(shards_output)" = $'ci_shards=1\nshards=[1]' ]
    echo '# nothing chosen' > .tooling/repo/repo-choices.yaml
    [ "$(shards_output)" = $'ci_shards=1\nshards=[1]' ]
    for line in 'ci_shards: 3' 'ci_shards: "3"  # the guard suite' $'ci_shards: \'3\'\r'; do
        printf '%s\n' "${line}" > .tooling/repo/repo-choices.yaml
        [ "$(shards_output)" = $'ci_shards=3\nshards=[1,2,3]' ] || { echo "${line}: $(shards_output)"; false; }
    done
    echo 'ci_shards: 20' > .tooling/repo/repo-choices.yaml
    [ "$(shards_output)" = $'ci_shards=20\nshards=[1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20]' ]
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
    grep -qF "name: \${{ needs.choices.outputs.ci_shards == '1' && 'gates' || format('gates ({0}/{1})', matrix.shard, needs.choices.outputs.ci_shards) }}" "${CI_YML}"
    grep -qF "TEST_SHARD: \${{ needs.choices.outputs.ci_shards != '1' && format('{0}/{1}', matrix.shard, needs.choices.outputs.ci_shards) || '' }}" "${CI_YML}"
    [ "$(grep -c 'run: task ci$' "${CI_YML}")" -eq 1 ]
}
