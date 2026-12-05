# aun 設計書

状態: **草案**。「保留（計測で決める）」と書いた項目は、`aun-bench` の結果を見て確定する。

## 1. 目的

話しかけたら間を置かずに返事が返る、Mac 常駐のローカル LLM 秘書を作る。
対象は「Apple Silicon の Mac を持っているが、ローカル LLM の日常の使い道がない人」。

### 優先順位

1. **応答の速さ**: 話し終えてから第一声が鳴るまで（TTFA）
2. **割り込めること**: 応答の途中で話しかけたら、すぐに黙る
3. **常駐時の軽さ**: アプリ本体が、待機中に CPU・メモリ・電池をほぼ使わない（モデルのメモリは、下の「動作環境の考え方」で機種ごとに選ぶ）
4. **キャラの動きと表情の充実**: 立ち絵の表情差分、口パク、まばたき、呼吸で、「そこにいる」感じを作る。軽さを損なわない範囲で、手を抜かない
5. 応答の質（実用として十分なところまで）

### 動作環境の考え方

基準機は Apple M6・32GB。このマシンで動くものは、メモリの大きさを理由に除外しない。
モデル（LLM など）は、機種ごとに選べるようにする。メモリの小さい機種では、OS 内蔵のモデルや小さいモデルに切り替えられることを前提に、部品を差し替え可能にする。

### やらないこと

- Windows・Linux・Android への対応（[ADR-0001](adr/0001-mac-native-swift.md)）
- 3D・Live2D のキャラ表現（2D の立ち絵差分と、呼吸・瞬き・口パクに留める）
- サブスクリプションのサービスを自動で呼び出すこと。外部の AI を使うのは、公式 API（BYOK）か、公式クライアントへ受け渡す場合に限る
- MVP でのメールの扱い（読み取り・送信とも）

## 2. 使う場面（MVP）

| # | 場面 | 例 |
|---|---|---|
| S1 | 予定を確認する | 「今日何ある？」「次の予定まで何分？」 |
| S2 | 予定を足す・動かす | 「来週火曜 15 時に歯医者」 |
| S3 | タスク・リマインド | 「帰りに牛乳」「明日の朝に〇〇を思い出させて」 |
| S4 | 予定の前に声をかける | 「10 分後にゼミだよ」 |

原則として、**読むのは自由、書き込むときは復唱して確認、外へ送ることはしない**。

## 3. 体験の指標

| 指標 | 定義 | 暫定目標 |
|---|---|---|
| **TTFA** | PTT キーを離した時刻 → 応答の最初の音声サンプルが出力デバイスに渡った時刻 | 中央値 600ms 以下 |
| 相槌までの時間 | PTT キーを離した時刻 → 相槌の音声が出た時刻 | 100ms 以下 |
| **割り込みから止まるまで** | 応答中に PTT キーを押した時刻 → 音声出力が止まった時刻 | 100ms 以下 |
| 待機中の CPU | 何もしていない常駐状態の CPU 使用率 | 1% 以下 |
| 待機中のメモリ | アプリの phys footprint（LLM を別プロセスにする場合は、その分を別に計上） | 100MB 以下 |
| 口パクのずれ | 音声が出た時刻と、対応する口形に切り替わった時刻の差 | 50ms 以内（暫定。試作で見直す） |

時刻はすべて、アプリ内の単調増加の時計（`ContinuousClock`）で記録する。音声出力の時刻は、出力コールバックで記録する。

## 4. 構成

SwiftPM のパッケージ 1 つに、ライブラリ 1 つと実行ファイル 2 つを置く。

```mermaid
flowchart LR
  subgraph AunCore["AunCore（ライブラリ）"]
    In["AudioInput<br/>PTT・録音"] --> STT["SpeechRecognizer"] --> Router["Router<br/>即答 / LLM"] --> LLM["LanguageModel"] --> Chunk["Chunker"] --> TTS["SpeechSynthesizer"] --> Out["AudioOutput"]
    Turn["TurnController<br/>やり取り・割り込み・履歴"] -.-> In & LLM & TTS & Out
    Tools["Tools<br/>EventKit など"] <--> Router
    Char["Character<br/>表情・口パク"]
    TTS -. モーラ .-> Char
    Out -. 再生時刻 .-> Char
  end
  App["aun.app<br/>立ち絵・常駐"] --> AunCore
  Bench["aun-bench<br/>計測 CLI"] --> AunCore
```

| 部品 | 役割 | 候補（既存ツール） |
|---|---|---|
| `AudioInput` | PTT の検出、マイクの録音、音声認識へのストリーミング | AVAudioEngine |
| `SpeechRecognizer` | 音声 → テキスト。押している間から逐次認識する | SpeechAnalyzer（有力）/ WhisperKit（比較待ち） |
| `Router` | 定型の依頼（時刻・予定の読み上げ等）は LLM を通さずに答える | 自前 |
| `LanguageModel` | ストリーミング生成、中止、構造化出力 | Ollama（速さ）/ Foundation Models（軽さ）/ mlx-swift（保留） |
| `Chunker` | 生成されたテキストを TTS 向けに区切る。1 つ目だけ短く（読点など）切る | 自前 |
| `SpeechSynthesizer` | テキスト → 音声。モーラのタイミング（口パク用）も返す | **VOICEVOX Core（WhiteCUL）**（[ADR-0004](adr/0004-tts-voicevox-core.md)） |
| `Character` | 立ち絵の表情・口パク・まばたき・呼吸。モーラと感情から口形と表情を決める | Core Animation（`CALayer` の重ね合わせ） |
| `AudioOutput` | 再生、即時停止、出力時刻の記録 | AVAudioEngine |
| `TurnController` | 1 回のやり取りの状態遷移、割り込み、会話履歴の管理 | 自前 |
| `Tools` | 予定・リマインダーの読み書き | EventKit |

各部品は Swift の protocol で境界を切り、実装を差し替えて `aun-bench` で比べられるようにする。

## 5. 1 回のやり取りの状態遷移

```mermaid
stateDiagram-v2
  [*] --> Idle
  Idle --> Listening: PTT 押下
  Listening --> Thinking: PTT 離す（相槌を再生）
  Thinking --> Speaking: 最初のチャンクの音声が出る
  Speaking --> Idle: 最後のチャンクの再生が終わる
  Thinking --> Listening: PTT 押下（割り込み）
  Speaking --> Listening: PTT 押下（割り込み）
```

割り込みの規則:

- PTT が押されたら、音声出力・TTS のキュー・LLM の生成を同時に止める。
- 会話履歴には、**実際に再生し終えたチャンクまで**の応答だけを残す。

## 6. 速さのための工夫（自前で作る部分）

| 工夫 | 内容 |
|---|---|
| 相槌 | PTT を離した瞬間に、事前に合成した相槌の音声を鳴らす |
| 逐次認識 | 押している間から音声認識を回し、離した後の確定を短くする |
| 先読み | 認識途中のテキストで LLM の prefill を始め、KV キャッシュを温める（保留: 効果を計測する） |
| システムプロンプトのキャッシュ | 固定部分の KV を常に保持する |
| 短い 1 チャンク目 | 1 つ目のチャンクだけ読点か約 10 文字で切って TTS に流す |
| 先回り | アイドル中に、今日の予定の要約などを生成しておく |

## 7. 保留（計測で決める）

| 項目 | 選択肢 | 決め方 |
|---|---|---|
| 音声認識 | SpeechAnalyzer / WhisperKit | 日本語の短い発話で、離してから確定までの時間と誤り率（[#4](https://github.com/Naruto-Takahashi/aun/issues/4)） |
| LLM の実装と置き場所 | Foundation Models / Ollama（別プロセス）/ mlx-swift（アプリ内） | TTFT、生成速度、構造化出力の正確さ、返答の質（[#5](https://github.com/Naruto-Takahashi/aun/issues/5)） |
| 口パクと表情の方式 | `CALayer` の差し替え / 他 | 口形の切り替えの滑らかさと、待機時の負荷（[#7](https://github.com/Naruto-Takahashi/aun/issues/7)） |

計測の結果は [docs/bench/](bench/) にある。

決定済み: TTS は VOICEVOX Core（[ADR-0004](adr/0004-tts-voicevox-core.md)）。キャラは WhiteCUL。

## 8. 進め方

1. `aun-bench`: 各部品を単体で測る → 第 7 節の保留を決める
2. 画面なしで PTT のやり取りを通し、TTFA と割り込みを測る
3. `aun.app`: 常駐の殻、立ち絵、口パク
4. 場面 S1〜S4 の実装
