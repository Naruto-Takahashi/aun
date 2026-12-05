import AppKit
import AunCore

/// キャラの登場と退場。呼ばれたら画面の端から入ってきて、終わったら会釈して、端へ戻る。
/// 動きは、位置（バネ）・足元を支点にした傾き・着地や会釈の伸び縮み・表情の組み合わせ。
@MainActor
final class PetPresence: NSObject {
    private let window: PetWindow
    private let view: CharacterView
    /// 動きの数値は、ここに集める（見ながら調整するため）。時間は「動きの速さ」を掛ける前の秒。
    enum Tune {
        static let stepLength = 0.30        // 1 歩の長さ（キャラの横幅に対する割合）
        static let stepTime = 0.40          // 1 歩にかける時間
        static let hop = 0.028              // 歩くときの弾み（キャラの高さに対する割合）
        static let rock = 0.04              // 歩くときの左右の揺れ（rad）
        static let lean = 0.05              // 進む向きへの前傾（rad）
        static let bow = 0.75, bowDepth = 0.05
    }

    var enabled = false
    /// ときどき、呼ばれなくても、様子を見に来る（隠れているときだけ）。
    var peekEnabled = true { didSet { if peekEnabled { schedulePeek() } else { peekTimer?.invalidate(); peekTimer = nil } } }
    private var peekTimer: Timer?
    private var isPeeking = false
    private var isExiting = false
    /// 動きの速さ（1 が基準の速さ、小さいほどゆっくり）。
    var speed = 0.6
    private(set) var isShown = true
    private var home: NSPoint
    private var link: CADisplayLink?
    private var anim: (start: CFTimeInterval, step: (Double) -> Bool)?
    private var dismissWork: DispatchWorkItem?
    /// いま画面に出て、話していない（引っ込んでよい）か。
    var canDismiss: () -> Bool = { true }
    /// 登場のあとに、表情を戻してよいか（話し始めていたら、戻さない）。
    var shouldRestoreEmotion: () -> Bool = { true }

    init(window: PetWindow, view: CharacterView) {
        self.window = window; self.view = view; home = window.frame.origin
        super.init()
    }

    // MARK: 呼ぶ

    /// 出てくる。すでに出ていれば、引っ込む予約を取り消すだけ。
    func summon() {
        cancelDismiss()
        guard !isShown || isExiting || isPeeking else { return }     // 覗いている途中で呼ばれたら、そのまま全身で出てくる
        enter()
    }

    /// `seconds` 秒後に、話していなければ引っ込む。
    func scheduleDismiss(after seconds: Double) {
        cancelDismiss()
        guard enabled else { return }
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.tryDismiss() } }
        dismissWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    /// 画面の端にマウスを寄せて呼んだとき。出て、しばらく話しかけられなければ戻る。
    func summonByMouse() {
        guard !isShown else { return }
        summon()
        scheduleDismiss(after: 7)
    }

    /// いまキャラがいる（または、いつもいる）端の、見張る範囲（画面の座標）。
    func edgeZone() -> (screen: NSRect, side: CGFloat, yRange: ClosedRange<CGFloat>) {
        let screen = (window.screen ?? NSScreen.main)?.frame ?? .zero
        let c = window.charFrame
        let s: CGFloat = isShown ? side : (home.x + window.frame.width / 2 > screen.midX ? 1 : -1)
        // キャラの高さの 1.6 倍、または画面の下半分のうち、広いほう（端を狙いやすくする）
        let y0 = screen.minY
        return (screen, s, y0...(y0 + max(c.height * 1.6, screen.height / 2)))
    }

    /// カーソルがキャラの上にあるか（設定をいじっているときなど）。
    var pointerIsOver: Bool { window.charFrame.insetBy(dx: -12, dy: -12).contains(NSEvent.mouseLocation) }
    /// 右クリックのメニューを開いている間は、true（スライダーを動かしている間も、引っ込まない）。
    var menuOpen = false

    /// 引っ込んでよければ、引っ込む。カーソルが乗っている間や、メニューを開いている間は、引っ込まず、少ししてもう一度見る。
    private func tryDismiss() {
        guard enabled, isShown, !isExiting, canDismiss() else { return }
        if pointerIsOver || menuOpen { scheduleDismiss(after: 1.5); return }
        exit()
    }

    func cancelDismiss() { dismissWork?.cancel(); dismissWork = nil }

    /// 設定で切り替えたとき。オンにしたら引っ込み、オフにしたら出てくる。
    func setEnabled(_ on: Bool) {
        enabled = on
        if on { schedulePeek(first: true) } else { peekTimer?.invalidate(); peekTimer = nil }
        if on { scheduleDismiss(after: 1.2) } else { cancelDismiss(); if !isShown { enter() } }
    }

    /// 起動時に、最初から隠れておく。
    func startHidden() { isShown = false; window.orderOut(nil); schedulePeek(first: true) }

    // MARK: 動きの部品

    /// 1 コマ: ウィンドウの位置（左下）、足元を支点にした傾きと伸び縮み、透明度。
    struct Frame {
        var x: Double, y: Double
        var rot = 0.0, sx = 1.0, sy = 1.0, alpha = 1.0
    }
    /// 一続きの動きの 1 区間。`at(u)`: u は 0〜1 の進み具合。`start`: 区間の始まりに 1 度だけ呼ぶ（表情や身振り）。
    struct Phase {
        let duration: Double
        var start: (() -> Void)?
        let at: (Double) -> Frame
        init(_ duration: Double, start: (() -> Void)? = nil, at: @escaping (Double) -> Frame) { self.duration = duration; self.start = start; self.at = at }
    }

    private func easeOut(_ q: Double) -> Double { let c = min(max(q, 0), 1); return 1 - pow(1 - c, 3) }
    private func easeIn(_ q: Double) -> Double { let c = min(max(q, 0), 1); return c * c * c }
    private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

    private var charW: Double { Double(window.charFrame.width) }
    private var charH: Double { Double(window.charFrame.height) }
    private var padX: Double { Double(window.padX) }
    private var screenFrame: NSRect { (window.screen ?? NSScreen.main)?.frame ?? .zero }

    /// 歩く（ぴょこぴょこ進む）: 弾みと、左右の揺れと、進む向きへの前傾と、着地の沈み込み。
    /// 歩数は、距離から決める。最後の一歩で、ちょうど着く。
    private func gait(from x0: Double, to x1: Double, y0: Double, y1: Double? = nil, steps: Int? = nil) -> Phase {
        let dist = abs(x1 - x0)
        let n = steps ?? max(2, Int((dist / (Tune.stepLength * charW)).rounded()))
        let dir = x1 >= x0 ? 1.0 : -1.0
        let hop = Tune.hop * charH
        let yEnd = y1 ?? y0
        return Phase(Double(n) * Tune.stepTime) { u in
            let p = 0.6 * u + 0.4 * (u * u * (3 - 2 * u))            // 出だしと止まり際だけ、少しゆっくり
            let sf = p * Double(n), phase = sf - floor(sf)
            let moving = u < 1
            let land = exp(-phase * 9)                               // 着地の直後ほど、沈む
            let lift = moving ? sin(.pi * phase) : 0
            return Frame(x: x0 + (x1 - x0) * p, y: y0 + (yEnd - y0) * p + hop * lift,
                         rot: moving ? Tune.rock * sin(.pi * sf) - dir * Tune.lean * sin(.pi * u) : 0,
                         sx: 1 + (moving && sf >= 1 ? 0.02 * land : 0),
                         sy: 1 + (moving ? 0.018 * lift - (sf >= 1 ? 0.04 * land : 0) : 0))
        }
    }

    /// 着いたあとの、沈み込みの余韻。
    private func landing(x: Double, y: Double, depth: Double = 0.04, start: (() -> Void)? = nil) -> Phase {
        Phase(0.6, start: start) { u in
            let d = exp(-4.5 * u * 0.6 * 3) * cos(9 * u * 0.6 * 1.6)
            return Frame(x: x, y: y, sx: 1 + depth * 0.5 * d, sy: 1 - depth * d)
        }
    }

    private func hold(_ d: Double, x: Double, y: Double, rot: Double = 0, sway: Double = 0, start: (() -> Void)? = nil) -> Phase {
        Phase(d, start: start) { u in Frame(x: x + sway * sin(u * 4), y: y, rot: rot + 0.008 * sin(u * 5)) }
    }

    /// 区間を順に流す。終わったら `done`。
    private func play(_ phases: [Phase], done: @escaping () -> Void) {
        var idx = -1, lastX = window.frame.origin.x, lastRaw = 0.0
        let total = phases.reduce(0) { $0 + $1.duration }
        run { [self] raw in
            let t = raw * speed
            let dt = raw - lastRaw; lastRaw = raw
            var acc = 0.0, i = phases.count - 1
            for (k, ph) in phases.enumerated() { if t < acc + ph.duration { i = k; break }; acc += ph.duration }
            while idx < i { idx += 1; phases[idx].start?() }
            let ph = phases[i]
            let f = ph.at(min(1, max(0, (t - acc) / ph.duration)))
            window.setFrameOrigin(NSPoint(x: f.x, y: f.y))
            window.alphaValue = CGFloat(f.alpha)
            if dt > 0 { view.driveHair(vx: (f.x - lastX) / dt, dt: dt) }
            lastX = f.x
            view.setPose(rot: CGFloat(f.rot), sx: CGFloat(f.sx), sy: CGFloat(f.sy))
            if t >= total { done(); return false }
            return true
        }
    }

    /// 隠れた状態に戻す。
    private func finishHidden() {
        isShown = false; isExiting = false; isPeeking = false
        window.orderOut(nil)
        window.alphaValue = 1; view.setPose(); view.settleHair(); view.set(emotion: .neutral)
        window.setFrameOrigin(home)
    }

    private var side: CGFloat {             // 近いほうの画面の端（+1: 右、-1: 左）
        window.frame.midX > screenFrame.midX ? 1 : -1
    }
    private func offX(_ s: CGFloat) -> Double {
        Double(s > 0 ? screenFrame.maxX + 4 : screenFrame.minX - window.frame.width - 4)
    }
    /// 体が `visible`（0〜1）だけ見える、端での位置。
    private func peekX(_ s: CGFloat, visible: Double) -> Double {
        s > 0 ? Double(screenFrame.maxX) - padX - visible * charW
              : Double(screenFrame.minX) + visible * charW - padX - charW
    }
    private var belowY: Double { Double(home.y) - charH * 1.05 }     // 画面の下に隠れる高さ

    private func prepare(x: Double, y: Double) {
        isShown = true
        window.alphaValue = 1
        window.setFrameOrigin(NSPoint(x: x, y: y))
        window.orderFrontRegardless()
    }

    // MARK: 登場

    private var enterCount = 0
    private func enter() {
        cancelDismiss()
        let s = side, hx = Double(home.x), hy = Double(home.y)
        let cx = Double(window.frame.origin.x), cy = Double(window.frame.origin.y)
        let wasShown = isShown
        isExiting = false; isPeeking = false
        let greet = { [self] in view.set(emotion: .happy); view.armGesture(.hand, hold: 1.4) }       // 着いたら、にこっと片手を挙げる
        let finish = { [self] in
            if shouldRestoreEmotion() { view.set(emotion: .neutral) }
            window.setFrameOrigin(home); view.setPose(); view.settleHair()
        }
        if wasShown {                                       // 覗いている途中、または引っ込む途中で呼ばれた: そこから歩いて来る
            var g = gait(from: cx, to: hx, y0: cy, y1: hy)
            g.start = { [self] in view.set(emotion: .happy) }
            play([g, landing(x: hx, y: hy, start: greet)], done: finish)
            return
        }
        enterCount += 1
        let style = Int.random(in: 0..<100)
        if style < 55 {                                     // 歩いて入ってくる
            prepare(x: offX(s), y: hy)
            view.set(emotion: .happy)
            play([gait(from: offX(s), to: hx, y0: hy), landing(x: hx, y: hy, start: greet)], done: finish)
        } else if style < 80 {                              // 下から、ひょこっと上がってくる（ドックの陰から）
            prepare(x: hx, y: belowY)
            view.set(emotion: .happy)
            play([Phase(0.9, start: { [self] in view.hairSwing(0.05) }) { u in
                      let e = 1 - pow(1 - u, 3) + 0.045 * sin(.pi * u) * (1 - u)          // 行き過ぎて、戻る
                      return Frame(x: hx, y: self.lerp(self.belowY, hy, e), sy: 1 + 0.045 * sin(.pi * min(1, u * 1.4)))
                  }, landing(x: hx, y: hy, depth: 0.05, start: greet)], done: finish)
        } else {                                            // 端から顔を出して、様子を見てから、歩いて入ってくる
            let px = peekX(s, visible: 0.42)
            prepare(x: offX(s), y: hy)
            view.set(emotion: .neutral)
            var g = gait(from: px, to: hx, y0: hy)
            g.start = { [self] in view.glance(dx: 0, dy: 0); view.set(emotion: .happy) }
            play([Phase(1.0) { u in Frame(x: self.lerp(self.offX(s), px, self.easeOut(u)), y: hy, rot: Double(s) * 0.12 * self.easeOut(u)) },
                  hold(0.7, x: px, y: hy, rot: Double(s) * 0.12, start: { [self] in view.glance(dx: CGFloat(-s) * 9, dy: -1) }),
                  g, landing(x: hx, y: hy, start: greet)], done: finish)
        }
    }

    // MARK: 退場

    private func exit() {
        guard isShown, !isExiting else { return }
        isExiting = true; isPeeking = false
        home = window.frame.origin
        let s = side, hx = Double(home.x), hy = Double(home.y)
        let bow = Phase(Tune.bow, start: { [self] in view.set(emotion: .happy); view.armGesture(.hand, hold: 1.25) }) { u in
            Frame(x: hx, y: hy, sy: 1 - Tune.bowDepth * sin(.pi * u))                  // 片手を挙げて、会釈
        }
        if Int.random(in: 0..<100) < 70 {                   // 歩いて出ていく
            play([bow, gait(from: hx, to: offX(s), y0: hy)], done: finishHidden)
        } else {                                            // しゃがんで、下へ沈んでいく
            let below = belowY
            play([bow,
                  Phase(0.3) { u in Frame(x: hx, y: hy, sy: 1 - 0.07 * self.easeOut(u)) },
                  Phase(0.55) { u in Frame(x: hx, y: self.lerp(hy, below, self.easeIn(u)), sy: 0.93 + 0.12 * self.easeIn(u)) }], done: finishHidden)
        }
    }

    // MARK: 様子を見に来る

    /// 次の訪問の予約。隠れているとき、10〜25 分おきに、ふらっと来る（最初の 1 回は、見つけやすいよう早め）。
    func schedulePeek(first: Bool = false) {
        peekTimer?.invalidate()
        guard enabled && peekEnabled else { peekTimer = nil; return }
        let wait = first ? Double.random(in: 180...480) : Double.random(in: 600...1500)
        peekTimer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !self.isShown && self.canDismiss() { self.visitRandom() }
                self.schedulePeek()
            }
        }
    }

    enum Visit: CaseIterable { case side, bottom, doubleTake, cross, full }

    /// 訪問の種類を、重みをつけて選ぶ。
    func visitRandom() {
        let r = Int.random(in: 0..<100)
        peek(r < 35 ? .side : r < 55 ? .bottom : r < 70 ? .doubleTake : r < 85 ? .cross : .full)
    }

    private var previewIndex = 0
    /// 動きの確認用: 隠れてから、順番に、いろいろな訪問を見せる。
    func previewPeek() {
        cancelDismiss()
        let v = Visit.allCases[previewIndex % Visit.allCases.count]; previewIndex += 1
        if isShown { exit(); DispatchQueue.main.asyncAfter(deadline: .now() + 2.4 / speed) { [self] in MainActor.assumeIsolated { peek(v) } } }
        else { peek(v) }
    }

    func peek(_ v: Visit) {
        guard !isShown else { return }
        if v == .full { visit(); return }
        let s = side, hx = Double(home.x), hy = Double(home.y)
        isPeeking = true
        view.set(emotion: .neutral)
        let end = { [self] in finishHidden() }
        let look = { [self] (dx: CGFloat, dy: CGFloat) -> () -> Void in { self.view.glance(dx: dx, dy: dy) } }
        switch v {
        case .side:                                          // 端から、体を斜めにして顔を出し、見回して、はっとして、引っ込む
            let px = peekX(s, visible: 0.42), lean = Double(s) * 0.12
            prepare(x: offX(s), y: hy)
            play([Phase(1.2) { u in Frame(x: self.lerp(self.offX(s), px, self.easeOut(u)), y: hy, rot: lean * self.easeOut(u)) },
                  hold(0.8, x: px, y: hy, rot: lean, sway: 2, start: look(CGFloat(-s) * 9, -1)),
                  hold(0.8, x: px, y: hy, rot: lean, sway: 2, start: look(CGFloat(s) * 4, 1)),
                  hold(0.8, x: px, y: hy, rot: lean, start: { [self] in view.glance(dx: 0, dy: 0); view.set(emotion: .shy) }),
                  Phase(0.9) { u in Frame(x: self.lerp(px, self.offX(s), self.easeIn(u)), y: hy, rot: self.lerp(lean, -Double(s) * 0.03, u)) }], done: end)
        case .bottom:                                        // 下から、頭だけ出して、きょろきょろして、ひっこむ
            let py = Double(home.y) - charH * 0.66
            prepare(x: hx, y: belowY)
            play([Phase(0.9) { u in Frame(x: hx, y: self.lerp(self.belowY, py, self.easeOut(u)), sy: 1 + 0.02 * sin(.pi * u)) },
                  hold(0.7, x: hx, y: py, start: look(-9, 0)),
                  hold(0.7, x: hx, y: py, start: look(9, 0)),
                  hold(0.6, x: hx, y: py, start: { [self] in self.view.glance(dx: 0, dy: 0); self.view.set(emotion: .happy) }),
                  Phase(0.5) { u in Frame(x: hx, y: self.lerp(py, self.belowY, self.easeIn(u))) }], done: end)
        case .doubleTake:                                    // ちらっと見て隠れ、もう一度、今度は大きく覗いて、手を挙げる
            let p1 = peekX(s, visible: 0.22), p2 = peekX(s, visible: 0.5)
            let l1 = Double(s) * 0.08, l2 = Double(s) * 0.12
            prepare(x: offX(s), y: hy)
            play([Phase(0.7) { u in Frame(x: self.lerp(self.offX(s), p1, self.easeOut(u)), y: hy, rot: l1 * self.easeOut(u)) },
                  hold(0.4, x: p1, y: hy, rot: l1, start: look(CGFloat(-s) * 9, 0)),
                  Phase(0.5) { u in Frame(x: self.lerp(p1, self.offX(s), self.easeIn(u)), y: hy, rot: l1 * (1 - u)) },
                  hold(0.9, x: self.offX(s), y: hy),
                  Phase(0.8) { u in Frame(x: self.lerp(self.offX(s), p2, self.easeOut(u)), y: hy, rot: l2 * self.easeOut(u)) },
                  hold(1.5, x: p2, y: hy, rot: l2, start: { [self] in view.glance(dx: CGFloat(s) * 3, dy: 0); view.set(emotion: .happy); view.armGesture(.hand, hold: 1.2) }),
                  Phase(0.9) { u in Frame(x: self.lerp(p2, self.offX(s), self.easeIn(u)), y: hy, rot: self.lerp(l2, -Double(s) * 0.03, u)) }], done: end)
        case .cross:                                         // 通りすがり: 端から歩いてきて、途中で立ち止まって手を挙げ、反対の端へ歩いていく
            let a = offX(s), b = offX(-s), mid = lerp(a, b, Double.random(in: 0.4...0.6))
            var second = gait(from: mid, to: b, y0: hy)
            second.start = { [self] in view.glance(dx: 0, dy: 0) }
            prepare(x: a, y: hy)
            view.set(emotion: .neutral)
            play([gait(from: a, to: mid, y0: hy),
                  landing(x: mid, y: hy),
                  hold(1.6, x: mid, y: hy, start: { [self] in view.glance(dx: 0, dy: -1); view.set(emotion: .happy); view.armGesture(.hand, hold: 1.2) }),
                  second], done: end)
        case .full: break
        }
    }

    /// 全身で来て、片手を挙げて、帰る。
    func visit() {
        guard !isShown else { return }
        enter()
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0 / speed) { [weak self] in
            MainActor.assumeIsolated { self?.tryDismiss() }
        }
    }

    /// 動きの確認用: 退場して、少ししてから登場する。
    func preview() {
        cancelDismiss()
        if isShown { exit(); DispatchQueue.main.asyncAfter(deadline: .now() + 4.0 / speed) { [self] in MainActor.assumeIsolated { enter() } } }
        else { enter() }
    }

    // MARK: 毎フレームの駆動

    /// `step(経過秒)` を、画面の更新ごとに呼ぶ。false を返すと止まる。新しい動きは、前の動きを置き換える。
    private func run(_ step: @escaping (Double) -> Bool) {
        link?.invalidate()
        anim = (CACurrentMediaTime(), step)
        // 画面の外にあるウィンドウには、表示のリンクが付かない。画面のほうに付ける
        let l = (NSScreen.main ?? NSScreen.screens[0]).displayLink(target: self, selector: #selector(frame(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        _ = step(0)
    }

    @objc private func frame(_ l: CADisplayLink) {
        guard let a = anim else { l.invalidate(); return }
        if !a.step(CACurrentMediaTime() - a.start) { l.invalidate(); link = nil; anim = nil }
    }
}
