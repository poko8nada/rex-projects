# TODO：マージ済み Worktree の削除

[実装計画](./remove-worktree-plan.md)に沿って、Rex のコマンドパレットに **Remove Worktree…** を追加します。削除対象は選択した Worktree のみで、ブランチとプロジェクトの登録は残します。

## 実装後の構成

```text
rex-projects/
├── projects.lua                   # 既存・変更：HEAD とロック状態の取得
├── remove_worktree.lua            # 新規：削除アクションと判定処理
├── test/
│   ├── run.lua                    # 既存・変更なし
│   ├── host.lua                   # 既存・変更なし
│   ├── remove_worktree.lua        # 新規：削除条件と操作のテスト
│   └── remove_worktree_host.lua   # 新規：Rex 内蔵 Lua での動作確認
├── README.md                      # 既存・変更：導入方法と削除条件
├── remove-worktree-plan.md        # 設計と判断基準
└── TODO.md                        # 作業と検証の進捗
```

Rex に配置するのは `projects.lua` と `remove_worktree.lua` の2ファイルです。既存の設定はそのままに、削除機能を使う場合だけ `init.lua` に2行目を追加します。

```lua
require("projects")
require("remove_worktree")
```

## 1. 既存コードとの接続

- [x] `projects.lua` の `worktrees()` に `head` と `locked` を追加し、既存の戻り値は維持する。
- [x] `remove_worktree.lua` を作り、`projects._internal` から使う関数を冒頭にまとめる。
- [x] 必要な関数や Rex の UI が利用できない場合も、既存機能の読み込みを妨げないようにする。

## 2. 選択と削除判定

- [ ] `Remove Worktree…` を登録する。既定のキーは割り当てず、別ホストからの実行は拒否する。
- [ ] プロジェクトと Worktree の選択画面を作る。プロジェクト追加用の行とメインの Worktree は除く。
- [ ] 選択した対象だけを検査し、メイン、ロック中、フォルダ消失、detached HEAD、未コミットの変更、未追跡ファイルを検出したら拒否する。
- [ ] Git の履歴でデフォルトブランチへのマージを確認する。確認できたら GitHub には問い合わせない。
- [ ] Git でマージを確認できなければ、マージ済み PR の作成元、ブランチ名、HEAD を照合する。
- [ ] どちらでもマージを確認できない場合は、理由を表示して終了する。

## 3. 確認と削除

- [ ] 確認画面にブランチ名、パス、マージ先または PR、ブランチが残ることを表示する。
- [ ] 使用中のセッションやプロセスを自動確認しないことを伝え、作業の保存とプロセスの終了を促す。`.gitignore` で除外された `.env` なども削除され得るため、必要なファイルの退避を案内する。
- [ ] 確認後に一覧を取得し直し、パス・ブランチ・HEAD の一致と削除条件を再確認する。
- [ ] `git worktree remove` を強制オプションなしで実行し、失敗時は理由を表示する。
- [ ] 成功時のみ、`last[project]` が削除対象を指していればその記録を消す。

## 4. テスト

- [ ] `test/remove_worktree.lua` に一時 Git リポジトリを用意し、Rex と GitHub の応答を再現する。
- [ ] Git でマージ済みの場合と、マージ済み PR が一致する場合の両方で削除できることを確認する。
- [ ] 未マージ、マージ後の追加コミット、第三者の同名 PR では削除できないことを確認する。
- [ ] 保護対象と判定不能の各ケースで削除されないことを確認する。
- [ ] キャンセル、確認中の状態変化、削除失敗で選択記録が変わらないことを確認する。
- [ ] 成功後にブランチとプロジェクト登録が残り、対象を指す選択記録だけが消えることを確認する。
- [ ] `test/remove_worktree_host.lua` で Rex 内蔵 Lua からの読み込みと、一時リポジトリでの Git 操作を検証する。

## 5. 導入案内と最終確認

- [ ] `README.md` に配置方法、任意の読み込み設定、削除条件、GitHub CLI が必要になる条件、使用状況を自動確認しないこと、除外ファイルの削除リスクを記載する。
- [ ] 既存テスト：`luajit test/run.lua`
- [ ] 独自テスト：`luajit test/remove_worktree.lua`
- [ ] 既存の Rex 環境テスト：`rex do test/host.lua`
- [ ] 独自の Rex 環境テスト：`rex do test/remove_worktree_host.lua`
- [ ] Rex 上で、独自モジュールを読み込まなくても従来のセッション作成が使えることを確認する。
- [ ] 独自モジュールを読み込み、一時リポジトリで使用状況と除外ファイルに関する注意表示、キャンセル、削除完了までの画面を確認する。
