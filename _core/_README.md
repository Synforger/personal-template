# `_core/` — 言語非依存の共通機構

派生プロジェクトで**言語を問わず全部入る**機構の置き場。 `task init` 実行時に中身が repo root に昇格し、 `_core/` 自体は削除される。

## ここに入っているもの

どの file が派生へ配られ続けるかの真値は `.tooling/template/paths.base.txt` (= 印の無い行は型が配り派生で書き換えない、 `?` は無ければ足す、 `!` は取り込みが写さない)。 `_core/` に file を足したら 1 行書く (型の `task ci` が見る)。

- **`Taskfile.yml`** — 派生の根の雛形 (= stack の stub と `ci:repo`、 `.tooling/Taskfile.yml` を取り込む)
- **`.tooling/Taskfile.yml`** — 共通の task (= ci / lint:template / template:sync / lint:test-contracts / docs:check / doctor / lint:versions / audit / clean / version:bump / release:cut 等)
- **`.tooling/template/`** — 型の取り込みとずれの検査 (= sync.py / check_drift.py / manifest.py / paths.base.txt)
- **`.tooling/local-ci/`** — docs-check / check_test_contracts / commit_gate_checks / doctor / lint-versions / clean / audit / publish-check / version-bump / release-cut / setup-lib
- **`.tooling/runners/`** — テスト 1 本の時間の上限つきの走らせ役 (= run_bats.py / run_scripts.py、 上限は引数)
- **`.tooling/github/`** — setup-branch-protection.sh / post-init-github-settings.sh
- **`.tooling/generate/`** — gen_third_party_notices.py (= `uv.lock` と `pnpm-lock.yaml` の在る folder は実行時の依存だけを数える (開発の依存と repo 自身の package は表に入れない。uv では `uv export` が lock から名指す package が表になり、lock が `pyproject.toml` より古いと止まる)。lock の道具が実行時の依存は無いと答えた repo では、表の代わりに `This project has no run-time dependencies.` の 1 行を書く (lock が無い・道具が数えられない・名指された依存が 1 つも入っていない時は、file に触らず exit 1)。道具が数えない同梱物の license の注記は、派生が足す `.tooling/repo/notice-notes.txt` に 1 行 `<package> | <注記>`。`THIRD_PARTY_NOTICES.md` に `<!-- generated:start -->` と `<!-- generated:end -->` の行が 1 組在れば表をその間にだけ書き、無ければ全体を書く)
- **`.tooling/repo/`** — 派生が書く宣言と値の雛形 (= versions.yaml / bump-targets.yaml / docs-check-ignore.txt / template-paths.txt / test-areas.txt / repo-choices.yaml)。`repo-choices.yaml` は `ci.yml` の gates が走る runner `ci_runner`・gates の数 `ci_shards`・push で選ぶ物 `ci_push_select` と、`task pr:create` の base `base_branch` を持つ (file か行が無ければ `ubuntu-latest`・1・`diff`・`develop`)。型の取り込み (`task template:sync`) が `ci.yml` の印の行へ値を書き込むので、値を変えたら取り込み直す
- **`.githooks/pre-commit`** — main/develop 直 commit guard + gitleaks secret scan + ずれの検査 + repo の hook
- **`.github/`** — ISSUE_TEMPLATE 3 種 + workflows (= ci.yml) + actions/setup (= repo の道具の準備)
- **`scripts/init.py`** — `task init` の本体 (= 派生を作る時だけ使う)
- **`docs/`** — 利用者/contributor 2 層構造 (= README + setup/ + troubleshooting/ + reference/ + internals/)
- **`CONTRIBUTING.md`** / **`SECURITY.md`** / **`ROADMAP.md`** / **`THIRD_PARTY_NOTICES.md`**
- **`personalize.py`** — パッケージ名 / GitHub URL 等の対話 rename
- **`setup-requirements.txt`** — personalize.py の依存 (click + rich)
- **`.gitignore`** — 共通 ignore
- **`.vscode/`** — editor 設定

## ここに置く判断

「派生 repo の言語が何であっても入る」 もののみ置く (= 言語固有物は派生側の責務)。

例:
- pre-commit hook → core (= 言語によらず必要)
- anon-scan → core (= 言語によらず必要)
- pyproject.toml → python stack 固有 (= Python でしか使わない)
- Cargo.toml → rust stack 固有 (= Rust でしか使わない)

**stack 対応は実在する repo が現れた時に足す** (= audit section / versions floor / clean layer の種類先回り追加禁止、 使う日が来たら git history から 1 commit で復活)
