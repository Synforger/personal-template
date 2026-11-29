#!/usr/bin/env bats
# Tests for .tooling/generate/gen_third_party_notices.py: the notes a repository adds to its notices, and
# which repositories have Python dependencies to list.

load helpers

NOTES=.tooling/repo/notice-notes.txt

setup() {
    mk_derived_repo
    mkdir -p .tooling/generate "${BATS_TEST_TMPDIR}/bin"
    cp "${TEMPLATE_ROOT}/_core/.tooling/generate/gen_third_party_notices.py" .tooling/generate/
    # A stand-in for pip-licenses, so the rows do not depend on what this machine has installed. With a
    # pyproject.toml, no lock file and no package.json it is the only tool that lists anything.
    touch pyproject.toml
    cat > "${BATS_TEST_TMPDIR}/bin/pip-licenses" <<'SH'
#!/bin/sh
echo '[{"Name": "sounddevice", "Version": "1.0", "License": "MIT", "URL": "https://example.com/a"},
       {"Name": "plain", "Version": "2.0", "License": "BSD", "URL": "UNKNOWN"}]'
SH
    chmod +x "${BATS_TEST_TMPDIR}/bin/pip-licenses"
}

generate() { PATH="${BATS_TEST_TMPDIR}/bin:${PATH}" run python3 .tooling/generate/gen_third_party_notices.py; }

rows() { grep '^| python ' THIRD_PARTY_NOTICES.md; }

@test "a noted package carries its note after the license, and the others stay as listed" {
    printf '%s\n' '# bundled libraries' '' 'sounddevice | bundles PortAudio, MIT' > "${NOTES}"
    generate
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [ "$(rows)" = "| python | plain | 2.0 | BSD | UNKNOWN |
| python | sounddevice | 1.0 | MIT (bundles PortAudio, MIT) | [link](https://example.com/a) |" ]
    [[ "$output" != *"warning:"* ]] || return 1
}

@test "with no notes file the rows are what the tool lists" {
    generate
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [ "$(rows)" = "| python | plain | 2.0 | BSD | UNKNOWN |
| python | sounddevice | 1.0 | MIT | [link](https://example.com/a) |" ]
    [[ "$output" != *"warning:"* ]] || return 1
}

@test "a note for a package that is no dependency is named, and the notices are still written" {
    printf '%s\n' 'gone | bundles something' 'sounddevice | bundles PortAudio, MIT' > "${NOTES}"
    generate
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [[ "$output" == *"warning: ${NOTES} names gone, which is not a dependency"* ]] || return 1
    rows | grep -q 'MIT (bundles PortAudio, MIT)'
}

@test "a notes line of another shape is named and nothing is written" {
    for line in 'sounddevice' 'sounddevice |' '| note' 'sounddevice | a | b' $'plain | a\nplain | b'; do
        printf '%s\n' "${line}" > "${NOTES}"
        generate
        [ "$status" -eq 1 ] || { echo "${line} passed"; false; }
        [[ "$output" == *"error: ${NOTES}:"* ]] || return 1
        [ ! -e THIRD_PARTY_NOTICES.md ]
    done
}

@test "with nothing declaring Python dependencies the environment is not listed and the notices stay" {
    rm pyproject.toml
    echo "written by hand" > THIRD_PARTY_NOTICES.md
    generate
    [ "$status" -eq 1 ] || { echo "$output"; false; }
    [[ "$output" == *"no deps collected, THIRD_PARTY_NOTICES.md is left as it is"* ]] || return 1
    [ "$(cat THIRD_PARTY_NOTICES.md)" = "written by hand" ]
}

@test "a requirements file or a frontend folder declares Python dependencies too" {
    rm pyproject.toml
    mkdir frontend
    for file in requirements-dev.txt setup.py frontend/pyproject.toml; do
        touch "${file}"
        generate
        [ "$status" -eq 0 ] || { echo "${file}: ${output}"; false; }
        rm "${file}" THIRD_PARTY_NOTICES.md
    done
}
