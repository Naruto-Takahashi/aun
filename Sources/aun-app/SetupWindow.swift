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
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.title = "aun の準備"; window.isReleasedWhenClosed = false; window.delegate = self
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
        let H: CGFloat = 300
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: H))
        v.addSubview(label("aun の準備", size: 18, weight: .semibold, y: 252))

        // 声
        v.addSubview(label("声", size: 13, weight: .semibold, y: 206))
        voiceStatus.frame = NSRect(x: 110, y: 206, width: 220, height: 20); voiceStatus.font = .systemFont(ofSize: 13); v.addSubview(voiceStatus)
        voiceButton.frame = NSRect(x: 340, y: 202, width: 152, height: 28); v.addSubview(voiceButton)
        voiceBar.frame = NSRect(x: 110, y: 188, width: 382, height: 10); voiceBar.style = .bar; voiceBar.isHidden = true; v.addSubview(voiceBar)
        voiceNote.frame = NSRect(x: 110, y: 168, width: 382, height: 16); voiceNote.font = .systemFont(ofSize: 11); voiceNote.textColor = .secondaryLabelColor
        voiceNote.lineBreakMode = .byTruncatingTail; v.addSubview(voiceNote)

        // 会話の AI
        llmHeader.frame = NSRect(x: 28, y: 116, width: 80, height: 19); llmHeader.font = .systemFont(ofSize: 13, weight: .semibold); v.addSubview(llmHeader)
        modelPopup.frame = NSRect(x: 106, y: 112, width: 300, height: 26); modelPopup.font = .systemFont(ofSize: 12); v.addSubview(modelPopup)
        deleteButton.frame = NSRect(x: 414, y: 112, width: 78, height: 26); deleteButton.bezelStyle = .rounded; deleteButton.font = .systemFont(ofSize: 12); v.addSubview(deleteButton)
        act(modelPopup) { [weak self] in self?.pickModel() }
        act(deleteButton) { [weak self] in self?.deleteModel() }
        llmStatus.frame = NSRect(x: 110, y: 78, width: 220, height: 20); llmStatus.font = .systemFont(ofSize: 13); v.addSubview(llmStatus)
        llmButton.frame = NSRect(x: 340, y: 74, width: 152, height: 28); v.addSubview(llmButton)
        llmBar.frame = NSRect(x: 110, y: 60, width: 382, height: 10); llmBar.style = .bar; llmBar.isHidden = true; v.addSubview(llmBar)
        llmNote.frame = NSRect(x: 110, y: 42, width: 382, height: 16); llmNote.font = .systemFont(ofSize: 11); llmNote.textColor = .secondaryLabelColor
        llmNote.lineBreakMode = .byTruncatingTail; v.addSubview(llmNote)

        startButton.frame = NSRect(x: 392, y: 8, width: 100, height: 30); startButton.bezelStyle = .rounded; startButton.keyEquivalent = "\r"
        v.addSubview(startButton)
        act(voiceButton) { [weak self] in self?.voiceAction() }
        act(llmButton) { [weak self] in self?.llmAction() }
        switchButton.frame = NSRect(x: 24, y: 12, width: 300, height: 24); switchButton.isBordered = false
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
        case .core?: voiceStatus.stringValue = "✓ 使えます"; voiceButton.isHidden = true
        case .engine?: voiceStatus.stringValue = "✓ 使えます"; voiceButton.isHidden = true
        case nil:
            voiceButton.isHidden = false
            if voiceBusy { voiceStatus.stringValue = "取得中…"; voiceButton.title = "中止" }
            else if FileManager.default.fileExists(atPath: "/Applications/VOICEVOX.app") {
                voiceStatus.stringValue = "VOICEVOX が入っています"; voiceButton.title = "起動する"
                            } else { voiceStatus.stringValue = "まだありません"; voiceButton.title = "取得（約\(VoicevoxInstaller.approxSizeMB)MB）" }
        }
        // LLM
        llmHeader.stringValue = "会話"
        renderModelPicker()
        switchButton.title = Prefs.useLlama ? "Ollama を使う" : "aun 内蔵を使う"
        if Prefs.useLlama {
            let m = Prefs.llamaModel
            if status.ollamaRunning && status.modelInstalled { llmStatus.stringValue = "✓ 使えます"; llmButton.isHidden = true }
            else {
                llmButton.isHidden = false
                if llmBusy { llmStatus.stringValue = "取得中…"; llmButton.title = "中止" }
                else {
                    llmStatus.stringValue = "まだありません"
                    let mb = (status.ollamaRunning ? 0 : Double(LlamaRuntime.approxRuntimeMB)) + (status.modelInstalled ? 0 : m.sizeGB * 1024)
                    llmButton.title = "取得（約\(mb >= 1024 ? String(format: "%.1fGB", mb / 1024) : String(format: "%.0fMB", mb))）"
                }
            }
        } else {
            let rec = OllamaSetup.recommendedModel()
            if status.ollamaRunning && status.modelInstalled { llmStatus.stringValue = "✓ 使えます（\(model)）"; llmButton.isHidden = true }
            else {
                llmButton.isHidden = false
                if llmBusy { llmStatus.stringValue = "取得中…"; llmButton.title = "中止" }
                else if !status.ollamaRunning {
                    if OllamaSetup.isInstalled { llmStatus.stringValue = "Ollama が動いていません"; llmButton.title = "Ollama を起動" }
                    else { llmStatus.stringValue = "Ollama がありません"; llmButton.title = "Ollama を入手" }
                } else {
                    llmStatus.stringValue = "モデルがありません"
                    llmButton.title = "取得（約\(String(format: "%.1f", model == rec.name ? rec.sizeGB : 5.2))GB）"
                }
                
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
            voiceNote.stringValue = "起動を待っています…"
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
            if OllamaSetup.isInstalled { NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Ollama.app")); llmNote.stringValue = "起動を待っています…" }
            else { NSWorkspace.shared.open(OllamaSetup.downloadPage); llmNote.stringValue = "入れたら、ここに戻ってください" }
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
