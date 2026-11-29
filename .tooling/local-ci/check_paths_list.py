"""Check the template's own tree against its list of shipped paths. Run by `task ci` at the template's root.

Findings (exit 1):
  - a file of `_core/` that is on no line of `_core/.tooling/template/paths.base.txt`, or a line naming a file
    `_core/` does not have, or a line of another shape
  - a shipped file that holds a placeholder `task init` fills (the filled copy would differ from the template)
  - a file the template's root keeps at a path of `_core/` that differs from `_core/`'s, unless the root's is
    meant to be its own (`ROOT_OWN`)

Usage:
  python3 .tooling/local-ci/check_paths_list.py [--root <template>]
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

sys.dont_write_bytecode = True

CORE = "_core"
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / CORE / ".tooling" / "template"))
import manifest  # noqa: E402  (the shipped reader of the list)

# The root's files that are the template's own and differ from what a derived repository gets.
ROOT_OWN = frozenset({
    ".github/actions/setup/action.yml",
    ".github/workflows/ci.yml",
    ".gitignore",
    "README.md",
    "THIRD_PARTY_NOTICES.md",
    "Taskfile.yml",
    "docs/internals/verification.md",
})
ROOT_OWN_FOLDER = ".tooling/repo/"
# The placeholders `_core/scripts/init.py` fills from the new repository's origin.
PLACEHOLDER = re.compile(r"\{\{(?:repo_full_name|repo_name|maintainer_handle)\}\}")


def core_files(root: Path) -> list[str]:
    """The files git would carry under `_core/`, written from `_core/`."""
    listed = manifest.git(root / CORE, "ls-files", "-co", "--exclude-standard", "-z")
    return sorted(path for path in listed.split("\0") if path and (root / CORE / path).is_file())


def check(root: Path) -> list[str]:
    """Every way the template's tree and its list disagree."""
    list_file = root / CORE / manifest.PATH_LIST
    try:
        path_list = manifest.parse_path_list(list_file.read_text(encoding="utf-8"), f"{CORE}/{manifest.PATH_LIST}")
    except manifest.DeclarationError as error:
        return error.problems
    listed = {*path_list.shipped, *path_list.excluded, *path_list.add_if_missing}
    present = core_files(root)
    findings = [f"{CORE}/{path}: on no line of {manifest.PATH_LIST}" for path in present if path not in listed]
    findings += [f"{manifest.PATH_LIST}: lists a file {CORE}/ does not have: {path}"
                 for path in sorted(listed - set(present))]
    for path in path_list.shipped:
        source = root / CORE / path
        if source.is_file() and PLACEHOLDER.search(source.read_text(encoding="utf-8", errors="replace")):
            findings.append(f"{CORE}/{path}: a shipped file holds a placeholder that `task init` fills")
    twins = [path for path in present
             if path not in ROOT_OWN and not path.startswith(ROOT_OWN_FOLDER) and (root / path).is_file()]
    here = manifest.work_tree_entries(root, twins)
    there = manifest.work_tree_entries(root / CORE, twins)
    findings += [f"{path}: differs from {CORE}/{path}" for path in twins if here[path] != there[path]]
    return findings


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    findings = check(parser.parse_args(argv).root.resolve())
    if findings:
        for finding in findings:
            print(finding, file=sys.stderr)
        print(f"paths-list: {len(findings)} finding(s)", file=sys.stderr)
        return 1
    print("paths-list: clean")
    return 0


if __name__ == "__main__":
    sys.exit(main())
