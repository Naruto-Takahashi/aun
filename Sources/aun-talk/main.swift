import AVFoundation
import AunCore
import Foundation

// aun-talk: 声で話しかけて、声で返ってくる最小のパイプライン（#15）。
// 操作: Enter で録音の開始/終了。応答中に Enter で割り込み。q で終了。
// 動作確認: aun-talk --file 音声ファイル（マイクの代わりにファイルを流す）

let args = CommandLine.arguments.dropFirst()
func opt(_ name: String) -> String? { args.drop(while: { $0 != name }).dropFirst().first }
let filePath = opt("--file")
let modelName = opt("--model") ?? "qwen3:4b-instruct-2507-q4_K_M"
let useAizuchi = !args.contains("--no-aizuchi")
let style = Int(opt("--style") ?? "") ?? VoicevoxClient.styleNormal

func ms(_ d: Duration) -> String { String(format: "%.0fms", d.milliseconds) }

/// 1 回のやり取りの時刻の記録（スレッドをまたぐので、ロックで守る）。
final class TurnTimer: @unchecked Sendable {
    private let lock = NSLock()
    private var timeline = Timeline()
    func mark(_ name: String) { lock.withLock { if timeline.marks.contains(where: { $0.name == name }) == false { timeline.mark(name) } } }
    func reset() { lock.withLock { timeline = Timeline() } }
    /// 離した時刻からの経過（ms）。
    func since(_ name: String) -> Double? { lock.withLock { timeline.interval(from: "keyup", to: name)?.milliseconds } }
    func between(_ a: String, _ b: String) -> String { lock.withLock { timeline.interval(from: a, to: b).map(ms) ?? "-" } }
}

enum State { case idle, listening, responding }

final class Talk: @unchecked Sendable {
    let llm: OllamaChat
    let tts = VoicevoxClient()
    let player = AudioPlayer()
    let mic = MicCapture()
    let timer = TurnTimer()
    var state = State.idle
    var recognizer: StreamingRecognizer?
    var history: [ChatMessage] = []
    var respondTask: Task<Void, Never>?
    var aizuchi: [VoicevoxClient.Result] = []
    private let lock = NSLock()
    private var played: [String] = []

    init(model: String) { llm = OllamaChat(model: model) }

    func systemPrompt() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP"); f.dateFormat = "yyyy年M月d日（E）HH:mm"
        return """
        あなたは「WhiteCUL」。落ち着いていて少し控えめだが、親しみやすい日本語の秘書。
        返事は声で読み上げられるので、1〜2文、60文字以内で短く。記号・絵文字・箇条書きは使わない。
        予定やタスクの内容は、まだ確認する手段がないので、知らないことは知らないと正直に言う。
        現在は \(f.string(from: Date()))。
        """
    }

    func setup() async throws {
        guard await tts.isUp() else {
            print("TTS サーバーが起動していません。別のターミナルで scripts/tts_server.sh を実行してください。")
            exit(1)
        }
        print("準備中…（音声認識モデル、LLM、相槌）")
        try await StreamingRecognizer.prepareModel()
        await llm.warmUp()
        if useAizuchi {
            for t in ["うん、", "はい、", "えっと、"] { if let r = try? await tts.synthesize(t, style: style) { aizuchi.append(r) } }
        }
        try player.start()
    }

    // MARK: 録音
    func listenStart() async {
        state = .listening
        timer.reset()
        do {
            let rec = try await StreamingRecognizer.begin()
            recognizer = rec
            try mic.start(outputFormat: rec.inputFormat) { rec.feed($0) }
            print("🎙  聞いています…（もう一度 Enter で送信）")
        } catch {
            print("録音を始められませんでした: \(error)"); state = .idle
        }
    }

    /// 録音を終えて、応答を始める。`buffers` はファイル入力のとき、マイクの代わりに渡す。
    func listenStop(feeding buffers: [AVAudioPCMBuffer]? = nil) async {
        guard let rec = recognizer else { return }
        if let buffers { for b in buffers { rec.feed(b) } } else { mic.stop() }
        timer.mark("keyup")
        recognizer = nil
        if useAizuchi, let a = aizuchi.randomElement() {
            player.enqueue(samples: a.samples, sampleRate: a.sampleRate, started: { [timer] in timer.mark("aizuchi") }, finished: { [timer] _ in timer.mark("aizuchi_end") })
        }
        let text: String
        do { text = try await rec.finish() } catch { print("認識に失敗: \(error)"); state = .idle; return }
        timer.mark("stt_final")
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        print("あなた: \(said.isEmpty ? "（聞き取れませんでした）" : said)")
        if said.isEmpty { player.stop(); state = .idle; return }
        respond(to: said)
    }

    // MARK: 応答
    func respond(to text: String) {
        state = .responding
        history.append(ChatMessage(role: "user", content: text))
        lock.withLock { played = [] }
        let messages = [ChatMessage(role: "system", content: systemPrompt())] + history
        respondTask = Task { [weak self] in
            guard let self else { return }
            let (chunks, chunkCont) = AsyncStream<String>.makeStream()
            let producer = Task {
                var chunker = Chunker()
                do {
                    for try await d in self.llm.stream(messages: messages) {
                        self.timer.mark("llm_first_token")
                        for c in chunker.push(d) { self.timer.mark("first_chunk"); chunkCont.yield(c) }
                    }
                    if let rest = chunker.flush() { self.timer.mark("first_chunk"); chunkCont.yield(rest) }
                } catch {}
                chunkCont.finish()
            }
            var spoken = ""
            for await chunk in chunks {
                if Task.isCancelled { break }
                guard let r = try? await self.tts.synthesize(chunk, style: style) else { continue }
                self.timer.mark("tts_first_ready")
                if Task.isCancelled { break }
                spoken += chunk
                self.player.enqueue(samples: r.samples, sampleRate: r.sampleRate, started: { [timer = self.timer] in timer.mark("play_start") }, finished: { [weak self] still in
                    guard let self, still else { return }
                    self.lock.withLock { self.played.append(chunk) }
                })
            }
            producer.cancel()
            if Task.isCancelled { return }
            while self.player.pendingChunks > 0 { try? await Task.sleep(for: .milliseconds(30)) }
            self.finishTurn(interrupted: false)
        }
    }

    /// 本応答が聞こえ始める時刻の推定: 合成が済んでいて、先に流した相槌が終わった後。
    func audible() -> String {
        guard let ready = timer.since("tts_first_ready") else { return "-" }
        let t = max(ready, timer.since("aizuchi_end") ?? 0)
        return String(format: "%.0fms", t)
    }

    func finishTurn(interrupted: Bool) {
        let said = lock.withLock { played.joined() }
        if !said.isEmpty { history.append(ChatMessage(role: "assistant", content: said)) }
        print("WhiteCUL: \(said.isEmpty ? "（応答なし）" : said)\(interrupted ? " …（割り込み）" : "")")
        let t = timer
        if !interrupted {
            print("  ⏱ 離す→相槌 \(t.between("keyup", "aizuchi")) / 認識確定 \(t.between("keyup", "stt_final")) / LLM 最初の文字 \(t.between("stt_final", "llm_first_token")) / 1 チャンク目 \(t.between("stt_final", "first_chunk")) / 合成済み \(t.between("keyup", "tts_first_ready")) / **離す→本応答の再生開始 \(audible())**")
        }
        state = .idle
    }

    func interrupt() {
        respondTask?.cancel()
        let t0 = ContinuousClock.now
        player.stop()
        let stopMs = ms(ContinuousClock.now - t0)
        finishTurn(interrupted: true)
        print("  ⏱ 割り込み→再生停止 \(stopMs)")
    }
}

// MARK: キー入力（Enter で切り替え）
func keyStream() -> AsyncStream<UInt8> {
    var old = termios()
    tcgetattr(0, &old)
    var raw = old
    raw.c_lflag &= ~tcflag_t(ICANON | ECHO)
    tcsetattr(0, TCSANOW, &raw)
    atexit_b { var o = old; tcsetattr(0, TCSANOW, &o) }
    return AsyncStream { cont in
        Thread.detachNewThread {
            var b: UInt8 = 0
            while read(0, &b, 1) == 1 { cont.yield(b) }
            cont.finish()
        }
    }
}

let talk = Talk(model: modelName)
try await talk.setup()

if let filePath {
    // ファイル入力: マイクの代わりに流して、1 回やり取りして終わる
    await talk.listenStart()
    guard let rec = talk.recognizer else { exit(1) }
    talk.mic.stop()
    let buffers = try convertFile(URL(fileURLWithPath: filePath), to: rec.inputFormat)
    await talk.listenStop(feeding: buffers)
    await talk.respondTask?.value
    exit(0)
}

guard await MicCapture.authorize() else {
    print("マイクの許可がありません。システム設定 > プライバシーとセキュリティ > マイク で、このターミナルを許可してください。")
    exit(1)
}
print("準備完了。Enter で話し始め、もう一度 Enter で送信。応答中の Enter は割り込み。q で終了。")
for await key in keyStream() {
    if key == UInt8(ascii: "q") { break }
    guard key == 10 || key == 13 || key == 32 else { continue }
    switch talk.state {
    case .idle: await talk.listenStart()
    case .listening: await talk.listenStop()
    case .responding:
        talk.interrupt()
        await talk.listenStart()
    }
}
