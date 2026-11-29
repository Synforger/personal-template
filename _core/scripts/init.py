#!/usr/bin/env python3
"""Initialise a repo derived from personal-template.

Promotes `_core/` to the repo root, resets the project version, removes
template-only scaffolding, and writes the template lock (what `task
lint:template` and `task template:sync` compare with). The template ships no
language scaffolding — after init, fill in the stack stubs in Taskfile.yml
with your project's real commands.

Usage:
    task init
    # or directly:
    python3 _core/scripts/init.py
"""

from __future__ import annotations

import re
import shutil
import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent.parent
CORE = REPO_ROOT / "_core"
# Where this script lands once _core/ is promoted (= the placeholders it fills are named in it, so it is not filled)
PROMOTED_SELF = REPO_ROOT / Path(__file__).resolve().relative_to(CORE)


def fail(msg: str) -> None:
    print(f"error: {msg}", file=sys.stderr)
    sys.exit(1)


def confirm_layout() -> None:
    if not CORE.is_dir():
        fail(f"_core/ not found at {CORE} (= already initialised?)")
    if REPO_ROOT / ".git" not in [p for p in REPO_ROOT.iterdir()]:
        # Not fatal — a worktree or submodule layout keeps .git elsewhere.
        pass


# Paths in _core/ that are expected to overwrite their template-state
# counterparts at the repo root even when the two differ. The root copies
# are template-only scaffolding (= "use this template" intro README, the
# init-only Taskfile, the template repo's own ignore list, and its own
# self-hosted machinery);
# the _core/ versions are the derived-repo ones and must win.
ALLOW_ROOT_OVERWRITE = {
    "README.md",
    "Taskfile.yml",
    "THIRD_PARTY_NOTICES.md",
    ".gitignore",
    ".github",
    ".tooling",
}


def _identical(a: Path, b: Path) -> bool:
    """Byte-identical file, or recursively identical directory tree."""
    if a.is_file() and b.is_file():
        return a.read_bytes() == b.read_bytes()
    if a.is_dir() and b.is_dir():
        names_a = sorted(p.name for p in a.iterdir())
        names_b = sorted(p.name for p in b.iterdir())
        if names_a != names_b:
            return False
        return all(_identical(a / n, b / n) for n in names_a)
    return False


def _remove(path: Path) -> None:
    if path.is_dir() and not path.is_symlink():
        shutil.rmtree(path)
    else:
        path.unlink()


def promote_core() -> None:
    for path in sorted(CORE.iterdir()):
        if path.name == "_README.md":
            # Template-internal doc explaining what `_core/` is. Not part of
            # the derived repo.
            path.unlink()
            continue
        dst = REPO_ROOT / path.name
        if dst.exists():
            # The template repo self-hosts its own machinery, so a fresh
            # copy (GitHub template or local clone) carries root duplicates
            # of _core/ content. Identical copies are template residue and
            # are always safe to replace; divergent ones must be explicitly
            # allowlisted, everything else is treated as user data.
            if _identical(path, dst) or path.name in ALLOW_ROOT_OVERWRITE:
                _remove(dst)
            else:
                fail(f"refusing to overwrite existing {dst.name} at repo root")
        shutil.move(str(path), str(dst))
    CORE.rmdir()
    print(f"  promoted _core/ → repo root ({sum(1 for _ in REPO_ROOT.iterdir())} entries)")


def reset_project_version() -> None:
    """Reset current_version in bump-targets.yaml to 0.0.0 for the new project."""
    bt = REPO_ROOT / ".tooling" / "repo" / "bump-targets.yaml"
    if not bt.exists():
        return
    text = bt.read_text()
    text = re.sub(
        r"^current_version:.*$",
        "current_version: 0.0.0",
        text,
        count=1,
        flags=re.MULTILINE,
    )
    bt.write_text(text)
    print("  reset current_version to 0.0.0")


# The template's own files at a path `_core/` also fills: removed before the promotion.
ROOT_ONLY = [
    "docs/internals/verification.md",
]


def remove_root_only_files() -> None:
    for rel in ROOT_ONLY:
        p = REPO_ROOT / rel
        if not p.exists():
            continue
        p.unlink()
        folder = p.parent
        while folder != REPO_ROOT and not any(folder.iterdir()):
            folder.rmdir()
            folder = folder.parent


# Template-state files _core/ does not ship and a derived repo must not
# inherit: the template's own bats suite, its contract table and its Japanese
# intro README.
TEMPLATE_ONLY = [
    "docs/internals/template-usage.md",
    "README.ja.md",
    "tests/branch-guard.bats",
    "tests/check-drift.bats",
    "tests/check-test-contracts.bats",
    "tests/clean.bats",
    "tests/contracts.txt",
    "tests/docs-check.bats",
    "tests/init.bats",
    "tests/notices.bats",
    "tests/template-sync.bats",
    "tests/version-bump.bats",
    "tests/helpers.bash",
]


def cleanup_template_only_files() -> None:
    for rel in TEMPLATE_ONLY:
        p = REPO_ROOT / rel
        if p.exists():
            p.unlink()
            print(f"  removed template-only file {rel}")
    tests_dir = REPO_ROOT / "tests"
    if tests_dir.is_dir() and not any(tests_dir.iterdir()):
        tests_dir.rmdir()
        print("  removed empty tests/ (template suite only)")


# Placeholders the repository's own origin decides. {{repo_description}} and {{threat_model}}
# are prose a person writes, so they are left for the maintainer.
TEXT_SUFFIXES = {".md", ".yml", ".yaml", ".toml", ".txt", ".json", ".py"}


def origin_slug() -> tuple[str, str] | None:
    """(owner, repo) from the origin URL (https or ssh form), or None without one."""
    r = subprocess.run(["git", "-C", str(REPO_ROOT), "remote", "get-url", "origin"],
                       capture_output=True, text=True)
    m = re.search(r"[/:]([^/:]+)/([^/]+?)(?:\.git)?/?$", r.stdout.strip()) if r.returncode == 0 else None
    return (m.group(1), m.group(2)) if m else None


def fill_repo_placeholders() -> None:
    slug = origin_slug()
    if slug is None:
        print("  no origin remote: fill {{repo_full_name}} / {{repo_name}} / {{maintainer_handle}} by hand")
        return
    owner, repo = slug
    values = {"{{repo_full_name}}": f"{owner}/{repo}", "{{repo_name}}": repo, "{{maintainer_handle}}": owner}
    for path in REPO_ROOT.rglob("*"):
        if ".git" in path.parts or not path.is_file() or path.suffix not in TEXT_SUFFIXES:
            continue
        if path == PROMOTED_SELF:
            continue
        try:
            text = path.read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            continue
        new = text
        for key, value in values.items():
            new = new.replace(key, value)
        if new != text:
            path.write_text(new, encoding="utf-8")
            print(f"  filled {path.relative_to(REPO_ROOT)}")
    left = sorted({m for p in REPO_ROOT.rglob("*.md") if ".git" not in p.parts
                   for m in re.findall(r"\{\{[a-z_]+\}\}", p.read_text(encoding="utf-8", errors="replace"))})
    if left:
        print(f"  left for you to write: {' '.join(left)}")


def write_template_lock() -> None:
    """Record the shipped files as the template's version, for the drift check and the next sync."""
    sys.dont_write_bytecode = True
    sys.path.insert(0, str(REPO_ROOT / ".tooling" / "template"))
    import manifest  # the template's own reader of its declarations, in its promoted place

    path_list = manifest.parse_path_list((REPO_ROOT / manifest.PATH_LIST).read_text(encoding="utf-8"))
    entries = manifest.work_tree_entries(REPO_ROOT, list(path_list.shipped))
    absent = sorted(set(path_list.shipped) - set(entries))
    if absent:
        fail(f"the template lists files it does not have: {', '.join(absent)}")
    lock = manifest.format_lock(manifest.Lock(None, entries))
    (REPO_ROOT / manifest.LOCK).write_text(lock, encoding="utf-8")
    print(f"  wrote {manifest.LOCK} ({len(entries)} files)")


def main() -> int:
    confirm_layout()
    remove_root_only_files()

    print("==> Promoting _core/ contents to repo root")
    promote_core()

    print("==> Resetting project version")
    reset_project_version()

    print("==> Removing template-only files")
    cleanup_template_only_files()

    print("==> Filling the repository's name from its origin")
    fill_repo_placeholders()

    print("==> Recording the template files")
    write_template_lock()

    print()
    print("==> Template promoted. Next steps:")
    print("    1. A Python package: pip install -r setup-requirements.txt && python3 personalize.py")
    print("    2. Fill in the stack stubs in Taskfile.yml (setup / lint / test / build / run);")
    print("       ci:repo is your part of task ci")
    print("    3. CI installs nothing by itself: add your tools and dependencies to")
    print("       .github/actions/setup/action.yml")
    print("    4. Add your version files to .tooling/repo/bump-targets.yaml targets")
    print("    5. task doctor        (= toolchain preflight)")
    print("    6. task init:github   (= optional: apply post-template GitHub settings)")
    print("    Commit .tooling/repo/template-lock.txt with the rest")
    return 0


if __name__ == "__main__":
    sys.exit(main())
