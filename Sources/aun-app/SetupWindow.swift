import AppKit
import AunCore

/// 初期セットアップの画面。声と LLM が使える状態かを見せ、足りないものを、ここから取得する。
@MainActor
final class SetupWindow: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let model: String
    private let onReady: () -> Void
    private var installer: VoicevoxInstaller?
    private var pullTask: Task<Void, Never>?

    private let voiceStatus = NSTextField(labelWithString: "")
    private let voiceButton = NSButton(title: "", target: nil, action: nil)
    private let voiceBar = NSProgressIndicator()
    private let voiceNote = NSTextField(labelWithString: "")
    private let llmHeader = NSTextField(labelWithString: "")
    private let llmStatus = NSTextField(labelWithString: "")
    private let llmButton = NSButton(title: "", target: nil, action: nil)
    private let llmBar = NSProgressIndicator()
    private let llmNote = NSTextField(labelWithString: "")
    private let modelPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let deleteButton = NSButton(title: "削除", target: nil, action: nil)
    private let startButton = NSButton(title: "はじめる", target: nil, action: nil)
    private let switchButton = NSButton(title: "", target: nil, action: nil)
    private var targets: [ClosureTarget] = []
    private var timer: Timer?
    private var status = SetupStatus(voice: nil, ollamaRunning: false, modelInstalled: false)
    private var voiceBusy = false, llmBusy = false

    init(model: String, onReady: @escaping () -> Void) {
        self.model = model; self.onReady = onReady
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 360), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.title = "aun のセットアップ"; window.isReleasedWhenClosed = false; window.delegate = self
        build()
    }

    private func act(_ b: NSButton, _ f: @escaping () -> Void) {
        let t = ClosureTarget { _ in f() }; targets.append(t); b.target = t; b.action = #selector(ClosureTarget.fire(_:))
    }

    private func label(_ s: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .labelColor, y: CGFloat) -> NSTextField {
        let l = NSTextField(labelWithString: s); l.font = .systemFont(ofSize: size, weight: weight); l.textColor = color
        l.frame = NSRect(x: 28, y: y, width: 464, height: size + 6); return l
    }

    private func build() {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        v.addSubview(label("aun を使うための準備", size: 18, weight: .semibold, y: 316))
        v.addSubview(label("足りないものを、ここで用意します。取得は、ボタンを押したときだけです。", size: 12, color: .secondaryLabelColor, y: 292))

        // 声
        v.addSubview(label("声（VOICEVOX）", size: 13, weight: .semibold, y: 252))
        voiceStatus.frame = NSRect(x: 28, y: 228, width: 300, height: 20); voiceStatus.font = .systemFont(ofSize: 13); v.addSubview(voiceStatus)
        voiceButton.frame = NSRect(x: 312, y: 224, width: 180, height: 28); v.addSubview(voiceButton)
        voiceBar.frame = NSRect(x: 28, y: 208, width: 464, height: 10); voiceBar.style = .bar; voiceBar.isHidden = true; v.addSubview(voiceBar)
        voiceNote.frame = NSRect(x: 28, y: 186, width: 464, height: 18); voiceNote.font = .systemFont(ofSize: 11); voiceNote.textColor = .secondaryLabelColor
        voiceNote.lineBreakMode = .byTruncatingTail; v.addSubview(voiceNote)

        // LLM
        llmHeader.frame = NSRect(x: 28, y: 142, width: 464, height: 19); llmHeader.font = .systemFont(ofSize: 13, weight: .semibold); v.addSubview(llmHeader)
        modelPopup.frame = NSRect(x: 176, y: 140, width: 246, height: 24); modelPopup.font = .systemFont(ofSize: 12); v.addSubview(modelPopup)
        deleteButton.frame = NSRect(x: 428, y: 140, width: 64, height: 24); deleteButton.bezelStyle = .rounded; deleteButton.font = .systemFont(ofSize: 12); v.addSubview(deleteButton)
        act(modelPopup) { [weak self] in self?.pickModel() }
        act(deleteButton) { [weak self] in self?.deleteModel() }
        llmStatus.frame = NSRect(x: 28, y: 118, width: 300, height: 20); llmStatus.font = .systemFont(ofSize: 13); v.addSubview(llmStatus)
        llmButton.frame = NSRect(x: 312, y: 114, width: 180, height: 28); v.addSubview(llmButton)
        llmBar.frame = NSRect(x: 28, y: 98, width: 464, height: 10); llmBar.style = .bar; llmBar.isHidden = true; v.addSubview(llmBar)
        llmNote.frame = NSRect(x: 28, y: 76, width: 464, height: 18); llmNote.font = .systemFont(ofSize: 11); llmNote.textColor = .secondaryLabelColor
        llmNote.lineBreakMode = .byTruncatingTail; v.addSubview(llmNote)

        v.addSubview(label("マイクとカレンダーの許可は、最初に使うときに、macOS がたずねます。", size: 11, color: .secondaryLabelColor, y: 44))
        startButton.frame = NSRect(x: 372, y: 12, width: 120, height: 30); startButton.bezelStyle = .rounded; startButton.keyEquivalent = "\r"
        v.addSubview(startButton)
        act(voiceButton) { [weak self] in self?.voiceAction() }
        act(llmButton) { [weak self] in self?.llmAction() }
        switchButton.frame = NSRect(x: 24, y: 14, width: 330, height: 24); switchButton.isBordered = false
        switchButton.alignment = .left; switchButton.font = .systemFont(ofSize: 11); switchButton.contentTintColor = .linkColor
        v.addSubview(switchButton)
        act(switchButton) { [weak self] in
            Prefs.llmBackend = Prefs.useLlama ? "ollama" : "llama"
            self?.llmNote.stringValue = ""; self?.refresh()
        }
        act(startButton) { [weak self] in self?.finish() }
        window.contentView = v
    }

    func show() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        window.center(); NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
    }

    /// 見た目の確認用: 画面に出さずに、いまの内容を PNG に書く。
    func snapshot(to url: URL) {
        guard let v = window.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.appearance = NSAppearance(named: .aqua)
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// 初回の起動で、用意ができないまま閉じたら、終了する（キャラが出ないので）。
    var quitIfNotReady = false
    func windowWillClose(_ notification: Notification) { timer?.invalidate(); if quitIfNotReady && !status.ready { NSApp.terminate(nil) } }

    private func refresh() {
        Task {
            let s = Prefs.useLlama ? await SetupStatus.check(llama: Prefs.llamaModel) : await SetupStatus.check(model: model)
            await MainActor.run { status = s; render() }
        }
    }

    private func render() {
        // 声
        switch status.voice {
        case .core?: voiceStatus.stringValue = "✓ 使えます（取得済みの声）"; voiceButton.isHidden = true
        case .engine?: voiceStatus.stringValue = "✓ 使えます（VOICEVOX アプリの声）"; voiceButton.isHidden = true
        case nil:
            voiceButton.isHidden = false
            if voiceBusy { voiceStatus.stringValue = "取得しています…"; voiceButton.title = "中止" }
            else if FileManager.default.fileExists(atPath: "/Applications/VOICEVOX.app") {
                voiceStatus.stringValue = "VOICEVOX アプリが入っています"; voiceButton.title = "VOICEVOX を起動"
                voiceNote.stringValue = "起動すると、その声を使います。使わない場合は、声を取得することもできます。"
            } else { voiceStatus.stringValue = "声がありません"; voiceButton.title = "声を取得（約\(VoicevoxInstaller.approxSizeMB)MB）" }
        }
        // LLM
        llmHeader.stringValue = Prefs.useLlama ? "頭脳（aun の LLM）" : "頭脳（Ollama とモデル）"
        renderModelPicker()
        switchButton.title = Prefs.useLlama ? "Ollama を使う（別に入れたものを使います）" : "Ollama なしで、aun だけで動かす"
        if Prefs.useLlama {
            let m = Prefs.llamaModel
            if status.ollamaRunning && status.modelInstalled { llmStatus.stringValue = "✓ 使えます（\(m.label)）"; llmButton.isHidden = true }
            else {
                llmButton.isHidden = false
                if llmBusy { llmStatus.stringValue = "取得しています…"; llmButton.title = "中止" }
                else {
                    llmStatus.stringValue = "aun の LLM がありません"
                    let mb = (status.ollamaRunning ? 0 : Double(LlamaRuntime.approxRuntimeMB)) + (status.modelInstalled ? 0 : m.sizeGB * 1024)
                    llmButton.title = "取得（約\(mb >= 1024 ? String(format: "%.1fGB", mb / 1024) : String(format: "%.0fMB", mb))）"
                    llmNote.stringValue = "この Mac のおすすめは \(LlamaRuntime.recommended().label) です。"
                }
            }
        } else {
            let rec = OllamaSetup.recommendedModel()
            if status.ollamaRunning && status.modelInstalled { llmStatus.stringValue = "✓ 使えます（\(model)）"; llmButton.isHidden = true }
            else {
                llmButton.isHidden = false
                if llmBusy { llmStatus.stringValue = "モデルを取得しています…"; llmButton.title = "中止" }
                else if !status.ollamaRunning {
                    if OllamaSetup.isInstalled { llmStatus.stringValue = "Ollama が動いていません"; llmButton.title = "Ollama を起動" }
                    else { llmStatus.stringValue = "Ollama がありません"; llmButton.title = "Ollama を入手" }
                } else {
                    llmStatus.stringValue = "モデル（\(model)）がありません"
                    llmButton.title = "モデルを取得（約\(String(format: "%.1f", model == rec.name ? rec.sizeGB : 5.2))GB）"
                }
                if !llmBusy { llmNote.stringValue = "この Mac のおすすめは \(rec.name)（約\(String(format: "%.1f", rec.sizeGB))GB）です。" }
            }
        }
        startButton.isEnabled = status.ready
        if quitIfNotReady && status.ready && !voiceBusy && !llmBusy { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in if self?.status.ready == true { self?.finish() } } }   // 初回の起動で、用意ができたら、そのまま始める
    }

    // MARK: モデルの選び方

    private func renderModelPicker() {
        let show = Prefs.useLlama
        modelPopup.isHidden = !show; deleteButton.isHidden = !show
        guard show else { return }
        let titles = LlamaRuntime.models.map { "\($0.label)\(LlamaRuntime.modelInstalled($0) ? " ✓" : "")" }
        if titles != modelPopup.itemTitles {          // 2 秒ごとの更新で、開いている一覧を壊さない
            modelPopup.removeAllItems(); modelPopup.addItems(withTitles: titles)
        }
        modelPopup.selectItem(at: LlamaRuntime.models.firstIndex(of: Prefs.llamaModel) ?? 0)
        modelPopup.isEnabled = !llmBusy
        deleteButton.isEnabled = !llmBusy && LlamaRuntime.modelInstalled(Prefs.llamaModel)
    }

    private func pickModel() {
        let i = modelPopup.indexOfSelectedItem
        guard LlamaRuntime.models.indices.contains(i) else { return }
        Prefs.llamaModelID = LlamaRuntime.models[i].id
        llmNote.stringValue = ""; refresh()
    }

    private func deleteModel() {
        let m = Prefs.llamaModel
        let a = NSAlert()
        a.messageText = "\(m.label) を削除しますか？"
        a.informativeText = "約\(String(format: "%.1f", m.sizeGB))GB を空けます。また使うときは、取得し直します。"
        a.addButton(withTitle: "削除"); a.addButton(withTitle: "やめる")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        try? FileManager.default.removeItem(at: LlamaRuntime.modelURL(m))
        refresh()
    }

    // MARK: 声

    private func voiceAction() {
        if voiceBusy { installer?.cancel(); return }
        if status.voice == nil, FileManager.default.fileExists(atPath: "/Applications/VOICEVOX.app") {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/VOICEVOX.app"))
            voiceNote.stringValue = "VOICEVOX が起動するのを待っています…"
            return
        }
        voiceBusy = true; voiceBar.isHidden = false; voiceBar.isIndeterminate = true; voiceBar.startAnimation(nil); render()
        let inst = VoicevoxInstaller(); installer = inst
        Task {
            do {
                try await inst.install(consent: { [weak self] terms in await self?.askTerms(terms) ?? false },
                                       progress: { [weak self] line in DispatchQueue.main.async { self?.voiceNote.stringValue = String(line.prefix(80)) } })
            } catch {
                await MainActor.run { voiceNote.stringValue = error.localizedDescription }
            }
            await MainActor.run { voiceBusy = false; voiceBar.stopAnimation(nil); voiceBar.isHidden = true; installer = nil; refresh() }
        }
    }

    /// 利用規約の文面を見せ、同意するかをたずねる。
    private func askTerms(_ text: String) async -> Bool {
        await MainActor.run {
            let a = NSAlert()
            a.messageText = "利用規約への同意"
            a.informativeText = "声（VOICEVOX）の利用規約です。同意すると、取得を続けます。"
            let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 280))
            tv.string = text; tv.isEditable = false; tv.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            let sc = NSScrollView(frame: tv.frame); sc.documentView = tv; sc.hasVerticalScroller = true
            a.accessoryView = sc
            a.addButton(withTitle: "同意して取得する"); a.addButton(withTitle: "同意しない")
            return a.runModal() == .alertFirstButtonReturn
        }
    }

    // MARK: LLM

    private func llmAction() {
        if llmBusy { pullTask?.cancel(); return }
        if Prefs.useLlama { llamaAction(); return }
        if !status.ollamaRunning {
            if OllamaSetup.isInstalled { NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Ollama.app")); llmNote.stringValue = "Ollama が起動するのを待っています…" }
            else { NSWorkspace.shared.open(OllamaSetup.downloadPage); llmNote.stringValue = "入れたら、この画面に戻ってください。自動で見つけます。" }
            return
        }
        llmBusy = true; llmBar.isHidden = false; llmBar.isIndeterminate = false; llmBar.minValue = 0; llmBar.maxValue = 1; llmBar.doubleValue = 0; render()
        let m = model
        pullTask = Task {
            do {
                try await OllamaSetup.pull(model: m) { frac, st in
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        if let f = frac { self.llmBar.isIndeterminate = false; self.llmBar.doubleValue = f; self.llmNote.stringValue = "\(st)  \(Int(f * 100))%" }
                        else { self.llmNote.stringValue = st }
                    }
                }
            } catch { await MainActor.run { llmNote.stringValue = error.localizedDescription } }
            await MainActor.run { llmBusy = false; llmBar.isHidden = true; refresh() }
        }
    }

    private func llamaAction() {
        llmBusy = true; llmBar.isHidden = false; llmBar.isIndeterminate = false; llmBar.minValue = 0; llmBar.maxValue = 1; llmBar.doubleValue = 0; render()
        let m = Prefs.llamaModel
        let needRuntime = !LlamaRuntime.runtimeInstalled, needModel = !LlamaRuntime.modelInstalled(m)
        pullTask = Task {
            func show(_ what: String, _ f: Double) { DispatchQueue.main.async { [weak self] in self?.llmBar.doubleValue = f; self?.llmNote.stringValue = "\(what)  \(Int(f * 100))%" } }
            do {
                if needRuntime { try await LlamaRuntime.installRuntime { show("llama-server を取得中", $0) } }
                if needModel { try await LlamaRuntime.installModel(m) { show("\(m.label) を取得中", $0) } }
            } catch is CancellationError { await MainActor.run { llmNote.stringValue = "中止しました（続きから再開できます）" } }
            catch { await MainActor.run { llmNote.stringValue = error.localizedDescription } }
            await MainActor.run { llmBusy = false; llmBar.isHidden = true; refresh() }
        }
    }

    private var finished = false
    private func finish() {
        guard !finished else { return }
        finished = true
        timer?.invalidate()
        window.close()
        onReady()
    }
}


/// 用意ができたので、aun を起動し直す。
@MainActor func relaunchApp() {
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-n", Bundle.main.bundlePath]
    try? p.run(); NSApp.terminate(nil)
}
