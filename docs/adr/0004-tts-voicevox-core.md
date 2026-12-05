# ADR-0004: 音声合成に VOICEVOX Core（WhiteCUL）を使う

- 状態: Accepted
- 日付: 2026-12-05

## 背景

TTS の最初の音が出るまでの時間が、TTFA（目標 600ms）の大半を占める。候補は VOICEVOX Core と AVSpeechSynthesizer（[設計書](../design.md)第 7 節）。

## 決定

VOICEVOX Core を使い、声は WhiteCUL とする。1 チャンク目は 10 文字前後で切って合成する。

## 理由

[計測](../bench/2026-12-05-baseline.md)（M6、CPU）の結果:

- VOICEVOX Core は 5 文字で約 150ms、12 文字で約 280ms。AVSpeechSynthesizer は 5 文字でも約 420ms。
- キャラの声として使える（AVSpeechSynthesizer の標準の声は使えない）。
- 音声クエリからモーラが取れ、口パクに使える。
- WhiteCUL は 4 スタイル（ノーマル、たのしい、かなしい、びえーん）があり、表情と合わせられる。

## 影響

- モデルとランタイムで 1.8GB 程度のファイルが要る。Git には入れない（[ADR-0003](0003-assets-not-in-repo.md)）。
- 音声のクレジット「VOICEVOX:WhiteCUL」が必要。VOICEVOX の利用規約に同意して導入する。
- 組み込みの方法（C API を Swift から呼ぶか、別プロセスか）は、別途決める。
- ストリーミング合成と、スレッド数による速さの調整は、未試験。
- 計測は Python のバインディングで行った（[ADR-0001](0001-mac-native-swift.md) は計測も Swift とする）。Swift から C API を呼んだ場合の時間は未計測で、組み込みの前に測り直す。
  - 追記（2026-12-06）: Swift から C API を直接呼んで測り直した。合成時間は Python 経由と同じ。結果は [docs/bench](../bench/2026-12-06-tts-native.md)。

### ライセンスの確認（[ADR-0002](0002-reuse-existing-tools.md)）

導入したファイルの規約を読んだ結果（2026-12-05）。

| 対象 | 条件 |
|---|---|
| VOICEVOX Core の C API（`libvoicevox_core`） | MIT。MIT の aun と両立する |
| VOICEVOX ONNX Runtime | 商用・非商用とも可。**アプリへの組み込みと再配布が可**。クレジット（VOICEVOX を使ったと分かる表記）が必要。リバースエンジニアリングは禁止 |
| VOICEVOX 音声モデル | 同上（組み込み・再配布が可）。WhiteCUL は「VOICEVOX:WhiteCUL」の表記で商用・非商用とも可 |
| Open JTalk 辞書（naist-jdic） | BSD 系（著作権表示の保持が必要） |

- 再配布が可のため、`aun.app` に同梱する選択肢は残る。ただし、同梱するなら、規約（上記の許諾内容 3・4）を利用者に守らせる義務があり、規約と各ライセンスの同梱が要る。
- 同梱しない場合は、利用者が公式のダウンローダーで取得し、規約に同意する手順になる。どちらにするかは、配布の方法を決めるときに判断する。
- 音声を含む商品として有償で頒布する場合は、ZAN-SHIN のライセンス契約（区分 C）が別に要る（[README](../../README.md)のクレジット節を参照）。
- Ollama を LLM に採る場合は、アプリ内で完結する前提の ADR-0001 の理由と、別プロセスになることの整理を、その ADR で行う。
