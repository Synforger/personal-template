# personal-template の使い方 (= 派生者向け、 init 後に削除される)

このファイルは `task init` 実行時に自動削除される。 派生 repo 作成直後の人が読む想定で書く。

## 派生フロー (= 4 step)

```bash
# 1. このテンプレを「Use this template」 で新 repo 作成 → clone
gh repo create synforger/<new-project> --template synforger/personal-template --clone

# 2. テンプレ構造を root に展開 (= _core を昇格、 template 残骸を削除)
cd <new-project>
task init

# 2a. (推奨) toolchain 診断 = `task doctor` で MISSING / TOO OLD / OK を確認
task doctor

# 3. パッケージ名 / GitHub URL / Python バージョン等を対話設定
pip install -r setup-requirements.txt
python personalize.py

# 4. 開発依存 install + git hooks 配備
task setup
```

## 構造 (= 派生 repo に残る分のみ)

```
<new-project>/
├── Taskfile.yml                 # repo の物: stack の stub と ci:repo (.tooling/Taskfile.yml を取り込む)
├── .githooks/pre-commit         # 型の hook (repo の段は .githooks/pre-commit.repo)
├── .github/
│   ├── ISSUE_TEMPLATE/
│   ├── actions/setup/           # repo の道具の準備 (ci.yml が呼ぶ)
│   └── workflows/               # ci.yml (型が配る)
├── .tooling/
│   ├── Taskfile.yml             # 共通の task (型が配る)
│   ├── template/                # 取り込みとずれの検査
│   ├── local-ci/ runners/ github/ generate/
│   └── repo/                    # repo の宣言と値 + template-lock.txt
├── docs/                        # 利用者/contributor 2 層構造
└── scripts/init.py              # task init の本体 (残っても使わない)
```

## 言語選択 (= 現状)

`task init` は `_core/` の昇格 + version reset + template 残骸掃除 + 型の記録 (`.tooling/repo/template-lock.txt`) を行う。 言語 scaffolding は同梱しないので、 昇格後に Taskfile の stack stub を埋める。

## 型の取り込み

型の file (= `.tooling/template/paths.base.txt` の印の無い行) は派生で書き換えない。 手の書き換えは commit の hook と `task ci` が赤にする。

```bash
# 派生の repo で、branch の上で
task template:sync
# 手元の型の clone を使う時
TEMPLATE_PATH=<型の clone> task template:sync
```

型から受け取らない file は `.tooling/repo/template-paths.txt` に `!<path>  # <理由>` で書く。

まだ取り込みの口を持たない repo の初回は、型の clone から直に打つ:

```bash
python3 <型の clone>/_core/.tooling/template/sync.py --into <repo>
```

型の file と違う中身を持っていると名指して止まる。 repo の段は repo の口 (`Taskfile.yml` の `ci:repo`・`.githooks/pre-commit.repo`・`.tooling/repo/`・`.github/actions/setup/action.yml`) へ移してから取り込む。

## GitHub settings 1 発復元

`task init:github` で template 化で引き継がれない GitHub settings (= secret scanning / PVR / merge config / branch protection) を gh CLI 経由で自動適用。 残 manual TODO (= Non-provider patterns / CodeQL UI) は script 末尾で URL 付き表示。
