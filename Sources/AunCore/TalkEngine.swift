import AVFoundation
import Foundation

/// 声で話しかけて、声で返る 1 回ごとのやり取りの本体。画面（aun-app）にも、端末（aun-talk）にも使う。
/// 状態遷移は設計書の第 5 節: idle → listening → responding → idle、応答中の割り込みは listening へ。
public final class TalkEngine: @unchecked Sendable {
    public enum State: Sendable { case idle, listening, responding }

    // 画面側への通知（呼ばれるスレッドは決まっていないので、画面側で main に移す）
    public var onState: (@Sendable (State) -> Void)?
    public var onUserText: (@Sendable (String) -> Void)?
    public var onEmotion: (@Sendable (Emotion) -> Void)?
    /// チャンクの音が出始める予定の時刻とモーラ（口パク用）。
    public var onSpeech: (@Sendable (ContinuousClock.Instant, [SynthesizedSpeech.Mora], Emotion, String) -> Void)?
    public var onAssistantText: (@Sendable (String, _ interrupted: Bool) -> Void)?
    public var onTiming: (@Sendable (String) -> Void)?
    public var onInterrupt: (@Sendable () -> Void)?

    public let llm: any LanguageModel
    /// 声の合成。VOICEVOX Core が見つかれば C API 直結、なければ localhost の TTS サーバー（scripts/tts_server.sh）。
    public let tts: SpeechBackend
    public let player = AudioPlayer()
    /// 予定の読み出し（EventKit）。定型の依頼は Router が LLM を通さずに答える。
    public let schedule: EventKitSchedule
    private let router = ScheduleRouter()
    /// 予定の追加（抜き出し → 復唱 → 「はい」で書き込み）。
    public private(set) lazy var addFlow = EventAddFlow(extractor: LLMEventExtractor(llm: llm), sink: schedule)
    public let useAizuchi: Bool
    /// 家電の入り切り（SwitchBot）。認証情報がなければ、何もしない。
    public let home = HomeControl()
    /// タイマー（時間が来たら、声で知らせる。家電の操作つきもある）。
    public let timers: TimerService
    public private(set) var state = State.idle { didSet { AunLog.write("state: \(oldValue) → \(state)"); onState?(state) } }

    private let mic = MicCapture()
    private let timer = TurnTimer()
    private var recognizer: StreamingRecognizer?
    public let memory: ConversationMemory
    private var respondTask: Task<Void, Never>?
    private var routeTask: Task<Void, Never>?
    private var aizuchi: [String: VoicevoxClient.Result] = [:]     // AizuchiChoice.key → 声
    private var spokenAizuchi: AizuchiChoice?                     // 今回の返事の前に言った相槌
    private let lock = NSLock()
    private var played: [String] = []

    public init(model: String, tts: SpeechBackend, llm: (any LanguageModel)? = nil, useAizuchi: Bool = true, calendar: String? = nil, memory: ConversationMemory = ConversationMemory()) {
        self.memory = memory
        self.tts = tts
        schedule = EventKitSchedule(preferredCalendar: calendar)
        self.llm = llm ?? OllamaChat(model: model)
        self.useAizuchi = useAizuchi
        timers = TimerService(home: home)
    }

    public func setup() async throws {
        guard await tts.isUp() else {
            throw NSError(domain: "aun", code: 10, userInfo: [NSLocalizedDescriptionKey: "VOICEVOX Core が見つからず、TTS サーバーも起動していません。models/voicevox_core を置くか、scripts/tts_server.sh を実行してください。"])
        }
        try await StreamingRecognizer.prepareModel()
        await llm.warmUp()
        if useAizuchi {
            for c in AizuchiPicker.all { if let r = try? await tts.synthesize(c.phrase, style: c.emotion.voiceStyle) { aizuchi[c.key] = r } }
        }
        await timers.setNotify { [weak self] text in self?.announceWhenIdle(text) }
        await timers.resume()
        _ = await schedule.requestAccess()      // 初回はカレンダーの許可ダイアログが出る。断られても、予定以外は使える
        try player.start()
    }

    public func authorizeMic() async -> Bool { await MicCapture.authorize() }

    /// クリックやキー 1 つで、状態に応じて動く（idle: 話し始める / listening: 送る / responding: 割り込んで話し始める）。
    public func toggle() async {
        switch state {
        case .idle: await listenStart()
        case .listening: await listenStop()
        case .responding:
            interrupt()
            await listenStart()
        }
    }

    // MARK: 録音

    public func listenStart() async {
        state = .listening
        timer.reset()
        do {
            let rec = try await StreamingRecognizer.begin()
            recognizer = rec
            try mic.start(outputFormat: rec.inputFormat) { rec.feed($0) }
        } catch {
            onAssistantText?("録音を始められませんでした: \(error)", false); state = .idle
        }
    }

    /// 録音を終えて、応答を始める。`buffers` はファイル入力のとき、マイクの代わりに渡す。
    public func listenStop(feeding buffers: [AVAudioPCMBuffer]? = nil) async {
        guard let rec = recognizer else { return }
        if let buffers { for b in buffers { rec.feed(b) } } else { mic.stop() }
        timer.mark("keyup")
        recognizer = nil
        spokenAizuchi = nil
        // 話した内容（認識の暫定結果）から、相槌を選ぶ。声色も表情も揃えて、口も動かす
        if useAizuchi, let c = AizuchiPicker.pick(rec.partialText), let a = aizuchi[c.key] {
            timer.mark("aizuchi")
            spokenAizuchi = c
            AunLog.write("相槌: \(c.phrase)（\(c.emotion.rawValue)） 暫定「\(rec.partialText)」")
            let start = player.enqueue(samples: a.samples, sampleRate: a.sampleRate, finished: { [timer] _ in timer.mark("aizuchi_end") })
            onSpeech?(start, a.moras, c.emotion, "")
        }
        let text: String
        do { text = try await rec.finish() } catch { onAssistantText?("認識に失敗しました: \(error)", false); state = .idle; return }
        timer.mark("stt_final")
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        AunLog.write("認識: \(said)")
        onUserText?(said)
        if said.isEmpty { player.stop(); state = .idle; return }
        respond(to: said)
    }

    /// ファイル入力の動作確認用。
    public func listenOnceFromFile(_ url: URL) async throws {
        await listenStart()
        guard let rec = recognizer else { return }
        mic.stop()
        let buffers = try convertFile(url, to: rec.inputFormat)
        await listenStop(feeding: buffers)
        await respondTask?.value
    }

    // MARK: 応答

    /// こちらから話しかける（予定の前の声かけなど）。話し中・応答中は何もせず false を返す。
    @discardableResult
    public func announce(_ text: String) -> Bool {
        guard state == .idle, !addFlow.hasPending else { return false }   // 確認待ちの間は、別の話をしない（「はい」の取り違えを防ぐ）
        respond(to: "", preset: text)
        return true
    }

    /// 文字で話しかける（確認用）。話し中・応答中は何もしない。
    @discardableResult
    public func ask(_ text: String) -> Bool {
        guard state == .idle else { return false }
        respond(to: text)
        return true
    }

    /// 話し中・応答中なら、終わるまで待って（最大 1 分）、声をかける。
    private func announceWhenIdle(_ text: String) {
        Task { [weak self] in
            for _ in 0..<30 {
                if self?.announce(text) == true { return }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func respond(to text: String, preset: String? = nil) {
        state = .responding
        if preset == nil { memory.append(role: "user", content: text) }
        lock.withLock { played = [] }
        let said = preset == nil ? spokenAizuchi : nil
        spokenAizuchi = nil
        let messages = [ChatMessage(role: "system", content: Persona.systemPrompt(aizuchi: said, memory: memory.summaryText, facts: memory.factList))] + memory.recent()
        respondTask = Task { [weak self] in
            guard let self else { return }
            let (chunks, chunkCont) = AsyncStream<(text: String, emotion: Emotion)>.makeStream()
            // 定型の依頼（予定の確認・追加）は、LLM を通さずに答える。そうでなければ LLM。
            let (source, sourceCont) = AsyncThrowingStream<String, Error>.makeStream()
            let router = Task {
                let routed: String?
                if let preset { routed = preset }
                else if let added = await self.addFlow.handle(text, onWorking: { sourceCont.yield("[通常]確認しますね。") }) { routed = added }
                else if let t = await self.timers.handle(text) { routed = t }        // 「30 分後にランプ消して」は、家電より先に見る
                else if let h = await self.home.handle(text) { routed = h }
                else { routed = await self.router.answer(to: text, source: self.schedule) }
                AunLog.write("route: \(routed.map { "答え「\($0)」" } ?? "LLM")")
                if let r = routed { sourceCont.yield(r); sourceCont.finish(); return }
                do {
                    for try await d in self.llm.stream(messages: messages, maxTokens: 220) { sourceCont.yield(d) }
                    sourceCont.finish()
                } catch { sourceCont.finish(throwing: error) }
            }
            self.routeTask = router
            sourceCont.onTermination = { _ in router.cancel() }
            let producer = Task {
                var chunker = Chunker()
                var cur = Emotion.neutral
                var tag: String?         // [ から ] までの間（感情タグ）。文のどこに来てもよい
                var out = ""
                func push(_ t: String) {
                    for c in chunker.push(t) { self.timer.mark("first_chunk"); chunkCont.yield((c, cur)) }
                }
                func feed(_ s: String) {
                    for ch in s {
                        if tag != nil {
                            if ch == "]" {
                                if let e = Emotion(rawValue: tag!) {
                                    push(out); out = ""
                                    if let r = chunker.flush() { self.timer.mark("first_chunk"); chunkCont.yield((r, cur)) }
                                    cur = e
                                } else { out += "[" + tag! + "]" }
                                tag = nil
                            } else {
                                tag!.append(ch)
                                if tag!.count > 8 { out += "[" + tag!; tag = nil }   // タグではなかった
                            }
                        } else if ch == "[" { tag = "" } else { out.append(ch) }
                    }
                    push(out); out = ""
                }
                do {
                    for try await d in source {
                        self.timer.mark("llm_first_token")
                        feed(d)
                    }
                    if let t = tag { out += "[" + t; tag = nil; push(out); out = "" }
                    if let rest = chunker.flush() { self.timer.mark("first_chunk"); chunkCont.yield((rest, cur)) }
                } catch {}
                chunkCont.finish()
            }
            var lastEmotion: Emotion?
            for await (chunk, emotion) in chunks {
                if Task.isCancelled { break }
                guard let r = try? await self.tts.synthesize(chunk, style: emotion.voiceStyle) else { continue }
                self.timer.mark("tts_first_ready")
                if Task.isCancelled { break }
                let start = self.player.enqueue(samples: r.samples, sampleRate: r.sampleRate, finished: { [weak self] still in
                    guard let self, still else { return }
                    self.lock.withLock { self.played.append(chunk) }
                })
                self.timer.mark("play_start")
                if emotion != lastEmotion { lastEmotion = emotion; self.onEmotion?(emotion) }
                self.onSpeech?(start, r.moras, emotion, chunk)
            }
            producer.cancel()
            if Task.isCancelled { return }
            while self.player.pendingChunks > 0 { try? await Task.sleep(for: .milliseconds(30)) }
            self.finishTurn(interrupted: false)
        }
    }

    private func finishTurn(interrupted: Bool) {
        let said = lock.withLock { played.joined() }
        if !said.isEmpty { memory.append(role: "assistant", content: said) }
        let llm = self.llm, memory = self.memory
        Task.detached { await memory.compactIfNeeded(using: llm) }
        onAssistantText?(said, interrupted)
        if !interrupted { onTiming?(timingSummary()) }
        state = .idle
    }

    public func interrupt() {
        addFlow.cancelPending()        // 復唱を最後まで聞いていないかもしれないので、確認待ちは取り消す
        routeTask?.cancel()
        respondTask?.cancel()
        let t0 = ContinuousClock.now
        player.stop()
        onInterrupt?()
        finishTurn(interrupted: true)
        onTiming?("割り込み→再生停止 \(String(format: "%.0fms", (ContinuousClock.now - t0).milliseconds))")
    }

    private func timingSummary() -> String {
        func b(_ a: String, _ c: String) -> String { timer.between(a, c) }
        let ready = timer.since("tts_first_ready")
        let audible = ready.map { String(format: "%.0fms", max($0, timer.since("aizuchi_end") ?? 0)) } ?? "-"
        return "離す→相槌 \(b("keyup", "aizuchi")) / 認識確定 \(b("keyup", "stt_final")) / LLM 最初の文字 \(b("stt_final", "llm_first_token")) / 1 チャンク目 \(b("stt_final", "first_chunk")) / 合成済み \(b("keyup", "tts_first_ready")) / 離す→本応答の再生開始 \(audible)"
    }
}

/// 1 回のやり取りの時刻の記録（スレッドをまたぐので、ロックで守る）。
final class TurnTimer: @unchecked Sendable {
    private let lock = NSLock()
    private var timeline = Timeline()
    func mark(_ name: String) { lock.withLock { if timeline.marks.contains(where: { $0.name == name }) == false { timeline.mark(name) } } }
    func reset() { lock.withLock { timeline = Timeline() } }
    func since(_ name: String) -> Double? { lock.withLock { timeline.interval(from: "keyup", to: name)?.milliseconds } }
    func between(_ a: String, _ b: String) -> String {
        lock.withLock { timeline.interval(from: a, to: b).map { String(format: "%.0fms", $0.milliseconds) } ?? "-" }
    }
}
