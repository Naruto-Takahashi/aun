import AppKit
import AunCore
import ServiceManagement

private final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// 設定ウィンドウの 1 ページ分の並べ方。上から順に、行を足していく。
@MainActor
private final class Form {
    let view = FlippedView(frame: NSRect(x: 0, y: 0, width: 440, height: 460))
    private var y: CGFloat = 22
    private var targets: [ClosureTarget] = []
    private let left: CGFloat = 24, width: CGFloat = 392

    private func label(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, color: NSColor = .labelColor, x: CGFloat, w: CGFloat, align: NSTextAlignment = .left) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = .systemFont(ofSize: size, weight: weight); l.textColor = color; l.alignment = align
        l.frame = NSRect(x: x, y: 0, width: w, height: size + 5)
        return l
    }
    private func hold(_ t: ClosureTarget) -> ClosureTarget { targets.append(t); return t }

    func header(_ text: String) {
        if y > 30 { y += 10 }
        let l = label(text, size: 11, weight: .semibold, color: .secondaryLabelColor, x: left, w: width)
        l.frame.origin.y = y; view.addSubview(l); y += 24
    }
    func toggle(_ title: String, hint: String? = nil, on: Bool, _ apply: @escaping (Bool) -> Void) {
        let b = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        b.state = on ? .on : .off
        let t = hold(ClosureTarget { apply(($0 as? NSButton)?.state == .on) })
        b.target = t; b.action = #selector(ClosureTarget.fire(_:))
        b.frame = NSRect(x: left, y: y, width: width, height: 20); view.addSubview(b); y += 24
        if let hint {
            let h = label(hint, size: 11, color: .secondaryLabelColor, x: left + 20, w: width - 20)
            h.frame.origin.y = y - 3; view.addSubview(h); y += 18
        }
        y += 6
    }
    func slider(_ title: String, value: Double, range: ClosedRange<Double>, format: @escaping (Double) -> String, apply: @escaping (Double) -> Void) {
        let name = label(title, x: left, w: 220); name.frame.origin.y = y
        let val = label(format(value), color: .secondaryLabelColor, x: left + 220, w: width - 220, align: .right); val.frame.origin.y = y
        let s = NSSlider(value: value, minValue: range.lowerBound, maxValue: range.upperBound, target: nil, action: nil)
        s.isContinuous = true
        let t = hold(ClosureTarget { c in let v = (c as! NSSlider).doubleValue; val.stringValue = format(v); apply(v) })
        s.target = t; s.action = #selector(ClosureTarget.fire(_:))
        s.frame = NSRect(x: left, y: y + 22, width: width, height: 20)
        view.addSubview(name); view.addSubview(val); view.addSubview(s); y += 54
    }
    func popup(_ title: String, items: [String], selected: Int, apply: @escaping (Int) -> Void) {
        let name = label(title, x: left, w: 180); name.frame.origin.y = y + 4
        let p = NSPopUpButton(frame: NSRect(x: left + 180, y: y, width: width - 180, height: 26), pullsDown: false)
        p.addItems(withTitles: items); p.selectItem(at: selected)
        let t = hold(ClosureTarget { apply(($0 as! NSPopUpButton).indexOfSelectedItem) })
        p.target = t; p.action = #selector(ClosureTarget.fire(_:))
        view.addSubview(name); view.addSubview(p); y += 40
    }
    func row(_ v: NSView, height: CGFloat) { v.frame.origin = NSPoint(x: 10, y: y); view.addSubview(v); y += height }
    func button(_ title: String, _ run: @escaping () -> Void) {
        let b = NSButton(title: title, target: nil, action: nil)
        let t = hold(ClosureTarget { _ in run() })
        b.target = t; b.action = #selector(ClosureTarget.fire(_:))
        b.frame = NSRect(x: left, y: y, width: 140, height: 28); view.addSubview(b); y += 36
    }
    func note(_ text: String) {
        let l = label(text, size: 11, color: .secondaryLabelColor, x: left, w: width)
        l.frame.origin.y = y; view.addSubview(l); y += 20
    }
}

/// 設定ウィンドウ。左でカテゴリを選び、右で設定する。変えるとすぐ反映して、保存する。
@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    private unowned let o: SettingsMenu
    private let window: NSWindow
    private let host = FlippedView(frame: NSRect(x: 150, y: 0, width: 440, height: 460))
    private var buttons: [NSButton] = []
    private var current = 0
    private let titles: [(String, String)] = [("表示", "textformat.size"), ("出入り", "arrow.left.and.right"), ("動き", "figure.walk"), ("予定", "calendar"), ("その他", "gearshape")]
    private var targets: [ClosureTarget] = []
    private var setup: SetupWindow?

    init(owner: SettingsMenu) {
        o = owner
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 590, height: 460), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        super.init()
        window.title = "aun の設定"; window.isReleasedWhenClosed = false; window.delegate = self
        let root = NSView(frame: window.contentRect(forFrameRect: window.frame))
        let side = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 150, height: 460))
        side.material = .sidebar; side.blendingMode = .behindWindow; side.state = .followsWindowActiveState
        root.addSubview(side); root.addSubview(host)
        for (i, t) in titles.enumerated() {
            let b = NSButton(title: "  " + t.0, target: nil, action: nil)
            b.image = NSImage(systemSymbolName: t.1, accessibilityDescription: t.0)
            b.imagePosition = .imageLeading; b.alignment = .left; b.isBordered = false
            b.font = .systemFont(ofSize: 13); b.wantsLayer = true; b.layer?.cornerRadius = 6
            b.frame = NSRect(x: 10, y: 460 - 50 - CGFloat(i) * 34, width: 130, height: 28)
            let tg = ClosureTarget { [weak self] _ in self?.select(i) }
            targets.append(tg); b.target = tg; b.action = #selector(ClosureTarget.fire(_:))
            side.addSubview(b); buttons.append(b)
        }
        window.contentView = root
    }

    func show(page: Int) {
        select(page)
        let scr = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let onRight = o.presence.characterMidX > scr.midX        // キャラと反対の側に出す
        window.setFrameOrigin(NSPoint(x: onRight ? scr.minX + 60 : scr.maxX - window.frame.width - 60, y: scr.midY - window.frame.height / 2))
        o.presence.menuOpen = true; o.presence.cancelDismiss()   // 開いている間は、引っ込まない
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        o.presence.menuOpen = false; o.presence.scheduleDismiss(after: 4)
    }

    private func select(_ i: Int) {
        current = i
        for (k, b) in buttons.enumerated() {
            b.layer?.backgroundColor = k == i ? NSColor.selectedContentBackgroundColor.withAlphaComponent(0.85).cgColor : nil
            b.contentTintColor = k == i ? .white : .labelColor
            b.attributedTitle = NSAttributedString(string: "  " + titles[k].0, attributes: [.foregroundColor: k == i ? NSColor.white : NSColor.labelColor, .font: NSFont.systemFont(ofSize: 13)])
        }
        host.subviews.forEach { $0.removeFromSuperview() }
        let f = Form()
        switch i {
        case 0: display(f)
        case 1: comings(f)
        case 2: motions(f)
        case 3: schedule(f)
        default: other(f)
        }
        host.addSubview(f.view)
    }

    private func display(_ f: Form) {
        f.header("キャラ")
        f.slider("大きさ", value: Double(o.view.frame.height), range: 300...900, format: { "\(Int($0 / 7.2))%" }) { [o] v in
            o.view.resize(toHeight: CGFloat(v)); o.bubble.follow(characterHeight: CGFloat(v)); Prefs.height = v
        }
        f.header("吹き出し")
        f.toggle("吹き出しを出す", hint: "話した内容を、文字でキャラの横に出します", on: o.bubble.enabled) { [o] on in o.bubble.enabled = on; Prefs.bubbleOn = on }
        f.slider("大きさ", value: Double(o.bubble.userScale), range: 0.6...1.8, format: { "\(Int($0 * 100))%" }) { [o] v in
            o.bubble.userScale = CGFloat(v); Prefs.bubbleScale = v
            if let w = o.view.window { o.bubble.sample(near: w) }
        }
        f.header("目")
        f.toggle("カーソルを目で追う", hint: "マウスを動かすと、そちらを見ます", on: Prefs.gazeFollow) { Prefs.gazeFollow = $0; gaze.enabled = $0 }
    }

    private func comings(_ f: Form) {
        f.header("出たり引っ込んだり")
        f.toggle("使わないときは引っ込む", hint: "オフにすると、ずっと出たままになります", on: o.presence.enabled) { [o] on in o.presence.setEnabled(on); Prefs.autoHide = on }
        f.slider("引っ込むまでの時間", value: Prefs.dismissAfter, range: 5...60, format: { "\(Int($0))秒" }) { Prefs.dismissAfter = $0 }
        f.toggle("ときどき様子を見に来る", hint: "引っ込んでいるとき、ふらっと顔を出します", on: o.presence.peekEnabled) { [o] on in o.presence.peekEnabled = on; Prefs.peek = on }
        f.slider("動きの速さ", value: o.presence.speed, range: 0.3...1.5, format: { $0 < 0.5 ? "とてもゆっくり" : $0 < 0.8 ? "ゆっくり" : $0 < 1.1 ? "ふつう" : "はやい" }) { [o] v in
            o.presence.speed = v; Prefs.motionSpeed = v
        }
        f.header("呼ぶ方法")
        f.toggle("画面の端にマウスを寄せる", on: o.edge.enabled) { [o] on in o.edge.enabled = on; Prefs.callEdge = on }
        f.toggle("ホットキー（⌃⇧Space）", on: Prefs.callHotkey) { Prefs.callHotkey = $0 }
    }

    private func motions(_ f: Form) {
        f.note("チェックを入れた動きだけを使います。「見る」で、その動きを見られます。")
        for (title, group) in [("登場", PetPresence.Motion.enters), ("退場", PetPresence.Motion.exits), ("様子を見に来る", PetPresence.Motion.peeks)] {
            f.header(title)
            for m in group {
                f.row(MotionRow(title: m.label, on: o.presence.isEnabled(m),
                                toggle: { [o] on in o.presence.setEnabled(m, on) },
                                play: { [o] in o.presence.preview(m) }), height: 24)
            }
        }
    }

    private func schedule(_ f: Form) {
        f.header("予定")
        let leads = [0, 5, 10, 15, 30]
        f.popup("予定の前に声をかける", items: leads.map { $0 == 0 ? "しない" : "\($0) 分前" }, selected: leads.firstIndex(of: o.reminders.leadMinutes) ?? 0) { [o] i in
            o.reminders.leadMinutes = leads[i]; Prefs.remind = leads[i]
        }
        let titles = o.engine.schedule.writableCalendarTitles()
        let cur = o.engine.schedule.preferredCalendar.flatMap { titles.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        f.popup("予定の書き込み先", items: ["おまかせ（Google を優先）"] + titles.map { $0.trimmingCharacters(in: .whitespaces) }, selected: cur) { [o] i in
            let name = i == 0 ? "" : titles[i - 1]
            o.engine.schedule.preferredCalendar = name.isEmpty ? nil : name
            Prefs.calendar = name
        }
    }

    private func other(_ f: Form) {
        f.header("起動")
        f.toggle("ログイン時に起動する", on: SMAppService.mainApp.status == .enabled) { on in
            do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
            catch { AunLog.write("ログイン時の起動の設定に失敗: \(error)") }
        }
        f.header("セットアップ")
        f.note("声と LLM の状態を見たり、取得したりできます。")
        f.button("セットアップを開く") { [weak self] in
            guard let self else { return }
            let su = SetupWindow(model: Prefs.llmModel) { relaunchApp() }
            self.setup = su; su.show()
        }
        f.header("会話の記憶")
        f.note("前の会話を覚えて、続きの話ができます。この Mac の中にだけ保存します。")
        f.button("記憶を消す") { [o] in o.engine.memory.forget() }
        f.header("終了")
        f.button("aun を終了") { NSApp.terminate(nil) }
    }
}
