# personal-template

> 🇯🇵 日本語版: [README.ja.md](README.ja.md)

A **language-neutral quality template** for public personal
repositories. `task init` promotes `_core/` (the quality machinery
shared by every derived project) to the repo root and your project
starts with the full toolchain below already wired.

Living example of a derived repository:
[claude-code-statusline](https://github.com/Synforger/claude-code-statusline).

## What you get

| category | contents |
|---|---|
| **Local-first CI** | `task lint` / `task test:unit` / `task docs:check` run every quality gate on your machine — zero GitHub Actions billing |
| **Anonymity guard** | [guard-dispatcher](https://github.com/Synforger/guard-dispatcher) (machine-wide hooks gate) machine-checks commits / pushes / PRs for identity leaks; this template ships only the repo-specific hook (branch guard + gitleaks) |
| **Secret guard** | gitleaks in the pre-commit hook catches API keys, passwords, private keys before they leave the working tree |
| **Docs freshness guard** | verifies that paths, `task` names, tree diagrams, and conflict markers inside your markdown match reality (4 axes) |
| **Template sync** | `task template:sync` takes the template's latest files; the commit hook and `task ci` refuse a hand edit of one (`task lint:template`) |
| **Test contract tables** | `task lint:test-contracts` ties every test file to a promise in a table the repository declares |
| **Toolchain single-source** | `.tooling/repo/versions.yaml` holds the host floor; `task doctor` diagnoses MISSING / TOO OLD / OK, `task lint:versions` catches downstream config drift |
| **Aggregate security audit** | `task audit` runs anon-scan + gitleaks full history + the Python and Node dependency audits (uv / pip, pnpm / npm, chosen by the lock files) in one pass, skipping absent tools |
| **Stack-aware clean** | `task clean` removes build artefacts + caches for whichever stacks are present |
| **Release driver** | `task release:cut LEVEL=patch\|minor\|major` bumps, commits, tags, and pushes in one command; `DRY_RUN=1` previews |
| **Public-OSS essentials** | `SECURITY.md` / `ROADMAP.md` / `THIRD_PARTY_NOTICES.md` templates included; the latter regenerates via `task gen-notices` |
| **Branch protection** | one command applies protection to `main` and `develop` via the gh CLI |
| **Interactive personalization** | replaces package name / GitHub URL / version placeholders interactively |

## Usage (4 steps)

```bash
# 1. Create a new repo from this template, then clone it
gh repo create <owner>/<new-project> --template Synforger/personal-template --clone

# 2. Promote the template structure to the repo root
cd <new-project>
task init

# 3. Set package name / GitHub URL / version interactively
pip install -r setup-requirements.txt
python personalize.py

# 4. Install dev dependencies + arm the git hooks
task setup
```

See
[`_core/docs/internals/template-usage.md`](_core/docs/internals/template-usage.md)
for the post-init structure and workflow (the file is removed by
`task init`).

## No language scaffolding

This template ships quality machinery only. The stack verbs —
`task setup / lint / test:unit / test:integration / build / run` —
are stubs you fill in with your project's real commands after
deriving. The contract is that every derived repo answers to the same
verbs; the implementation is yours.

## What stays the template's, and what is yours

The files listed without a mark in
[`_core/.tooling/template/paths.base.txt`](_core/.tooling/template/paths.base.txt)
stay the template's: a derived repository does not edit them, and takes
their updates with `task template:sync`. Everything else is the
repository's. Its own steps go into four places: `ci:repo` in
`Taskfile.yml`, `.githooks/pre-commit.repo`, `.tooling/repo/` and
`.github/actions/setup/action.yml`. To keep a template file as your own,
name it with a reason in `.tooling/repo/template-paths.txt`.

A repository made before the sync existed takes it for the first time
from a clone of the template:

```sh
python3 <clone>/_core/.tooling/template/sync.py --into <repository>
```

## Why local-first (and where CI fits)

Every gate runs offline on the maintainer's machine — no runner
minutes, works in forks, and survives any CI pricing change. On public
repositories a thin `ci.yml` re-runs the exact same `task ci` on pull
requests as a status-check mirror (free on public repos, and it
refuses to run on private ones). The checks themselves are never
implemented in workflow files.

## Language policy

- `README.md` is English; `README.ja.md` is Japanese. Both link to
  each other at the top.
- User-facing output (`--help`, error messages, CI output) is
  English.
- Code comments and internal design notes may be Japanese.

## Structure (template state)

```
personal-template/
├── README.md / README.ja.md     # this file + Japanese counterpart
├── Taskfile.yml                 # init / ci / test:template (overwritten by _core/Taskfile.yml on init)
├── _core/                       # language-neutral machinery, promoted to root on init
│   ├── Taskfile.yml             # the derived repo's Taskfile: stubs + ci:repo
│   ├── .githooks/pre-commit     # branch guard + gitleaks + template drift + the light first steps of `task ci`
│   │                            #   (test contracts, docs check, versions) + the repo's own hook (the
│   │                            #   anon baseline runs in guard-dispatcher, AND-composed)
│   ├── .github/                 # ISSUE_TEMPLATE/ + workflows/ci.yml + actions/setup/
│   ├── .tooling/                # Taskfile.yml (common tasks) / template / local-ci / runners /
│   │                            #   github / generate / repo (the repo's declarations)
│   ├── docs/                    # two-tier user/contributor docs placeholder
│   ├── scripts/init.py          # `task init`
│   ├── personalize.py
│   └── setup-requirements.txt
```

## Design principles

- **Structural symmetry** — every derived repo answers to the same
  task verbs and file layout
- **Minimal adoption cost** — adopting a stack means filling in the
  Taskfile stubs plus one line in versions.yaml
- **One copy of the machinery** — shared files are changed here and
  synced, never edited in a derived repository
- **Language-neutral core** — docs-check, hooks, GitHub workflow,
  branch protection are all shared via `_core/`

## Tests

The template's own machinery is covered by a bats suite:

```sh
brew install bats-core   # once
task ci                  # the shipped list, docs check, contract table and bats suite
task test:template       # the bats suite alone
```

Fixtures build throwaway repos under the test tmpdir — nothing in the
checkout is mutated.

## License

Apache-2.0 ([`LICENSE`](LICENSE))
