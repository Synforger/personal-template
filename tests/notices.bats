#!/usr/bin/env bats
# Tests for .tooling/generate/gen_third_party_notices.py: the notes a repository adds to its notices, which
# repositories have Python dependencies to list, what a uv lock counts and says when it names none, and what
# is rewritten in a file that holds markers.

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
echo "$*" > "${PIP_LICENSES_ARGS}"
echo '[{"Name": "sounddevice", "Version": "1.0", "License": "MIT", "URL": "https://example.com/a"},
       {"Name": "plain", "Version": "2.0", "License": "BSD", "URL": "UNKNOWN"}]'
SH
    chmod +x "${BATS_TEST_TMPDIR}/bin/pip-licenses"
}

generate() { PIP_LICENSES_ARGS="${BATS_TEST_TMPDIR}/pip-licenses.args" PATH="${BATS_TEST_TMPDIR}/bin:${PATH}" run python3 .tooling/generate/gen_third_party_notices.py; }

rows() { grep '^| python ' THIRD_PARTY_NOTICES.md; }

@test "a noted package carries its note after the license, and the others stay as listed" {
    printf '%s\n' '# bundled libraries' '' 'sounddevice | bundles PortAudio, MIT' > "${NOTES}"
    generate
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [ "$(rows)" = "| python | plain | 2.0 | BSD |  |
| python | sounddevice | 1.0 | MIT (bundles PortAudio, MIT) | [link](https://example.com/a) |" ]
    [[ "$output" != *"warning:"* ]] || return 1
}

@test "with no notes file the rows are what the tool lists" {
    generate
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [ "$(rows)" = "| python | plain | 2.0 | BSD |  |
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

# A stand-in for uv in a repository with a lock. `export` names the run-time packages. `run` lists what is
# installed: the project, the packages of the default groups unless they are turned off, and, only with
# `--with-system`, pip-licenses' own packages: prettytable (also in the stand-in's default group) and
# wcwidth (also a run-time package, here at a second version).
mk_uv_stand_in() {
    touch uv.lock
    cat > "${BATS_TEST_TMPDIR}/bin/uv" <<'SH'
#!/bin/sh
has() { case " $args " in *" $1 "*) return 0 ;; esac; return 1; }
row() { printf '{"Name": "%s", "Version": "%s", "License": "MIT", "URL": "UNKNOWN"}' "$1" "$2"; }
args="$*"
urls='{}'
[ -n "$PROJECT_URLS" ] && urls="$PROJECT_URLS"
has --project-urls && { echo "$urls"; exit 0; }
if [ "$1" = export ]; then
    dev=''
    has --no-default-groups || dev=', {"name": "pytest", "version": "9"}, {"name": "prettytable", "version": "3"}'
    own=''
    has --no-emit-project || own=', {"name": "own-tool", "version": "1"}'
    echo "{\"components\": [{\"name\": \"runtime-dep\", \"version\": \"1.0\"},
        {\"name\": \"wcwidth\", \"version\": \"0.2\"}, {\"name\": \"local-dep\"}${dev}${own}]}"
    exit 0
fi
rows="$(row own_tool 1), $(row Runtime_Dep 1.0), $(row local-dep 3), $(row local-dep 3)"
has --no-default-groups && has --isolated || rows="$rows, $(row pytest 9)"
has --with-system && rows="$rows, $(row pip-licenses 5), $(row prettytable 3), $(row wcwidth 0.2), $(row wcwidth 0.9)"
echo "[$rows]"
SH
    chmod +x "${BATS_TEST_TMPDIR}/bin/uv"
}

@test "with a uv lock neither the development groups nor the repository's own package is listed" {
    mk_uv_stand_in
    generate
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [ "$(rows | grep -v wcwidth)" = "| python | local-dep | 3 | MIT |  |
| python | Runtime_Dep | 1.0 | MIT |  |" ] || { rows; false; }
}

@test "with a uv lock a dependency that pip-licenses uses too is listed, at the locked version only" {
    mk_uv_stand_in
    generate
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [ "$(rows | grep wcwidth)" = "| python | wcwidth | 0.2 | MIT |  |" ] || { rows; false; }
}

@test "a uv lock that names no run-time dependency is said so, and an unlisted one writes nothing" {
    touch uv.lock
    printf '%s\n' '#!/bin/sh' '[ "$1" = export ] && echo "{\"components\": []}" && exit 0' 'exit 9' \
        > "${BATS_TEST_TMPDIR}/bin/uv"
    chmod +x "${BATS_TEST_TMPDIR}/bin/uv"
    generate
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [ "$(tail -n 2 THIRD_PARTY_NOTICES.md)" = '
This project has no run-time dependencies.' ] || { cat THIRD_PARTY_NOTICES.md; false; }
    ! grep -q '^|' THIRD_PARTY_NOTICES.md || return 1
    # A dependency the lock names for another platform is installed nowhere here: that is not "none".
    printf '%s\n' '#!/bin/sh' '[ "$1" = export ] && echo "{\"components\": [{\"name\": \"elsewhere\"}]}" && exit 0' \
        'echo "[]"' > "${BATS_TEST_TMPDIR}/bin/uv"
    echo "written by hand" > THIRD_PARTY_NOTICES.md
    generate
    [ "$status" -eq 1 ] || { echo "$output"; false; }
    [ "$(cat THIRD_PARTY_NOTICES.md)" = "written by hand" ]
}

@test "with a pair of markers only the table between them changes" {
    printf '%s\r\n' '# Ours' '<!-- generated:start -->' '| old table |' '<!-- generated:end -->' > THIRD_PARTY_NOTICES.md
    printf 'by hand, no final newline  ' >> THIRD_PARTY_NOTICES.md
    printf '%s\r\n' '# Ours' '<!-- generated:start -->' \
        '| lang | package | version | license | source |' '|---|---|---|---|---|' \
        '| python | plain | 2.0 | BSD |  |' \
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

# A package installed in the environment, with the `Project-URL` lines it declares.
mk_dist() {
    local name="$1"; shift
    mkdir -p "${BATS_TEST_TMPDIR}/site/${name}-1.0.dist-info"
    printf '%s\n' 'Metadata-Version: 2.1' "Name: ${name}" 'Version: 1.0' "$@" \
        > "${BATS_TEST_TMPDIR}/site/${name}-1.0.dist-info/METADATA"
}

@test "pip-licenses reads the license a package declares, as it does with a lock" {
    generate
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [[ "$(cat "${BATS_TEST_TMPDIR}/pip-licenses.args")" == *"--from=meta"* ]]
}

@test "a package that pip-licenses gives no URL takes the Project-URL that is Homepage, else Source, else the first, else none" {
    mk_dist home 'Project-URL: Source, https://example.com/home-source' 'Project-URL: github, https://example.com/home-github' \
        'Project-URL: HOMEPAGE, https://example.com/home'
    mk_dist source 'Project-URL: github, https://example.com/source-github' 'Project-URL: Source, https://example.com/source'
    mk_dist repository 'Project-URL: github, https://example.com/repository-github' 'Project-URL: Repository, https://example.com/repository'
    mk_dist first 'Project-URL: github, https://example.com/first' 'Project-URL: docs, https://example.com/first-docs'
    mk_dist bare
    mk_dist fine 'Project-URL: Homepage, https://example.com/fine-project'
    cat > "${BATS_TEST_TMPDIR}/bin/pip-licenses" <<'SH'
#!/bin/sh
echo '[{"Name": "Home", "Version": "1.0", "License": "MIT", "URL": "UNKNOWN"},
       {"Name": "source", "Version": "1.0", "License": "MIT", "URL": ""},
       {"Name": "repository", "Version": "1.0", "License": "MIT", "URL": "UNKNOWN"},
       {"Name": "first", "Version": "1.0", "License": "MIT", "URL": "UNKNOWN"},
       {"Name": "bare", "Version": "1.0", "License": "MIT", "URL": "UNKNOWN"},
       {"Name": "fine", "Version": "1.0", "License": "MIT", "URL": "https://example.com/fine"}]'
SH
    PYTHONPATH="${BATS_TEST_TMPDIR}/site" generate
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [ "$(rows)" = "| python | bare | 1.0 | MIT |  |
| python | fine | 1.0 | MIT | [link](https://example.com/fine) |
| python | first | 1.0 | MIT | [link](https://example.com/first) |
| python | Home | 1.0 | MIT | [link](https://example.com/home) |
| python | repository | 1.0 | MIT | [link](https://example.com/repository) |
| python | source | 1.0 | MIT | [link](https://example.com/source) |" ] || { rows; false; }
    ! grep -q UNKNOWN THIRD_PARTY_NOTICES.md || return 1
}

@test "with a uv lock a package that pip-licenses gives no URL takes the one read in the same environment" {
    mk_uv_stand_in
    PROJECT_URLS='{"runtime-dep": "https://example.com/runtime-dep"}' generate
    [ "$status" -eq 0 ] || { echo "$output"; false; }
    [ "$(rows | grep -v wcwidth)" = "| python | local-dep | 3 | MIT |  |
| python | Runtime_Dep | 1.0 | MIT | [link](https://example.com/runtime-dep) |" ] || { rows; false; }
}
