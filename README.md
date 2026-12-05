# aun

**aun**（阿吽, *ah-oon*）— あうんの呼吸で返す、Mac 常駐のローカル LLM 秘書。

話しかけてから第一声が鳴るまでの速さ（TTFA）と、割り込めること、常駐時の軽さを最優先にし、表情豊かなキャラが応える、Apple Silicon Mac 専用のネイティブアプリ。
予定・タスクといった個人情報を、端末の外に出さずに扱う。

> [!NOTE]
> 開発の初期段階。設計は [docs/design.md](docs/design.md)、決定の記録は [docs/adr/](docs/adr/) を参照。

## 動作環境

- Apple Silicon の Mac
- macOS 26 以降

## 試す（声で話しかけて、声で返ってくる試作）

1. Ollama を起動し、`ollama pull qwen3:4b-instruct-2507-q4_K_M` を済ませる。
2. VOICEVOX Core（[利用規約](https://voicevox.hiroshiba.jp/term/)に同意のうえ）を `models/voicevox_core/` に、公式の wheel を `models/` に置く（ダウンローダーの手順は [ADR-0004](docs/adr/0004-tts-voicevox-core.md) と [docs/bench](docs/bench/)）。
3. `scripts/talk.sh` を実行する。Enter で話し始め、もう一度 Enter で送信。応答中の Enter は割り込み。`q` で終了。

画面にキャラを出して話すには、`swift run aun-app --model qwen3:8b`。`models/voicevox_core/` があれば、VOICEVOX Core を C API で直接呼ぶので、TTS サーバーは要らない（なければ `scripts/tts_server.sh` を使う）。キャラをクリックして話し始め、もう一度クリックで送信、応答中のクリックは割り込み。
立ち絵は、PSD を `uv run --with psd-tools python scripts/psd_export.py <PSD> assets/whitecul` で書き出して使う。

どのアプリを使っていても、`⌃⇧Space` で、話し始め・送信・割り込みができる（許可は要らない）。`--hotkey ctrl+cmd+j` や環境変数 `AUN_HOTKEY` で変えられる（修飾キーは ctrl / shift / cmd / opt）。

`scripts/bundle.sh --install` で `~/Applications/aun.app` を作れる（立ち絵はアプリの中にコピーされる）。マイクの許可は、ターミナルではなく aun.app に付く。VOICEVOX Core も `aun.app` に同梱される（`models/voicevox_core/` がある場合。約 177MB）。事前に Ollama だけ起動しておく。

「今日の予定は？」「明日何ある？」「次の予定まであと何分？」には、macOS のカレンダー（EventKit。iCloud や Google などを追加してあるもの）を読んで、LLM を通さずに答える（読み取り専用）。

予定の追加は、「来週火曜 15 時に歯医者」「12月20日の10時に面談を入れて」と話しかける。日付・曜日・午前午後つきの時刻・タイトル・書き込み先のカレンダーを復唱するので、「はい」と言うと書き込む（それ以外の返事、割り込み、約 60 秒の放置では、書き込まない）。追加だけで、変更・削除はまだできない。書き込み先は、`--calendar 名前`（または環境変数 `AUN_CALENDAR`）で指定でき、指定がなければ、Google のアカウントの書き込めるカレンダー、それもなければシステムの既定になる（スマホの Google カレンダーで見るため）。

予定の 10 分前には、秘書のほうから「あと10分で、ゼミです。」と声をかける（`--remind-minutes N` で変更、0 でオフ。話し中・応答中は割り込まない）。

初回は、ターミナル（.app の場合は aun）にマイクとカレンダーの許可を求められる。

## キャラ素材

キャラの立ち絵はこのリポジトリに含まない（[ADR-0003](docs/adr/0003-assets-not-in-repo.md)）。

使うキャラは **WhiteCUL**。

- 立ち絵: 坂本アヒルさん制作の非公式フリー立ち絵素材「WhiteCUL立ち絵素材」を、[tachie.net](https://tachie.net/) からダウンロードし、`assets/psd/whitecul/` に置く。
- 音声: VOICEVOX の WhiteCUL（[VOICEVOX 利用規約](https://voicevox.hiroshiba.jp/term/)と WhiteCUL の利用規約に従う）。
- クレジット: `ZAN-SHIN:WhiteCUL` / `VOICEVOX:WhiteCUL`（[ZAN-SHIN 二次創作ガイドライン](https://zan-shin.net/guideline/)第 6 条）。

### 音声の利用条件

VOICEVOX 同梱の利用規約（`TERMS.txt`）では、WhiteCUL の音声は「`VOICEVOX:WhiteCUL` とクレジットを記載すれば、商用・非商用で利用可能」とされている。個別の規約ページ（whitecul.com/guideline）は、2026-12-05 時点で内容が失われている（案内用のデモ表示になっている）ため、VOICEVOX の規約を根拠にしている。VOICEVOX 本体の[利用規約](https://voicevox.hiroshiba.jp/term/)にも従う。

## ライセンス

コードは [MIT License](LICENSE)。キャラ素材・音声は、それぞれの配布元の規約に従う。
