import AppKit
import AunCore

/// 設定（UserDefaults に保存する。コマンドラインの指定は、保存された値より優先しない: 起動時の初期値として使う）。
enum Prefs {
    private static let d = UserDefaults.standard
    static var height: Double? { get { d.object(forKey: "height") as? Double } set { d.set(newValue, forKey: "height") } }
    static var bubbleScale: Double { get { d.object(forKey: "bubbleScale") as? Double ?? 1 } set { d.set(newValue, forKey: "bubbleScale") } }
    static var bubbleOn: Bool { get { d.object(forKey: "bubbleOn") as? Bool ?? true } set { d.set(newValue, forKey: "bubbleOn") } }
    static var remind: Int? { get { d.object(forKey: "remind") as? Int } set { d.set(newValue, forKey: "remind") } }
    static var autoHide: Bool { get { d.object(forKey: "autoHide") as? Bool ?? false } set { d.set(newValue, forKey: "autoHide") } }
    static var callHotkey: Bool { get { d.object(forKey: "callHotkey") as? Bool ?? true } set { d.set(newValue, forKey: "callHotkey") } }
    static var callEdge: Bool { get { d.object(forKey: "callEdge") as? Bool ?? true } set { d.set(newValue, forKey: "callEdge") } }
    static var motionSpeed: Double { get { d.object(forKey: "motionSpeed") as? Double ?? 0.6 } set { d.set(newValue, forKey: "motionSpeed") } }
    static var gazeFollow: Bool { get { d.object(forKey: "gazeFollow") as? Bool ?? true } set { d.set(newValue, forKey: "gazeFollow") } }
    /// 話し終わってから、引っ込むまでの秒数。
    static var dismissAfter: Double { get { d.object(forKey: "dismissAfter") as? Double ?? 20 } set { d.set(newValue, forKey: "dismissAfter") } }
    static var peek: Bool { get { d.object(forKey: "peek") as? Bool ?? true } set { d.set(newValue, forKey: "peek") } }
    /// 使わない動き（動きの名前の集まり）。
    static var disabledMotions: Set<String> { get { Set(d.stringArray(forKey: "disabledMotions") ?? []) } set { d.set(Array(newValue).sorted(), forKey: "disabledMotions") } }
    /// 会話に使うモデル（セットアップで選んだもの。未設定なら、この Mac に合うもの）。
    static var llmModel: String { get { d.string(forKey: "llmModel") ?? OllamaSetup.recommendedModel().name } set { d.set(newValue, forKey: "llmModel") } }
    /// LLM の動かし方: "llama"（aun が取得する llama-server。既定）か "ollama"（別に入れた Ollama）。
    static var llmBackend: String { get { d.string(forKey: "llmBackend") ?? "llama" } set { d.set(newValue, forKey: "llmBackend") } }
    static var llmBackendChosen: Bool { d.object(forKey: "llmBackend") != nil }
    static var useLlama: Bool { llmBackend == "llama" }
    static var llamaModelID: String { get { d.string(forKey: "llamaModel") ?? LlamaRuntime.recommended().id } set { d.set(newValue, forKey: "llamaModel") } }
    static var llamaModel: LlamaRuntime.Model { LlamaRuntime.models.first { $0.id == llamaModelID } ?? LlamaRuntime.recommended() }
    static var calendar: String? { get { d.string(forKey: "calendar") } set { d.set(newValue, forKey: "calendar") } }
}

/// 右クリックのメニューと、メニューバーのアイコン。設定は、設定ウィンドウで行う。
@MainActor
final class SettingsMenu: NSObject {
    let view: CharacterView
    let bubble: BubbleController
    let engine: TalkEngine
    let reminders: ReminderService
    let presence: PetPresence
    let edge: EdgeSummon
    private var statusItem: NSStatusItem?
    private lazy var settingsWindow = SettingsWindow(owner: self)

    init(view: CharacterView, bubble: BubbleController, engine: TalkEngine, reminders: ReminderService, presence: PetPresence, edge: EdgeSummon) {
        self.edge = edge; self.presence = presence; self.view = view; self.bubble = bubble; self.engine = engine; self.reminders = reminders
        super.init()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "bubble.left.fill", accessibilityDescription: "aun")
        item.menu = simpleMenu()
        statusItem = item
    }

    func show(with event: NSEvent, in nsview: NSView) {
        presence.cancelDismiss(); presence.menuOpen = true
        NSMenu.popUpContextMenu(simpleMenu(), with: event, for: nsview)        // 閉じるまで戻らない
        presence.menuOpen = false
        presence.scheduleDismiss(after: 4)
    }

    private func simpleMenu() -> NSMenu {
        let menu = NSMenu()
        let st = NSMenuItem(title: "設定…", action: #selector(openSettingsDefault), keyEquivalent: ",")
        st.target = self; menu.addItem(st)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "aun を終了", action: #selector(quit), keyEquivalent: "q")
        quit.target = self; menu.addItem(quit)
        return menu
    }

    @objc private func openSettingsDefault() { settingsWindow.show(page: 0) }
    func openSettings(page: Int) { settingsWindow.show(page: page) }
    @objc private func quit() { NSApp.terminate(nil) }
}

/// ボタンや値の変更を、クロージャで受ける。
final class ClosureTarget: NSObject {
    let run: (NSControl) -> Void
    init(_ run: @escaping (NSControl) -> Void) { self.run = run }
    @MainActor @objc func fire(_ sender: NSControl) { run(sender) }
}

/// 動きを選ぶ 1 行: 使う（チェック）と、見る（▶）。
final class MotionRow: NSView {
    private let check: NSButton, play: NSButton
    private let onToggle: (Bool) -> Void, onPlay: () -> Void
    init(title: String, on: Bool, toggle: @escaping (Bool) -> Void, play: @escaping () -> Void) {
        onToggle = toggle; onPlay = play
        check = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        self.play = NSButton(title: "見る", target: nil, action: nil)
        super.init(frame: NSRect(x: 0, y: 0, width: 420, height: 24))
        check.state = on ? .on : .off
        check.target = self; check.action = #selector(toggled)
        check.frame = NSRect(x: 14, y: 2, width: 290, height: 20)
        self.play.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "見る")
        self.play.imagePosition = .imageLeading
        self.play.bezelStyle = .inline; self.play.controlSize = .small
        self.play.target = self; self.play.action = #selector(played)
        self.play.frame = NSRect(x: 340, y: 2, width: 60, height: 20)
        addSubview(check); addSubview(self.play)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { false }
    @objc private func toggled() { onToggle(check.state == .on) }
    @objc private func played() { onPlay() }
}
