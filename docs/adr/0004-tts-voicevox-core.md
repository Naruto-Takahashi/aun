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
