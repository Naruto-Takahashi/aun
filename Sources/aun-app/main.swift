import AppKit
import AunCore

// aun-app: キャラを画面に出す。
//   aun-app                         … 常駐ウィンドウ（待機: まばたき・呼吸）
//   aun-app [--model M]             … 会話（クリックかホットキーで話しかける）
//   aun-app --announce "あと10分で、ゼミです。"  … 起動時に 1 度だけ、こちらから話しかける（声かけの確認用）
//   aun-app --calendar Daily        … 予定の書き込み先（なければ Google の書き込めるもの）
//   aun-app --demo                  … TTS サーバーが要る。セリフを喋って、口パク・表情を確認する
//   aun-app --snapshot out.png [--emotion 嬉しい] [--mouth a]  … 見た目を PNG に書き出して終了

let args = Array(CommandLine.arguments.dropFirst())
func opt(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }

/// assets/whitecul を、カレントから親をたどって探す。
func findAssets() -> URL? {
    if let e = ProcessInfo.processInfo.environment["AUN_ASSETS"] { return URL(fileURLWithPath: e) }
    if let r = Bundle.main.resourceURL?.appendingPathComponent("whitecul"),
       FileManager.default.fileExists(atPath: r.appendingPathComponent("manifest.json").path) { return r }   // .app に入れた立ち絵
    var dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    for _ in 0..<6 {
        let c = dir.appendingPathComponent("assets/whitecul")
        if FileManager.default.fileExists(atPath: c.appendingPathComponent("manifest.json").path) { return c }
        dir.deleteLastPathComponent()
    }
    return nil
}

/// キャラを載せる透明なウィンドウ。登場・退場の傾きや伸び縮みがはみ出しても切れないよう、キャラの周りに余白を持つ。
final class PetWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    let character: CharacterView
    var padX: CGFloat { character.frame.height * 0.14 }
    var padTop: CGFloat { character.frame.height * 0.12 }
    /// 余白を除いた、キャラそのものの枠（画面の座標）。
    var charFrame: NSRect { NSRect(x: frame.minX + padX, y: frame.minY, width: character.frame.width, height: character.frame.height) }

    init(view: CharacterView) {
        character = view
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let box = NSView()
        box.addSubview(view)
        contentView = box
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        isFloatingPanel = true; hidesOnDeactivate = false; isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        relayout(keepingRight: nil)
    }

    /// キャラの大きさに合わせて、ウィンドウの大きさを決め直す（`keepingRight`: キャラの右端を動かさない）。
    func relayout(keepingRight right: CGFloat?) {
        let size = NSSize(width: character.frame.width + 2 * padX, height: character.frame.height + padTop)
        var f = frame
        f.size = size
        if let right { f.origin.x = right - character.frame.width - padX }
        setFrame(f, display: true)
        character.setFrameOrigin(NSPoint(x: padX, y: 0))
    }
}

if args.contains("--import-switchbot") {      // 標準入力の SWITCHBOT_TOKEN= / SWITCHBOT_SECRET= の 2 行を、キーチェーンへ入れる（値は表示しない）
    var t = "", s = ""
    while let line = readLine() {
        let l = line.hasPrefix("export ") ? String(line.dropFirst(7)) : line
        guard let eq = l.firstIndex(of: "=") else { continue }
        let v = String(l[l.index(after: eq)...]).trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t"))
        if l.hasPrefix("SWITCHBOT_TOKEN") { t = v } else if l.hasPrefix("SWITCHBOT_SECRET") { s = v }
    }
    guard !t.isEmpty, !s.isEmpty, SecretStore.set(t, account: SwitchBotClient.tokenAccount), SecretStore.set(s, account: SwitchBotClient.secretAccount) else { print("取り込めませんでした"); exit(1) }
    print("キーチェーンに入れました（token \(t.count) 文字、secret \(s.count) 文字）")
    let done = DispatchSemaphore(value: 0)
    Task {                                       // 機器の一覧を取って、覚える（名前と ID だけ。声で動かすときに使う）
        let h = HomeControl()
        if let n = await h.refreshDevices() { print("機器の一覧を取りました（\(n) 件）") } else { print("機器の一覧を取れませんでした") }
        done.signal()
    }
    done.wait()
    exit(0)
}

guard let assets = findAssets() else {
    print("assets/whitecul が見つかりません。scripts/psd_export.py で PSD を書き出してください。")
    exit(1)
}
let height = CGFloat(Double(opt("--height") ?? "") ?? Prefs.height ?? 720)
let view = try CharacterView(assetsDir: assets, height: height)

if let out = opt("--snapshot") {
    if let e = opt("--emotion").flatMap(Emotion.init(rawValue:)) { view.set(emotion: e) }
    if let m = opt("--mouth").flatMap(MouthShape.init(rawValue:)) { view.set(mouth: m) }
    try view.snapshot(to: URL(fileURLWithPath: out), background: .white)
    print("snapshot: \(out)")
    exit(0)
}

setvbuf(stdout, nil, _IOLBF, 0)      // ログへ出すとき、行ごとにすぐ書く
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let window = PetWindow(view: view)
if let screen = NSScreen.main {
    let f = screen.visibleFrame
    window.setFrameOrigin(NSPoint(x: f.maxX - 24 - window.padX - view.frame.width, y: f.minY))
}
if !Prefs.autoHide || args.contains("--demo") { window.orderFrontRegardless() }      // 「使わないときは引っ込む」なら、最初から出さない（出してから隠すと、起動時に一瞬ちらつく）
view.startIdle()

nonisolated(unsafe) var setupKeeper: AnyObject?
nonisolated(unsafe) var hotKeyHolder: GlobalHotKey?   // 解放されないように持つ
let presence = MainActor.assumeIsolated { PetPresence(window: window, view: view) }
let gaze = MainActor.assumeIsolated { let g = GazeTracker(window: window, view: view); g.enabled = Prefs.gazeFollow; g.isVisible = { presence.isShown }; g.start(); return g }
let edgeSummon = MainActor.assumeIsolated { let e = EdgeSummon(presence: presence); e.enabled = Prefs.callEdge; e.start(); presence.speed = Prefs.motionSpeed; return e }
let bubble = MainActor.assumeIsolated { let b = BubbleController(); b.userScale = CGFloat(Prefs.bubbleScale); b.enabled = Prefs.bubbleOn; b.follow(characterHeight: height); return b }

if let e = opt("--bubble-demo") {      // 吹き出しの見た目の確認用: 感情と、キャラの位置（left / right）を指定して、出しっぱなしにする
    MainActor.assumeIsolated {
        if let f = NSScreen.main?.visibleFrame, opt("--at") == "left" { window.setFrameOrigin(NSPoint(x: f.minX - window.padX + 4, y: f.minY)) }
        bubble.add("明日の10時に、歯医者の予定ですね。入れておいてもいいですか？", emotion: Emotion(rawValue: e) ?? .neutral, after: 0.3, near: window)
    }
    app.run()
}

if args.contains("--demo") {
    let tts: SpeechBackend = VoicevoxNative.discover() ?? VoicevoxClient()
    let player = AudioPlayer()
    try player.start()
    let lines: [(Emotion, String)] = [
        (.neutral, "こんにちは、マスター。今日も一日、よろしくお願いします。"),
        (.happy, "やりましたね。とても嬉しいです。"),
        (.worried, "少し心配です。無理をしていませんか。"),
        (.surprised, "えっ、本当ですか。驚きました。"),
        (.shy, "そんなに見つめられると、照れてしまいます。"),
        (.troubled, "うう、困りました。どうしましょう。"),
    ]
    Task {
        guard await tts.isUp() else { print("VOICEVOX Core が見つからず、TTS サーバーも起動していません（models/voicevox_core か scripts/tts_server.sh）"); exit(1) }
        for (emotion, text) in lines {
            await MainActor.run { bubble.begin() }
            await MainActor.run { view.set(emotion: emotion) }
            guard let r = try? await tts.synthesize(text, style: emotion.voiceStyle) else { continue }
            print("[\(emotion.rawValue)] \(text)")
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                let start = player.enqueue(samples: r.samples, sampleRate: r.sampleRate, finished: { _ in cont.resume() })
                DispatchQueue.main.async { view.queueSpeech(start: start, moras: r.moras, emotion: emotion) }
                DispatchQueue.main.async { bubble.add(text, emotion: emotion, after: max(0, (start - ContinuousClock.now).seconds), near: window) }
            }
            try? await Task.sleep(for: .milliseconds(700))
        }
        await MainActor.run { view.set(emotion: .neutral) }
        try? await Task.sleep(for: .seconds(1))
        exit(0)
    }
}
/// 画面の操作は main アクターで行う（エンジンの通知は、どのスレッドからも来る）。
@Sendable func ui(_ f: @escaping @MainActor @Sendable () -> Void) { DispatchQueue.main.async { MainActor.assumeIsolated { f() } } }

/// 声か LLM が足りなければ、キャラを出さずに、セットアップの画面を出す。
let chosenModel = opt("--model") ?? Prefs.llmModel
let voiceFound: (backend: SpeechBackend, kind: VoiceDiscovery.Kind)? = {
    let sem = DispatchSemaphore(value: 0); nonisolated(unsafe) var r: (backend: SpeechBackend, kind: VoiceDiscovery.Kind)?
    Task { r = await VoiceDiscovery.discover(); sem.signal() }; sem.wait(); return r
}()
if !Prefs.llmBackendChosen, !args.contains("--setup"), !LlamaRuntime.modelInstalled(Prefs.llamaModel) {
    // 内蔵の AI をまだ取っていなくて、Ollama に使えるモデルがあるなら、そちらを使う（準備の画面を出さない）
    let sem = DispatchSemaphore(value: 0); nonisolated(unsafe) var ready = false
    Task { ready = await { let st = await SetupStatus.check(model: chosenModel); return st.ollamaRunning && st.modelInstalled }(); sem.signal() }; sem.wait()
    if ready { Prefs.llmBackend = "ollama" }
}
let setupNeeded: Bool = {
    if args.contains("--demo") { return false }
    if args.contains("--setup") { return true }
    if voiceFound == nil { return true }
    let sem = DispatchSemaphore(value: 0); nonisolated(unsafe) var ok = false
    Task {
        // ログイン時の起動などで、Ollama より先に立ち上がったときは、少し待つ
        for attempt in 0..<12 {
            var st = Prefs.useLlama ? await SetupStatus.check(llama: Prefs.llamaModel) : await SetupStatus.check(model: chosenModel)
            st.voice = voiceFound?.kind; ok = st.ready
            if ok || Prefs.useLlama || !OllamaSetup.isInstalled || st.ollamaRunning || voiceFound == nil { break }
            if attempt < 11 { try? await Task.sleep(for: .seconds(1)) }
        }
        sem.signal()
    }; sem.wait(); return !ok
}()

if setupNeeded {
    window.orderOut(nil)
    MainActor.assumeIsolated {
        let su = SetupWindow(model: chosenModel) { relaunchApp() }
        su.quitIfNotReady = !args.contains("--setup")       // --setup は、画面の確認用（自動で閉じない）
        nonisolated(unsafe) let keep = su; setupKeeper = keep
        su.show()
        if let out = opt("--setup-snapshot") { DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { su.snapshot(to: URL(fileURLWithPath: out)); exit(0) } }
    }
} else if !args.contains("--demo") {
    // 会話: キャラをクリックして話しかける（もう一度クリックで送信、応答中のクリックは割り込み）
    let llamaChat: LlamaServerChat? = Prefs.useLlama ? LlamaServerChat(modelName: Prefs.llamaModel.label, modelPath: LlamaRuntime.modelURL(Prefs.llamaModel)) : nil
    let engine = TalkEngine(model: chosenModel, tts: voiceFound!.backend, llm: llamaChat, useAizuchi: !args.contains("--no-aizuchi"),
                            calendar: opt("--calendar") ?? ProcessInfo.processInfo.environment["AUN_CALENDAR"] ?? Prefs.calendar.flatMap { $0.isEmpty ? nil : $0 })
    engine.onState = { st in ui {
        view.setListening(st == .listening)
        if st == .responding { bubble.begin(); view.setThinking(true) }
        if st != .responding { view.setThinking(false) }
        if st == .idle { view.set(emotion: .neutral); bubble.end(hideAfter: 4); presence.scheduleDismiss(after: Prefs.dismissAfter) }
        else { presence.summon() }          // 呼ばれた・話しかけた・声をかけに来た: 出てくる
    } }
    engine.onUserText = { print("あなた: \($0.isEmpty ? "（聞き取れませんでした）" : $0)") }
    engine.onEmotion = { e in print("  （表情: \(e.rawValue)）") }
    engine.onSpeech = { start, moras, e, text in ui {
        view.queueSpeech(start: start, moras: moras, emotion: e)
        bubble.add(text, emotion: e, after: max(0, (start - ContinuousClock.now).seconds), near: window)   // 声が鳴り始めるときに、その文を足す
    } }
    engine.onAssistantText = { text, interrupted in print("WhiteCUL: \(text.isEmpty ? "（応答なし）" : text)\(interrupted ? " …（割り込み）" : "")") }
    engine.onTiming = { print("  ⏱ \($0)") }
    engine.onInterrupt = { ui { view.stopSpeech(); bubble.end(hideAfter: 1.5) } }
    /// マイクが使えないとき（Mac mini など）は、話しかけられないが、声かけ（予定の前の知らせ）は動く。
    nonisolated(unsafe) var micOK = true
    let talk: @Sendable () -> Void = {
        if micOK { Task { await engine.toggle() } }
        else { ui { bubble.begin(); bubble.add("この Mac ではマイクが使えないので、話しかけられません。", emotion: .troubled, after: 0, near: window); bubble.end(hideAfter: 4) } }
    }
    view.onClick = { talk() }
    view.onDragBegan = { MainActor.assumeIsolated { presence.grabbed() } }
    view.onDragEnded = { MainActor.assumeIsolated { presence.dropped() } }
    NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in llamaChat?.stop() }       // 同梱の llama-server も止める
    // 予定の前に、こちらから声をかける（--remind-minutes N、0 でオフ。既定は 10 分前）
    let reminders = ReminderService(engine: engine, source: engine.schedule, leadMinutes: Int(opt("--remind-minutes") ?? "") ?? Prefs.remind ?? 10)
    // 右クリックで、大きさ・吹き出し・リマインド・書き込み先を変えるメニュー
    let settingsMenu = MainActor.assumeIsolated { SettingsMenu(view: view, bubble: bubble, engine: engine, reminders: reminders, presence: presence, edge: edgeSummon) }
    view.onContextMenu = { e in MainActor.assumeIsolated { settingsMenu.show(with: e, in: view) } }
    // どのアプリを使っていても、ホットキーで話し始め／送信／割り込み（既定 ⌃⇧Space。--hotkey ctrl+cmd+j などで変えられる）
    MainActor.assumeIsolated {
        presence.canDismiss = { engine.state == .idle }
        presence.shouldRestoreEmotion = { engine.state == .listening }
        presence.peekEnabled = Prefs.peek
        if Prefs.autoHide { presence.enabled = true; presence.startHidden() }
    }
    let hotSpec = opt("--hotkey") ?? ProcessInfo.processInfo.environment["AUN_HOTKEY"] ?? "ctrl+shift+space"
    if let parsed = GlobalHotKey.parse(hotSpec) {
        let hotKey = GlobalHotKey(keyCode: parsed.keyCode, modifiers: parsed.modifiers) { if Prefs.callHotkey { talk() } }
        print(hotKey == nil ? "ホットキー（\(hotSpec)）を登録できませんでした。他のアプリが使っているかもしれません。--hotkey で変えられます。" : "ホットキー: \(hotSpec) で、話し始め／送信／割り込み")
        hotKeyHolder = hotKey
    } else {
        print("ホットキーの指定を読めません: \(hotSpec)（例: ctrl+shift+space, cmd+shift+j, f5）")
    }
    Task {
        print("準備中…（音声認識モデル、LLM、相槌）")
        do { try await engine.setup() } catch { print(error.localizedDescription); exit(1) }
        if !(await engine.authorizeMic()) {
            micOK = false
            print("マイクが使えません（許可がないか、マイクがありません）。話しかけられませんが、予定の前の声かけは動きます。許可は、システム設定 > プライバシーとセキュリティ > マイク で。")
        }
        reminders.start()
        if let i = args.firstIndex(of: "--settings") { let pg = i + 1 < args.count ? Int(args[i + 1]) ?? 0 : 0; try? await Task.sleep(for: .seconds(2)); await MainActor.run { settingsMenu.openSettings(page: pg) } }
        if let q = opt("--ask") { try? await Task.sleep(for: .seconds(1)); engine.ask(q) }   // 確認用: 文字で 1 度だけ話しかける
        if let a = opt("--announce") { try? await Task.sleep(for: .seconds(1)); engine.announce("[通常]" + a) }   // 声かけの確認用: 起動時に 1 度だけ言う
        print("準備完了。キャラをクリックして話しかけてください（もう一度クリックで送信、応答中のクリックは割り込み）。")
    }
}
app.run()
