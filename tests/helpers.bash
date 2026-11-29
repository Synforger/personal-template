# Shared fixtures for the personal-template test suite.
#
# Each test builds a throwaway derived-repo layout under $BATS_TEST_TMPDIR
# with the scripts under test copied in, so nothing in this checkout is
# mutated and the suite runs identically anywhere.

TEMPLATE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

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
