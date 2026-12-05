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
    static var peek: Bool { get { d.object(forKey: "peek") as? Bool ?? true } set { d.set(newValue, forKey: "peek") } }
    /// 使わない動き（動きの名前の集まり）。
    static var disabledMotions: Set<String> { get { Set(d.stringArray(forKey: "disabledMotions") ?? []) } set { d.set(Array(newValue).sorted(), forKey: "disabledMotions") } }
    static var calendar: String? { get { d.string(forKey: "calendar") } set { d.set(newValue, forKey: "calendar") } }
}

/// キャラを右クリックしたときのメニュー。変えるとすぐ反映して、保存する。
@MainActor
final class SettingsMenu: NSObject {
    let view: CharacterView
    let bubble: BubbleController
    let engine: TalkEngine
    let reminders: ReminderService
    let presence: PetPresence
    let edge: EdgeSummon
    let heightRange: ClosedRange<Double> = 300...900
    private var sliderLabels: [NSSlider: (NSTextField, (Double) -> String)] = [:]

    init(view: CharacterView, bubble: BubbleController, engine: TalkEngine, reminders: ReminderService, presence: PetPresence, edge: EdgeSummon) {
        self.edge = edge; self.presence = presence; self.view = view; self.bubble = bubble; self.engine = engine; self.reminders = reminders
    }

    func show(with event: NSEvent, in nsview: NSView) {
        presence.cancelDismiss(); presence.menuOpen = true
        NSMenu.popUpContextMenu(build(), with: event, for: nsview)        // 閉じるまで戻らない
        presence.menuOpen = false
        presence.scheduleDismiss(after: 4)
    }

    private func build() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        menu.addItem(sliderItem("キャラの大きさ", value: Double(view.frame.height), range: heightRange, format: { "\(Int($0 / 7.2))%" }) { [self] v in
            view.resize(toHeight: CGFloat(v)); bubble.follow(characterHeight: CGFloat(v)); Prefs.height = v
        })
        menu.addItem(.separator())

        let hideItem = NSMenuItem(title: "必要なときだけ出る", action: #selector(toggleAutoHide), keyEquivalent: "")
        hideItem.target = self; hideItem.state = presence.enabled ? .on : .off
        menu.addItem(hideItem)
        menu.addItem(sliderItem("動きの速さ", value: presence.speed, range: 0.3...1.5, format: { $0 < 0.5 ? "とてもゆっくり" : $0 < 0.8 ? "ゆっくり" : $0 < 1.1 ? "ふつう" : "はやい" }) { [self] v in
            presence.speed = v; Prefs.motionSpeed = v
        })
        let call = NSMenuItem(title: "キャラを呼ぶ方法", action: nil, keyEquivalent: "")
        let csub2 = NSMenu()
        let ed = NSMenuItem(title: "画面の端にマウスを寄せる", action: #selector(toggleEdge), keyEquivalent: "")
        ed.target = self; ed.state = edge.enabled ? .on : .off; csub2.addItem(ed)
        let hk = NSMenuItem(title: "ホットキー（⌃⇧Space）", action: #selector(toggleHotkey), keyEquivalent: "")
        hk.target = self; hk.state = Prefs.callHotkey ? .on : .off; csub2.addItem(hk)
        call.submenu = csub2; menu.addItem(call)
        let peekItem = NSMenuItem(title: "ときどき様子を見に来る", action: #selector(togglePeek), keyEquivalent: "")
        peekItem.target = self; peekItem.state = presence.peekEnabled ? .on : .off
        menu.addItem(peekItem)
        let peekNow = NSMenuItem(title: "様子を見に来る動きを見る", action: #selector(previewPeek), keyEquivalent: "")
        peekNow.target = self
        menu.addItem(peekNow)
        let prev = NSMenuItem(title: "登場と退場を見る", action: #selector(previewMotion), keyEquivalent: "")
        prev.target = self
        menu.addItem(prev)
        let mo = NSMenuItem(title: "使う動き…", action: #selector(openMotionPanel), keyEquivalent: "")
        mo.target = self; menu.addItem(mo)
        menu.addItem(.separator())

        let bubbleOn = NSMenuItem(title: "吹き出しを出す", action: #selector(toggleBubble), keyEquivalent: "")
        bubbleOn.target = self; bubbleOn.state = bubble.enabled ? .on : .off
        menu.addItem(bubbleOn)
        menu.addItem(sliderItem("吹き出しの大きさ", value: Double(bubble.userScale), range: 0.6...1.8, format: { "\(Int($0 * 100))%" }) { [self] v in
            bubble.userScale = CGFloat(v); Prefs.bubbleScale = v
            if let w = view.window { bubble.sample(near: w) }
        })
        menu.addItem(.separator())

        let remind = NSMenuItem(title: "予定の前に声をかける", action: nil, keyEquivalent: "")
        let rsub = NSMenu()
        for m in [0, 5, 10, 15, 30] {
            let it = NSMenuItem(title: m == 0 ? "しない" : "\(m) 分前", action: #selector(pickRemind(_:)), keyEquivalent: "")
            it.target = self; it.tag = m; it.state = reminders.leadMinutes == m ? .on : .off
            rsub.addItem(it)
        }
        remind.submenu = rsub; menu.addItem(remind)

        let cal = NSMenuItem(title: "予定の書き込み先", action: nil, keyEquivalent: "")
        let csub = NSMenu()
        let auto = NSMenuItem(title: "おまかせ（Google を優先）", action: #selector(pickCalendar(_:)), keyEquivalent: "")
        auto.target = self; auto.representedObject = ""; auto.state = engine.schedule.preferredCalendar == nil ? .on : .off
        csub.addItem(auto)
        for t in engine.schedule.writableCalendarTitles() {
            let it = NSMenuItem(title: t.trimmingCharacters(in: .whitespaces), action: #selector(pickCalendar(_:)), keyEquivalent: "")
            it.target = self; it.representedObject = t; it.state = engine.schedule.preferredCalendar == t ? .on : .off
            csub.addItem(it)
        }
        cal.submenu = csub; menu.addItem(cal)
        menu.addItem(.separator())

        let quit = NSMenuItem(title: "aun を終了", action: #selector(quit), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)
        return menu
    }

    /// 「名前  値」の 1 行と、その下のスライダー。スライダーを動かしている間も、メニューは開いたまま、すぐ反映される。
    private func sliderItem(_ title: String, value: Double, range: ClosedRange<Double>, format: @escaping (Double) -> String, apply: @escaping (Double) -> Void) -> NSMenuItem {
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 50))
        let name = NSTextField(labelWithString: title); name.font = .menuFont(ofSize: 13); name.frame = NSRect(x: 14, y: 28, width: 150, height: 16)
        let val = NSTextField(labelWithString: format(value)); val.font = .menuFont(ofSize: 12); val.textColor = .secondaryLabelColor
        val.alignment = .right; val.frame = NSRect(x: 150, y: 28, width: 76, height: 16)
        let s = NSSlider(value: value, minValue: range.lowerBound, maxValue: range.upperBound, target: nil, action: nil)
        s.frame = NSRect(x: 14, y: 6, width: 212, height: 20)
        s.isContinuous = true
        let h = SliderHandler(label: val, format: format, apply: apply)
        s.target = h; s.action = #selector(SliderHandler.changed(_:))
        objc_setAssociatedObject(s, "h", h, .OBJC_ASSOCIATION_RETAIN)
        box.addSubview(name); box.addSubview(val); box.addSubview(s)
        let item = NSMenuItem(); item.view = box
        return item
    }

    @objc private func toggleEdge() { edge.enabled.toggle(); Prefs.callEdge = edge.enabled }
    @objc private func toggleHotkey() { Prefs.callHotkey.toggle() }
    @objc private func togglePeek() { presence.peekEnabled.toggle(); Prefs.peek = presence.peekEnabled }
    @objc private func previewPeek() { presence.previewPeek() }
    @objc private func toggleAutoHide() { presence.setEnabled(!presence.enabled); Prefs.autoHide = presence.enabled }
    private var motionPanel: NSPanel?
    /// 動きを選ぶ小さなウィンドウ。メニューと違って、キャラの動きについてこないので、動きを見ながら選べる。
    @objc func openMotionPanel() {
        if let p = motionPanel { place(p); p.orderFrontRegardless(); return }
        // 配置は、枠を直に決める（行の高さが決まっているので、自動配置は使わない）
        let groups = [("登場", PetPresence.Motion.enters), ("退場", PetPresence.Motion.exits), ("様子を見に来る", PetPresence.Motion.peeks)]
        let rowH: CGFloat = 24, headH: CGFloat = 24, gap: CGFloat = 6, pad: CGFloat = 10
        let total = pad * 2 + groups.reduce(CGFloat(0)) { $0 + headH + CGFloat($1.1.count) * rowH + gap } - gap
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: total))
        var y = total - pad
        for (title, group) in groups {
            y -= headH
            let h = NSTextField(labelWithString: title); h.font = .boldSystemFont(ofSize: 11); h.textColor = .secondaryLabelColor
            h.frame = NSRect(x: 14, y: y + 4, width: 200, height: 16); content.addSubview(h)
            for m in group {
                y -= rowH
                let row = MotionRow(title: m.label, on: presence.isEnabled(m),
                                    toggle: { [presence] on in presence.setEnabled(m, on) },
                                    play: { [presence] in presence.preview(m) })
                row.frame.origin = NSPoint(x: 0, y: y); content.addSubview(row)
            }
            y -= gap
        }
        let panel = NSPanel(contentRect: content.frame, styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "使う動き"; panel.isFloatingPanel = true; panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        panel.contentView = content
        motionPanel = panel
        place(panel); panel.orderFrontRegardless()
    }
    /// キャラのいる側と反対の端に置く（キャラに重ならない）。
    private func place(_ p: NSPanel) {
        let scr = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let onRight = presence.characterMidX > scr.midX
        let x = onRight ? scr.minX + 40 : scr.maxX - p.frame.width - 40
        p.setFrameOrigin(NSPoint(x: x, y: scr.midY - p.frame.height / 2))
    }
    @objc private func previewMotion() { presence.preview() }
    @objc private func toggleBubble() { bubble.enabled.toggle(); Prefs.bubbleOn = bubble.enabled }
    @objc private func pickRemind(_ s: NSMenuItem) { reminders.leadMinutes = s.tag; Prefs.remind = s.tag }
    @objc private func pickCalendar(_ s: NSMenuItem) {
        let name = (s.representedObject as? String) ?? ""
        engine.schedule.preferredCalendar = name.isEmpty ? nil : name
        Prefs.calendar = name
    }
    @objc private func quit() { NSApp.terminate(nil) }
}

/// スライダー 1 本ぶんの、値の表示と反映。
final class SliderHandler: NSObject {
    let label: NSTextField, format: (Double) -> String, apply: (Double) -> Void
    init(label: NSTextField, format: @escaping (Double) -> String, apply: @escaping (Double) -> Void) { self.label = label; self.format = format; self.apply = apply }
    @MainActor @objc func changed(_ s: NSSlider) { label.stringValue = format(s.doubleValue); apply(s.doubleValue) }
}


/// 動きを選ぶ 1 行: 使う（チェック）と、見る（▶）。メニューを閉じずに、続けて試せる。
final class MotionRow: NSView {
    private let check: NSButton, play: NSButton
    private let onToggle: (Bool) -> Void, onPlay: () -> Void
    init(title: String, on: Bool, toggle: @escaping (Bool) -> Void, play: @escaping () -> Void) {
        onToggle = toggle; onPlay = play
        check = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        self.play = NSButton(title: "見る", target: nil, action: nil)
        super.init(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        check.state = on ? .on : .off
        check.target = self; check.action = #selector(toggled)
        check.frame = NSRect(x: 14, y: 2, width: 220, height: 20)
        self.play.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "見る")
        self.play.imagePosition = .imageLeading
        self.play.bezelStyle = .inline; self.play.controlSize = .small
        self.play.target = self; self.play.action = #selector(played)
        self.play.frame = NSRect(x: 238, y: 2, width: 54, height: 20)
        addSubview(check); addSubview(self.play)
    }
    required init?(coder: NSCoder) { nil }
    @objc private func toggled() { onToggle(check.state == .on) }
    @objc private func played() { onPlay() }
}
