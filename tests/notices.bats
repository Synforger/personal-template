#!/usr/bin/env bats
# Tests for .tooling/generate/gen_third_party_notices.py: the notes a repository adds to its notices, which
# repositories have Python dependencies to list, what a uv lock counts, and what is rewritten in a file that
# holds markers.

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

@test "with a uv lock neither the development groups nor the repository's own package is listed" {
    printf '%s\n' '[project] # ours' 'version = "1"' "name = 'Own.Tool'" \
        'authors = [' '    { name = "Someone" },' ']' > pyproject.toml
    touch uv.lock
    # A stand-in for uv: the groups it installs by default are listed unless the run asks for a fresh
    # environment without them, and the project is listed under another spelling of its name.
    cat > "${BATS_TEST_TMPDIR}/bin/uv" <<'SH'
#!/bin/sh
rows='{"Name": "own_tool", "Version": "1", "License": "MIT", "URL": "UNKNOWN"},
      {"Name": "runtime-dep", "Version": "1.0", "License": "MIT", "URL": "UNKNOWN"}'
fresh=0
for option in "$@"; do
    case "$option" in --isolated | --no-default-groups) fresh=$((fresh + 1)) ;; esac
done
[ "$fresh" -eq 2 ] || rows="$rows, {\"Name\": \"pytest\", \"Version\": \"9\", \"License\": \"MIT\", \"URL\": \"UNKNOWN\"}"
echo "[$rows]"
SH
    chmod +x "${BATS_TEST_TMPDIR}/bin/uv"
    generate
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [ "$(rows)" = "| python | runtime-dep | 1.0 | MIT | UNKNOWN |" ] || { rows; false; }
}

@test "with a pair of markers only the table between them changes" {
    printf '%s\r\n' '# Ours' '<!-- generated:start -->' '| old table |' '<!-- generated:end -->' > THIRD_PARTY_NOTICES.md
    printf 'by hand, no final newline  ' >> THIRD_PARTY_NOTICES.md
    printf '%s\r\n' '# Ours' '<!-- generated:start -->' \
        '| lang | package | version | license | source |' '|---|---|---|---|---|' \
        '| python | plain | 2.0 | BSD | UNKNOWN |' \
        '| python | sounddevice | 1.0 | MIT | [link](https://example.com/a) |' \
        '<!-- generated:end -->' > expected
    printf 'by hand, no final newline  ' >> expected
    generate
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    cmp expected THIRD_PARTY_NOTICES.md
}

@test "a file without markers, even one naming them inside a line, is written whole as a missing one is" {
    generate
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [ "$(head -n 8 THIRD_PARTY_NOTICES.md)" = '# Third-Party Notices

This file is **auto-generated** by `task gen-notices` (=
`.tooling/generate/gen_third_party_notices.py`). Do not edit by hand;
re-run the generator and commit the diff.

| lang | package | version | license | source |
|---|---|---|---|---|' ]
    cp THIRD_PARTY_NOTICES.md whole
    echo 'The `<!-- generated:start -->` line, by hand.' > THIRD_PARTY_NOTICES.md
    generate
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    cmp whole THIRD_PARTY_NOTICES.md
}

@test "markers that do not form one pair are named by line and nothing is written" {
    local s='<!-- generated:start -->' e='<!-- generated:end -->'
    # <the line to be named>:<the file's lines, joined by "/">
    for case in "2:a/$s" "1:$e/a" "1:$e/$s" "2:$s/$s/$e" "3:$s/$e/$s/$e" "3:$s/$e/$e"; do
        tr '/' '\n' <<< "${case#*:}" > THIRD_PARTY_NOTICES.md
        cp THIRD_PARTY_NOTICES.md before
        generate
        [ "$status" -eq 1 ] || { echo "${case} passed"; false; }
        [[ "$output" == *"error: THIRD_PARTY_NOTICES.md:${case%%:*}: "* ]] || { echo "${case}: ${output}"; false; }
        cmp before THIRD_PARTY_NOTICES.md
    done
}
