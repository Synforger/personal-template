# Shared fixtures for the personal-template test suite.
#
# Each test builds a throwaway derived-repo layout under $BATS_TEST_TMPDIR
# with the scripts under test copied in, so nothing in this checkout is
# mutated and the suite runs identically anywhere.

TEMPLATE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# A runner on a machine with a platform folder claims cores in it and reads its load line; the suite runs as CI
# does, without one, and a test that tries the claims names a folder of its own.
unset AGENT_PLATFORM_ROOT

# mk_derived_repo — create a minimal post-init repo layout and cd into it.
mk_derived_repo() {
    local dir="${BATS_TEST_TMPDIR}/derived-${RANDOM}"
    mkdir -p "${dir}/.tooling/local-ci"
    cp "${TEMPLATE_ROOT}/_core/.tooling/local-ci/setup-lib.sh" \
       "${TEMPLATE_ROOT}/_core/.tooling/local-ci/version-bump.sh" \
       "${TEMPLATE_ROOT}/_core/.tooling/local-ci/docs-check.sh" \
       "${TEMPLATE_ROOT}/_core/.tooling/local-ci/docs-check-ignore.base.txt" \
       "${TEMPLATE_ROOT}/_core/.tooling/local-ci/clean.sh" \
       "${dir}/.tooling/local-ci/"
    mkdir -p "${dir}/.tooling/repo"
    cd "${dir}" || return 1
    git init -q .
    git config user.email "fixture@example.com"
    git config user.name "Fixture"
    git config commit.gpgsign false
    git config core.hooksPath /dev/null
}

# write_bump_targets <version> — minimal bump-targets.yaml with one target.
write_bump_targets() {
    local version="$1"
    cat > .tooling/repo/bump-targets.yaml <<EOF
current_version: "${version}"

targets:
  - file: VERSION.txt
    replacements:
      - search: 'version={OLD}'
        replace: 'version={NEW}'
EOF
    echo "version=${version}" > VERSION.txt
}

run_version_bump() { run env LEVEL="${1:-patch}" DRY_RUN="${2:-0}" bash .tooling/local-ci/version-bump.sh; }
run_docs_check()   { run bash .tooling/local-ci/docs-check.sh; }

# --- repositories of the sync and drift tests ----------------------------------------
# Their commits are made with git's plumbing, which runs no hook; a test runs the hook itself.

export_identity() {
    export GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.com
    export GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=fixture@example.com
}

# commit_all <message> — stage everything of the current repository and commit it.
commit_all() {
    local parent=()
    git add -A
    if git rev-parse --quiet --verify HEAD >/dev/null; then parent=(-p HEAD); fi
    git update-ref HEAD "$(git commit-tree "$(git write-tree)" ${parent[@]+"${parent[@]}"} -m "$1")"
}

# copy_template <dir> [<path>] — the files git would carry of this checkout (or of <path> in it) into <dir>.
copy_template() {
    mkdir -p "$1"
    (cd "${TEMPLATE_ROOT}" && git ls-files -co --exclude-standard -z -- "${2:-.}" \
        | while IFS= read -r -d '' file; do if [ -f "${file}" ]; then printf '%s\0' "${file}"; fi; done \
        | xargs -0 tar -cf -) | tar -xf - -C "$1"
}

# mk_template_clone <dir> — a clone of the template as the sync reads it: `_core/` with one commit.
mk_template_clone() {
    copy_template "$1" _core
    (cd "$1" && git init -q -b develop . && commit_all "template")
}

# mk_target <dir> — a repository about to take the template: its own Taskfile, on a feature branch.
mk_target() {
    mkdir -p "$1"
    cp "${TEMPLATE_ROOT}/_core/Taskfile.yml" "$1/Taskfile.yml"
    git -C "$1" init -q -b feature/work .
}

# sync_into <template clone> <repository>
sync_into() { run python3 "$1/_core/.tooling/template/sync.py" --into "$2"; }

# first_sync — take the template at $TEMPLATE into $REPO, the current directory, and commit it.
first_sync() {
    sync_into "${TEMPLATE}" "${REPO}"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    commit_all "take the template"
}

# take_choices <line>... — write the lines as the choices file of the current repository and take the template again,
# so ci.yml is written with them.
take_choices() {
    mkdir -p .tooling/repo
    printf '%s\n' "$@" > .tooling/repo/repo-choices.yaml
    sync_into "${TEMPLATE}" "${REPO}"
}

# choice_lines <key> — the lines of the repository's ci.yml that take the choice of <key>.
choice_lines() { grep -E "# choice: $1\$" .github/workflows/ci.yml; }

# synced_repo_file — for a setup_file: a template clone and a repository that took it once and committed it.
synced_repo_file() {
    export_identity
    mk_template_clone "${BATS_FILE_TMPDIR}/template"
    mk_target "${BATS_FILE_TMPDIR}/repo"
    python3 "${BATS_FILE_TMPDIR}/template/_core/.tooling/template/sync.py" --into "${BATS_FILE_TMPDIR}/repo"
    (cd "${BATS_FILE_TMPDIR}/repo" && commit_all "take the template")
}

# synced_repo_setup — for a setup: a copy of that repository as $REPO, entered, and $TEMPLATE to take again.
synced_repo_setup() {
    export_identity
    TEMPLATE="${BATS_FILE_TMPDIR}/template"
    REPO="${BATS_TEST_TMPDIR}/repo"
    cp -R "${BATS_FILE_TMPDIR}/repo" "${REPO}"
    cd "${REPO}"
}

# --- repositories of the test-selection tests ------------------------------------------
# A repository of two areas, with its own origin, built under $BATS_TEST_TMPDIR.

RUNNERS="${TEMPLATE_ROOT}/_core/.tooling/runners"

# install_selection_tools — put the shipped runners, the contract checker and the template's declaration into the
# current repository, the paths a derived repository has them at.
install_selection_tools() {
    mkdir -p .tooling/runners .tooling/local-ci .tooling/repo
    cp "${RUNNERS}"/*.py .tooling/runners/
    cp "${TEMPLATE_ROOT}/_core/.tooling/local-ci/check_test_contracts.py" .tooling/local-ci/
    cp "${TEMPLATE_ROOT}/_core/.tooling/repo/test-select.txt" .tooling/repo/
}

# write_bats <path> <body> — a bats file with one test whose body is <body>.
write_bats() {
    mkdir -p "$(dirname "$1")"
    printf '#!/usr/bin/env bats\n@test "%s" {\n    %s\n}\n' "$(basename "$1" .bats)" "$2" > "$1"
}

# publish_and_branch — commit the current repository as the base branch, push it to a new origin, and start a
# feature branch.
publish_and_branch() {
    local origin="${BATS_TEST_TMPDIR}/origin-$$-${RANDOM}.git"
    git init -q --bare -b develop "${origin}"
    commit_all "base"
    git remote add origin "${origin}"
    git push -q origin develop
    git checkout -q -b feature/work
}

# mk_select_repo — two areas, `app` and `lib`, each with two or one passing bats files; cd into it on a feature branch.
mk_select_repo() {
    export_identity
    REPO="${BATS_TEST_TMPDIR}/repo"
    mkdir -p "${REPO}"
    cd "${REPO}" || return 1
    git init -q -b develop .
    git config core.hooksPath /dev/null
    install_selection_tools
    printf '%s\n' 'app/contracts.txt | app | app/tests/*.bats' 'lib/contracts.txt | lib | lib/tests/*.bats' \
        > .tooling/repo/test-areas.txt
    mkdir -p app lib docs src tests
    printf '# table\n' > app/contracts.txt
    printf '# table\n' > lib/contracts.txt
    write_bats app/tests/a.bats true
    write_bats app/tests/b.bats true
    write_bats lib/tests/c.bats true
    echo 'x = 1' > app/main.py
    echo 'y = 1' > lib/core.py
    echo '# readme' > README.md
    echo '# guide' > docs/guide.md
    echo 'z = 1' > src/app.py
    echo 'setup() { :; }' > tests/helpers.bash
    publish_and_branch
}

# select_report [args...] — run the selector in the current repository; the report is in $output.
select_report() {
    run python3 .tooling/runners/select_tests.py "$@"
}
