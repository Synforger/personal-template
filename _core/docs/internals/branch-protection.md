# ブランチ保護ルール設定ガイド

## 概要

`.tooling/github/setup-branch-protection.sh` が GitHub の ruleset で掛ける保護の中身と、実行と確認の手順。中身の真値は script で、本書はその写し。

## 実行方法

前提:

- GitHub CLI (`gh`) が認証済みで、`jq` が入っていること
- 対象リポジトリの管理者権限があること

```bash
# リポジトリのルートで実行 (対象は gh が今の folder から決める)
task setup:branch-protection

# 別のリポジトリを指定する
GITHUB_OWNER="your-org" GITHUB_REPO="your-repo" bash .tooling/github/setup-branch-protection.sh
```

`task init:github` も、他の GitHub の設定と合わせてこの script を実行する。同じ名前の ruleset が在れば上書きし、無ければ作る。

## 設定される保護ルール

| ruleset の名前 | 対象の branch |
|---|---|
| `Protect main` | `main` (develop からの release の PR を受ける。ruleset の条件の値は refs/heads/main) |
| `Protect develop` | `develop` (feature の branch の PR を受ける。ruleset の条件の値は refs/heads/develop) |

2 本の中身は同じで、enforcement は `active`。

| 規則 | 中身 |
|---|---|
| 削除 (`deletion`) | 禁止 |
| force push (`non_fast_forward`) | 禁止 |
| PR (`pull_request`) | 必須。必要な承認は 0 件 (自分で merge できる) |
| 承認まわりの追加の条件 | 無し (push で承認を取り消す・code owner のレビュー・最後の push の承認・会話の解決は、どれも求めない) |
| 必須の status check | 無し。品質の gate は手元 (`task ci` と commit の hook) で、CI は merge の条件にしない |
| 例外 (bypass) | リポジトリの管理者は、PR を通す時だけ規則を越えられる。直接の push と削除は管理者もできない |

## 確認

GitHub の **Settings** → **Rules** → **Rulesets** (`https://github.com/<owner>/<repo>/rules`) で、上の 2 本が在ることを見る。

端末で見る場合:

```bash
gh api "repos/<owner>/<repo>/rulesets" --jq '.[] | [.id, .name, .enforcement] | @tsv'
gh api "repos/<owner>/<repo>/rulesets/<id>"
```

動きを試す時は、本番ではなく試し用のリポジトリで行う: `main` と `develop` への直接の push が断られ、feature の branch からの PR は承認なしで merge できる。

## トラブルシューティング

- **権限の error**: リポジトリの管理者権限を確認する
- **GitHub CLI の認証の error**: `gh auth status` で確認する
- **`Failed to configure ruleset`**: 次の行の `Error details` に GitHub API の返事が出る

## 関連リンク

- [GitHub Rulesets の REST API](https://docs.github.com/en/rest/repos/rules)
- [GitHub CLI Documentation](https://cli.github.com/manual/)
