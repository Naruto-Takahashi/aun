# 計測 2026-12-06: VOICEVOX Core を Swift から C API で直接呼ぶ

環境: Apple M6、32GB、macOS 27.2.1、Swift 6.4、VOICEVOX Core 0.17.1（CPU 実行）。`swift run aun-bench tts-native` で再現できる（比べる相手の `scripts/tts_server.sh` を先に起動しておく）。
[ADR-0004](../adr/0004-tts-voicevox-core.md) の宿題（Swift から C API を呼んだ場合の時間）への答え。

## 合成時間（WhiteCUL ノーマル、速さ 1.1、5 回の中央値）

| 文字数 | C API 直結 | localhost の Python サーバー経由 | 音声の長さ |
|---|---|---|---|
| 3 | 105ms | 106ms | 0.49s |
| 13 | 278ms | 280ms | 1.88s |
| 24 | 514ms | 517ms | 3.56s |
| 39 | 916ms | 914ms | 6.25s |

- 合成時間は両者で同じ。時間を決めているのはエンジン本体で、HTTP の往復は約 3ms でしかない。直結にする利点は速さではなく、**Python のサーバーなしで、アプリ 1 つで完結する**こと。
- 直結の初期化（dlopen、ONNX Runtime、辞書、声モデルの読み込み）は約 530ms。起動時に 1 回だけ。
- 実行環境は CPU。GPU（CoreML など）は、この ONNX Runtime では使えない旨のログが出る。

## 口パク用のモーラの時刻

| 文字数 | 音声の長さ | 最後のモーラの終端（直結） | 同（旧サーバー） |
|---|---|---|---|
| 3 | 0.49s | 0.41s | 0.35s |
| 13 | 1.88s | 1.83s | 1.92s |
| 24 | 3.56s | 3.33s | 3.56s |
| 39 | 6.25s | 6.22s | 6.74s |

旧サーバーの計算は、長い文で音声より最大 0.5 秒長く見積もっていた。直結は音声の長さにほぼ一致する。実装は `Sources/AunCore/VoicevoxNative.swift`（audio query の各モーラの長さと、句の間の無音を、速さで割って積み上げる）。

## 組み込みの方法

- 公式のヘッダ（MIT）を `Sources/CVoicevox/` に置き、ライブラリへはリンクせず、実行時に `dlopen` で読む。`models/` が無い環境でもビルドは通り、見つからなければ従来の TTS サーバーに切り替わる。
- `aun.app` には、C API、ONNX Runtime、辞書、WhiteCUL の声モデルと各利用規約を同梱できる（約 177MB。`scripts/bundle.sh`）。
