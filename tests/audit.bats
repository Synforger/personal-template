#!/usr/bin/env bats
# Tests for .tooling/local-ci/audit.sh and audit_targets.py: the dependency lists `task audit` scans.
#
# A throwaway repository holds dependency lists at several depths (added to git's index, never committed), and stand-ins
# for the scanners come first on PATH: a scanner reports findings when a file named VULN sits in its folder.

load helpers

setup() {
    REPO="${BATS_TEST_TMPDIR}/repo"
    STUBS="${BATS_TEST_TMPDIR}/stubs"
    export STUB_LOG="${BATS_TEST_TMPDIR}/stub.log"
    mkdir -p "${REPO}/.tooling/local-ci" "${STUBS}" "${BATS_TEST_TMPDIR}/home" \
        "${REPO}/web" "${REPO}/tools/deep/ui" "${REPO}/legacy" "${REPO}/pkg/extra" "${REPO}/app" "${REPO}/node_modules/x"
    cp "${TEMPLATE_ROOT}"/_core/.tooling/local-ci/{audit.sh,audit_targets.py,setup-lib.sh} "${REPO}/.tooling/local-ci/"
    git -C "${REPO}" init -q
    printf '[project]\nname = "r"\n' > "${REPO}/pyproject.toml"
    : > "${REPO}/uv.lock"
    : > "${REPO}/VULN"
    for folder in web tools/deep/ui legacy pkg/extra node_modules/x; do printf '{}\n' > "${REPO}/${folder}/package.json"; done
    : > "${REPO}/web/pnpm-lock.yaml"
    : > "${REPO}/tools/deep/ui/pnpm-lock.yaml"
    : > "${REPO}/tools/deep/ui/VULN"
    : > "${REPO}/legacy/package-lock.json"
    : > "${REPO}/pkg/extra/yarn.lock"
    printf '{}\n' > "${REPO}/app/Package.resolved"
    printf '[project]\nname = "sub"\n' > "${REPO}/pkg/pyproject.toml"
    git -C "${REPO}" add -A .
    git -C "${REPO}" rm -rq --cached node_modules
    stub uv 'echo "uv-ran: $PWD" >> "${STUB_LOG}"; [ -e VULN ] && { echo "Found 2 known vulnerabilities in 1 package"; exit 1; }; exit 0'
    stub pnpm 'echo "pnpm-ran: $PWD" >> "${STUB_LOG}"; [ -e VULN ] && { echo "3 vulnerabilities found"; exit 1; }; exit 0'
    stub npm 'echo "npm-ran: $PWD" >> "${STUB_LOG}"; exit 0'
    stub gitleaks 'echo "no leaks found"; exit 0'
}

TAB=$'\t'

# stub <name> <body> — a scanner stand-in on PATH.
stub() { printf '#!/bin/bash\n%s\n' "$2" > "${STUBS}/$1"; chmod +x "${STUBS}/$1"; }

# run_audit — the audit with HOME changed, so the machine's own anonymity scanner is not called (anon-scan is skipped).
run_audit() { run env -C "${REPO}" HOME="${BATS_TEST_TMPDIR}/home" PATH="${STUBS}:/usr/bin:/bin" "$@" bash .tooling/local-ci/audit.sh; }

@test "every dependency list git tracks is listed, at any depth, and what no scanner reads is said so" {
    run python3 "${REPO}/.tooling/local-ci/audit_targets.py" "${REPO}"
    [ "$status" -eq 0 ]
    grep -qxE "uv${TAB}\.${TAB}" <<< "$output"
    grep -qxE "pnpm${TAB}web${TAB}" <<< "$output"
    grep -qxE "pnpm${TAB}tools/deep/ui${TAB}" <<< "$output"
    grep -qxE "npm${TAB}legacy${TAB}" <<< "$output"
    grep -qxE "unscanned${TAB}pkg/extra${TAB}package.json with yarn.lock: no scanner" <<< "$output"
    grep -qxE "unscanned${TAB}pkg${TAB}pyproject.toml without uv.lock" <<< "$output"
    grep -qxE "unscanned${TAB}app${TAB}Package.resolved: no scanner for Swift packages" <<< "$output"
    if grep -q node_modules <<< "$output"; then false; fi
}

@test "a folder that is not a repository has no targets" {
    run python3 "${REPO}/.tooling/local-ci/audit_targets.py" "${BATS_TEST_TMPDIR}/home"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "the audit scans every listed folder, exits 1 on a red one and warns about what it did not check" {
    run_audit env
    [ "$status" -eq 1 ]
    grep -q '^uv-ran: .*/repo$' "${STUB_LOG}"
    grep -q '^pnpm-ran: .*/repo/web$' "${STUB_LOG}"
    grep -q '^pnpm-ran: .*/repo/tools/deep/ui$' "${STUB_LOG}"
    grep -q '^npm-ran: .*/repo/legacy$' "${STUB_LOG}"
    if grep -q 'pkg/extra\|node_modules' "${STUB_LOG}"; then false; fi
    [[ "$output" == *"app: not checked (Package.resolved: no scanner for Swift packages)"* ]]
    [[ "$output" == *"pkg/extra: not checked (package.json with yarn.lock: no scanner)"* ]]
    [[ "$output" == *"pip-audit (., uv): findings"* ]]
    [[ "$output" == *"pnpm audit (web): clean"* ]]
    [[ "$output" == *"anon-scan: skipped"* ]]
}

@test "a scanner that is not installed is skipped, not counted clean" {
    rm "${STUBS}/pnpm"
    run_audit env
    [[ "$output" == *"pnpm audit (web): skipped (pnpm not installed)"* ]]
}

@test "with AUDIT_REPORT_DIR each section leaves its status, kind and output" {
    mkdir -p "${BATS_TEST_TMPDIR}/report"
    run_audit env AUDIT_REPORT_DIR="${BATS_TEST_TMPDIR}/report"
    report="${BATS_TEST_TMPDIR}/report/report.tsv"
    grep -qE "${TAB}findings${TAB}pip-audit${TAB}pip-audit \(\., uv\)$" "${report}"
    grep -qE "${TAB}findings${TAB}pnpm-audit${TAB}pnpm audit \(tools/deep/ui\)$" "${report}"
    grep -qE "${TAB}clean${TAB}pnpm-audit${TAB}pnpm audit \(web\)$" "${report}"
    grep -qE "${TAB}skipped${TAB}anon-scan${TAB}anon-scan \(scanner not found" "${report}"
    grep -qE "${TAB}not-checked${TAB}unscanned${TAB}app \(Package.resolved: no scanner for Swift packages\)$" "${report}"
    section="$(awk -F'\t' '$4 ~ /pnpm audit \(tools\/deep\/ui\)/ {print $1}' "${report}")"
    grep -qx '3 vulnerabilities found' "${BATS_TEST_TMPDIR}/report/${section}"
}

@test "without AUDIT_REPORT_DIR the audit writes no report" {
    run_audit env
    [ ! -e "${REPO}/report.tsv" ]
    [ -z "$(find "${BATS_TEST_TMPDIR}" -name report.tsv)" ]
}
