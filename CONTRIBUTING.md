# Contributing

aun の開発の進め方です。個人で進めるプロジェクトなので、必要最小限にしています。
外部からの Issue・PR も歓迎ですが、方針（[設計書](docs/design.md)、[ADR](docs/adr/)）に合わない提案は、お断りすることがあります。

## 流れ

1. [Issue](#issue) を立てる。
2. Issue ごとに [branch](#branch) を切って実装する。
3. 検査を通して、[Pull Request](#pull-request) を出す。
4. 確認して squash merge する。

`main` へは直接 push しない。

## Issue

- 「実行する作業」で、完了条件があり、閉じられるものだけにする。相談や未決の論点は、[Discussions](https://github.com/Naruto-Takahashi/aun/discussions) に置く。
- タイトルは、接頭辞を付けずに「何をするか」を一文で書く。
- 本文には、**何をするか**と**完了条件**（チェックリスト）を書く。
- ラベルは `type:` を 1 つ付ける。

  | ラベル | 意味 |
  | --- | --- |
  | `type:feature` | 機能の追加 |
  | `type:bug` | 不具合の修正 |
  | `type:docs` | 文書だけの変更 |
  | `type:chore` | 上のどれでもない雑務 |
  | `type:research` | 調査・計測（`aun-bench` など） |

## Branch

`<type>/<Issue 番号>-<短い名前>`。type はコミットの type に合わせ、`feat` は `feature` と書く。名前は小文字の英数字とハイフンにする。

例: `feature/12-ptt-input`、`research/5-compare-stt`、`docs/3-readme-credits`

誤字の修正など、ごく小さな変更は Issue なしで出してよい。

## コミットメッセージ

`type(scope): 説明` の形式にする。type は `feat` / `fix` / `docs` / `refactor` / `test` / `ci` / `chore` / `revert`。

- 日本語で書く。「何が変わるか」を要約に、「なぜ」を本文に書く。
- gitmoji は hook が自動で付けるので、手で付けない。
- 設計判断に紐づくときは、本文に `ADR-NNNN` を入れる。
- Issue への参照は、本文の末尾に `Refs #番号` と書く。

## Pull Request

- タイトルはコミットと同じ形式にする。squash merge で、そのまま `main` のコミットになる。
- 本文に、何を・なぜ変えたかと、確認した方法を書く。
- Issue の完了条件をすべて満たすときだけ、本文の末尾に `Closes #番号` と 1 行書く。一部だけのときは `Refs #番号` にする。
- 検査が通ってから merge する。検査は `swift build && swift test`（Swift Testing）。Xcode 本体がない環境（Command Line Tools のみ）では、`swift test` が間欠的に「TestingMacros の plugin が見つからない」で失敗することがある（コードに変更がなくても起きる）。その場合は、成功するまで再実行する。確認するときは、出力を絞らず、**終了コード**で成否を見る。

## 文書

- リポジトリに入れるのは、確定した文書（設計書、ADR、README）だけ。引き継ぎメモ、試作の報告、計測の途中経過は、Issue・PR のコメントに書く。
- 重要な設計判断は ADR にする（[docs/adr/](docs/adr/)）。番号は連番で、状態は `Proposed` / `Accepted` / `Superseded` のどれかにする。決めた ADR は書き換えず、変えるときは新しい ADR で置き換える。
- 設計書で「保留」としている項目は、`aun-bench` の計測結果を見て確定し、ADR に残す。
- 計測の集計結果は `docs/` に置く。生データ（`bench-results/`）は Git に入れない。

## やってはいけないこと

- キャラの立ち絵、音声モデルなどの素材（`assets/`、`models/`）を Git に入れる（[ADR-0003](docs/adr/0003-assets-not-in-repo.md)）。
- API キーなどの秘密情報を Git に入れる（`.env` で管理する）。
- 確認なしに `main` へ push する。
- ライセンスが MIT と両立しない依存を、確認なしに追加する（[ADR-0002](docs/adr/0002-reuse-existing-tools.md)）。
