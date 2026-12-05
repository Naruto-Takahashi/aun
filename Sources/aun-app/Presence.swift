import AppKit
import AunCore

/// キャラの登場と退場。呼ばれたら画面の端から入ってきて、終わったら会釈して、端へ戻る。
/// 動きは、位置（バネ）・足元を支点にした傾き・着地や会釈の伸び縮み・表情の組み合わせ。
@MainActor
final class PetPresence: NSObject {
    private let window: PetWindow
    private let view: CharacterView
    /// 動きの数値は、ここに集める（見ながら調整するため）。
    enum Tune {
        static let enterSpring = (zeta: 0.72, omega: 12.0)     // 行き過ぎが約 3%（小さく戻る）
        static let enterLean = 0.11                            // 入るときの前傾（rad）
        static let landAt = 0.34, landDepth = 0.05             // 着地の沈み込み
        static let bow = 0.75, bowDepth = 0.05                  // 会釈
        static let anticipate = 0.18, anticipateDist = 14.0, anticipateLean = 0.05
        static let exitTime = 0.42, exitLean = 0.10            // 出ていくときの前傾
    }

    var enabled = false
    /// ときどき、呼ばれなくても、様子を見に来る（隠れているときだけ）。
    var peekEnabled = true { didSet { if peekEnabled { schedulePeek() } else { peekTimer?.invalidate(); peekTimer = nil } } }
    private var peekTimer: Timer?
    private var isPeeking = false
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
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated {
            guard let self, self.enabled, self.isShown, self.canDismiss() else { return }
            self.exit()
        } }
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

    func cancelDismiss() { dismissWork?.cancel(); dismissWork = nil }

    /// 設定で切り替えたとき。オンにしたら引っ込み、オフにしたら出てくる。
    func setEnabled(_ on: Bool) {
        enabled = on
        if on { schedulePeek(first: true) } else { peekTimer?.invalidate(); peekTimer = nil }
        if on { scheduleDismiss(after: 1.2) } else { cancelDismiss(); if !isShown { enter() } }
    }

    /// 起動時に、最初から隠れておく。
    func startHidden() { isShown = false; window.orderOut(nil); schedulePeek(first: true) }

    // MARK: 様子を見に来る

    /// 次の訪問の予約。隠れているとき、10〜25 分おきに、ふらっと来る（最初の 1 回は、見つけやすいよう早め）。
    func schedulePeek(first: Bool = false) {
        peekTimer?.invalidate()
        guard enabled && peekEnabled else { peekTimer = nil; return }
        let wait = first ? Double.random(in: 180...480) : Double.random(in: 600...1500)
        peekTimer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !self.isShown && self.canDismiss() { Double.random(in: 0...1) < 0.7 ? self.peek() : self.visit() }
                self.schedulePeek()
            }
        }
    }

    /// ちらっと覗きに来る: 画面の端から、体を斜めにして顔を出し、中の様子を見回して、また引っ込む。
    func peek() {
        guard !isShown else { return }
        let s = side
        let f = (window.screen ?? NSScreen.main)?.frame ?? .zero
        let charW = window.charFrame.width, pad = window.padX
        let visible: CGFloat = 0.42                                  // 体の見える割合
        let peekX = s > 0 ? f.maxX - pad - visible * charW : f.minX + visible * charW - pad - charW
        let startX = offX(s), y = home.y
        isShown = true; isExiting = false; isPeeking = true
        window.alphaValue = 1
        window.setFrameOrigin(NSPoint(x: startX, y: y))
        window.orderFrontRegardless()
        view.set(emotion: .neutral)
        var did = Set<Int>()
        var lastX = startX, lastRaw = 0.0
        run { [self] raw in
            let t = raw * speed
            let dt = raw - lastRaw; lastRaw = raw
            var x = peekX, rot = 0.0
            func ease(_ q: Double) -> Double { let c = min(max(q, 0), 1); return 1 - pow(1 - c, 3) }
            if t < 1.2 {                                            // そーっと入ってくる
                let p = ease(t / 1.2)
                x = startX + (peekX - startX) * p
                rot = Double(s) * 0.12 * p
            } else if t < 3.6 {                                     // 見回す（ゆっくり左右に少し揺れる）
                let u = t - 1.2
                x = peekX - Double(s) * 3 * sin(u * 1.3)
                rot = Double(s) * (0.12 + 0.012 * sin(u * 1.7))
                if t > 1.5 && did.insert(1).inserted { view.glance(dx: CGFloat(-s) * 9, dy: -1) }     // 中のほうを見る
                if t > 2.3 && did.insert(2).inserted { view.glance(dx: CGFloat(s) * 4, dy: 1) }
                if t > 3.0 && did.insert(3).inserted { view.glance(dx: 0, dy: 0); view.set(emotion: .shy) }   // 目が合って、はっとする
            } else {                                                // 引っ込む
                let q = min(1, (t - 3.6) / 0.9), e = q * q * q
                x = peekX + (startX - peekX) * e
                rot = Double(s) * (0.12 * (1 - q) - 0.03 * q)
            }
            window.setFrameOrigin(NSPoint(x: x, y: y))
            if dt > 0 { view.driveHair(vx: (x - lastX) / dt, dt: dt) }
            lastX = x
            view.setPose(rot: CGFloat(rot))
            if t >= 4.5 {
                isShown = false; isPeeking = false
                window.orderOut(nil); view.setPose(); view.settleHair(); view.set(emotion: .neutral)
                window.setFrameOrigin(NSPoint(x: home.x, y: y))
                return false
            }
            return true
        }
    }

    /// 全身で来て、片手を挙げて、帰る。
    func visit() {
        guard !isShown else { return }
        enter()
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0 / speed) { [weak self] in
            MainActor.assumeIsolated { if let self, self.isShown, self.canDismiss(), self.enabled { self.exit() } }
        }
    }


    /// 動きの確認用: 隠れてから、覗きに来る。
    func previewPeek() {
        cancelDismiss()
        if isShown { exit(); DispatchQueue.main.asyncAfter(deadline: .now() + 2.0 / speed) { [self] in MainActor.assumeIsolated { peek() } } }
        else { peek() }
    }

    /// 動きの確認用: 退場して、少ししてから登場する。
    func preview() {
        cancelDismiss()
        if isShown { exit(); DispatchQueue.main.asyncAfter(deadline: .now() + 1.9 / speed) { [self] in MainActor.assumeIsolated { enter() } } }
        else { enter() }
    }

    // MARK: 動き

    private var isExiting = false
    private var side: CGFloat {             // 近いほうの画面の端（+1: 右、-1: 左）
        let f = (window.screen ?? NSScreen.main)?.frame ?? .zero
        return window.frame.midX > f.midX ? 1 : -1
    }
    private func offX(_ s: CGFloat) -> CGFloat {
        let f = (window.screen ?? NSScreen.main)?.frame ?? .zero
        return s > 0 ? f.maxX + 4 : f.minX - window.frame.width - 4
    }

    private func enter() {
        let s = side
        let fromX = isShown ? window.frame.origin.x : offX(s)
        isExiting = false; isShown = true; isPeeking = false
        let toX = home.x, y = home.y
        let span = abs(fromX - toX)
        view.set(emotion: .happy)                       // にこっと来る
        window.alphaValue = isShown && fromX == window.frame.origin.x ? window.alphaValue : 0
        window.setFrameOrigin(NSPoint(x: fromX, y: y))
        window.orderFrontRegardless()
        let (z, w0) = Tune.enterSpring
        let wd = w0 * (1 - z * z).squareRoot()
        var restored = false, waved = false
        var lastX = window.frame.origin.x, lastRaw = 0.0
        run { [self] raw in
            let t = raw * speed
            let dt = raw - lastRaw; lastRaw = raw
            let p = 1 - exp(-z * w0 * t) * (cos(wd * t) + z * w0 / wd * sin(wd * t))      // 減衰バネ
            let nx = fromX + (toX - fromX) * p
            window.setFrameOrigin(NSPoint(x: nx, y: y))
            if dt > 0 { view.driveHair(vx: (nx - lastX) / dt, dt: dt) }
            lastX = nx
            window.alphaValue = min(1, t / 0.15)
            let lean = Tune.enterLean * (1 - p) * min(1, span / 300)
            var sy = 1.0, sx = 1.0
            let u = (t - Tune.landAt) / 0.45
            if u > 0 && u < 1 { let d = exp(-4 * u) * sin(2 * .pi * 1.2 * u); sy = 1 - Tune.landDepth * d; sx = 1 + Tune.landDepth * 0.5 * d }
            view.setPose(rot: CGFloat(Double(s) * lean), sx: CGFloat(sx), sy: CGFloat(sy))
            if t > Tune.landAt && !waved { waved = true; view.armGesture(.hand, hold: 1.4) }      // 着いたら、片手を挙げる
            if t > 0.9 && !restored { restored = true; if shouldRestoreEmotion() { view.set(emotion: .neutral) } }
            if t >= 1.0 { window.setFrameOrigin(NSPoint(x: toX, y: y)); window.alphaValue = 1; view.setPose(); view.settleHair(); return false }
            return true
        }
    }

    private func exit() {
        guard isShown, !isExiting else { return }
        isExiting = true
        home = window.frame.origin
        let s = side, y = home.y, x0 = home.x
        let back = x0 - s * Tune.anticipateDist
        let end = offX(s)
        view.set(emotion: .happy)                       // 片手を挙げて、会釈して
        view.armGesture(.hand, hold: 1.4)
        let tAnt = Tune.bow, tOut = Tune.bow + Tune.anticipate
        let total = tOut + Tune.exitTime
        var lastX = x0, lastRaw = 0.0
        run { [self] raw in
            let t = raw * speed
            let dt = raw - lastRaw; lastRaw = raw
            var x = x0, rot = 0.0, sy = 1.0, alpha = 1.0
            if t < Tune.bow {
                sy = 1 - Tune.bowDepth * sin(.pi * t / Tune.bow)
            } else if t < tOut {
                let q = (t - tAnt) / Tune.anticipate, e = 1 - (1 - q) * (1 - q)
                x = x0 - Double(s) * Tune.anticipateDist * e
                rot = Double(s) * Tune.anticipateLean * e                        // ためる: 行く向きと逆へ少し傾く
            } else {
                let q = min(1, (t - tOut) / Tune.exitTime), e = q * q * q
                x = back + (end - back) * e
                rot = Double(s) * (Tune.anticipateLean * (1 - q) - Tune.exitLean * q)   // 行く向きへ傾いて加速
                alpha = 1 - max(0, (q - 0.55) / 0.45)
            }
            window.setFrameOrigin(NSPoint(x: x, y: y))
            if dt > 0 { view.driveHair(vx: (x - lastX) / dt, dt: dt) }
            lastX = x
            window.alphaValue = CGFloat(alpha)
            view.setPose(rot: CGFloat(rot), sx: 1, sy: CGFloat(sy))
            if t >= total {
                isShown = false; isExiting = false
                window.orderOut(nil)
                window.alphaValue = 1; view.setPose(); view.settleHair(); view.set(emotion: .neutral)
                window.setFrameOrigin(NSPoint(x: x0, y: y))
                return false
            }
            return true
        }
        _ = back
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
