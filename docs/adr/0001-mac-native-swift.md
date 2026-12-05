# ADR-0001: Apple Silicon の Mac 専用、Swift のネイティブアプリにする

- 状態: Accepted
- 日付: 2026-12-05

## 背景

aun は応答の速さ（TTFA）、割り込み、常駐時の軽さを最優先にする。
スマホや Windows からも使える構成（自宅の PC をサーバーにして、各端末を薄いクライアントにする）も検討した。

## 決定

Apple Silicon の Mac 専用とし、Swift でネイティブアプリを作る。Windows・Linux・Android には対応しない。
中身のパイプラインは SwiftPM のライブラリ（`AunCore`）に分けて画面と切り離し、将来 iPhone へ広げる余地だけを残す。

## 理由

- 常駐の殻をネイティブで作ると、待機中のメモリと CPU を小さく抑えられる（同じ作りの別アプリで、待機中に CPU 1〜3%、メモリ 40〜70MB の実績がある）。
- 音声入力から出力までを 1 つのプロセス内でつなげられ、プロセス間通信の遅延がない。出力時刻も正確に測れる。
- AVAudioEngine のエコーキャンセルを使えるので、ハンズフリーでの割り込みが現実的になる。
- EventKit、SpeechAnalyzer、Foundation Models など、OS の部品を直接使える。

## 影響

- Mac を持たない人は使えない。
- Python のエコシステム（mlx-lm など）で手早く試すことはしにくい。計測も Swift で行う。
