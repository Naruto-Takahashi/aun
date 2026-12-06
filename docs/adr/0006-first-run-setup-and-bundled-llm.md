# ADR-0006: 初期セットアップを設定画面で行い、LLM は同梱の llama-server を試す

- 状態: Accepted（同梱の llama-server を既定にする。2026-12-06、Ollama との比較で精度が同じ、速さの差が約 6% と確かめた）
- 日付: 2026-12-06
- Issue: [#59](https://github.com/Naruto-Takahashi/aun/issues/59)

## 背景

声（VOICEVOX）と LLM（Ollama）を、利用者が自分で用意する必要があった。初めて使う人が迷わずに始められるよう、足りないものを aun の画面から用意できるようにする。

## 決定

1. **声**: 次の順で探す。見つからなければ、設定画面から取得する。
   1. 取得済み・同梱の VOICEVOX Core（`~/Library/Application Support/aun/voicevox_core` など）
   2. 入っている VOICEVOX アプリのエンジン（`/version` と `/speakers` で本物と確かめ、WhiteCUL を名前で探す）
   3. 公式のダウンローダー（版と sha256 を固定）で、C API・ONNX Runtime・辞書・WhiteCUL の声（`8.vvm`、約 190MB）を取得する。規約の文面をそのまま見せ、同意を得たときだけ進める。
2. **LLM**: 差し替えられる形（`LanguageModel`）にした。実装は 2 つ。
   - 同梱の llama-server（既定）。llama.cpp の版（b13019）とモデル（GGUF）を固定して取得し、aun が別プロセスとして起動・停止する。
   - Ollama（選べる）。見つけて、この Mac に合うモデルを提案し、進み具合つきで取得する。
3. 起動時に声か LLM が足りなければ、キャラを出さずにセットアップ画面を出す。用意できたら、起動し直す。
4. 取得は、ボタンを押したときだけ。外へ送るデータはなく、取得（ダウンロード）だけ。

## 理由

- llama.cpp は Ollama の中身と同じエンジンで、直接使っても応答性は変わらないと見込まれる。別プロセスにすれば、LLM が落ちてもキャラは落ちない。
- llama-server は JSON スキーマで出力を制約できる（予定の抜き出しに必要、[ADR-0005](0005-structured-output-resolve-in-code.md)）。
- 小さなモデル 1 つで、動作を確かめた（最初の文字まで 94ms、JSON はスキーマどおり）。

## 確かめたこと（追記）

- Mac mini で動いている VOICEVOX エンジン（0.26.2）に、ssh で転送してつなぎ、合成できた（WhiteCUL のスタイル ID 23〜26 を名前から引き、モーラの時刻も取れた。再生はしていない）。
- Mac mini は RAM 8GB、Ollama は入っていない、VOICEVOX のエンジンは動いている。
- Mac mini で、同梱の llama-server（4B）が起動し、最初の文字まで 0.22〜0.57 秒、メモリの空きは約 23%。吹き出しも出た。
- **Ollama と同梱の llama-server を、同じモデル（4B）・評価用 28 件で比べた**（`aun-bench backend-compare`、32GB の Mac、1 回ずつ）。精度は同じ（追加の発話 19/20、追加でない発話の見送り 8/8、間違えた 1 件も同じ）。所要時間の中央値は Ollama 1.84 秒、llama-server 1.95 秒で、差は約 6%。

## まだ確かめていないこと

- **RAM 8GB の Mac での動作**。モデルの目安（8GB 未満は 4B、それ以上は 8B）は、実測が 32GB の Mac のみ。
- **声の取得の通し（同意から、取得、起動し直しまで）**。ダウンローダーを動かして規約の問いに答える部分は、本物で確かめた（同意せずに止める形）。
- `--reasoning off`（Qwen3 の「考える」出力を止める指定）は、考える機能のない 4B Instruct でしか試していない。RAM 12GB 以上で使う 8B（考える機能がある）で効くかは未確認。
- 起動時に Ollama が動いていないとき、約 12 秒待ってからセットアップ画面を出す。待ちの長さは、実機で調整する。
- MLX は、出力を制約する機能がないと考えているが、確かめていない（採らない理由として、未検証）。
- llama-server の版（b13019）は、夜間ビルドの 1 つ。更新の方針は、別途決める。

## 影響

- 配布の形に近づく（Ollama を別に入れなくてよい道ができる）。
- 取得するファイルが増える（llama-server 約 17MB、モデル 2.5〜5GB）。置き場は `~/Library/Application Support/aun/`。
- 声の取得では、利用者が規約に同意する。クレジット「VOICEVOX:WhiteCUL」の表記が要る（[ADR-0004](0004-tts-voicevox-core.md)）。
