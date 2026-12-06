import AppKit

/// カーソルを、目で追う。カーソルが動いている間だけ、黒目をその向きへ寄せる。止まって少しすると、ふつうの視線に戻る。
@MainActor
final class GazeTracker {
    enum Tune {
        static let maxX: CGFloat = 8          // 黒目が横へ寄る量（キャンバス上の点）
        static let maxY: CGFloat = 2.5        // 縦は、白目が狭いので小さく
        static let reach: CGFloat = 350       // この距離で、ほぼ最大まで寄る
        static let dead: CGFloat = 40         // 目の近くは、まっすぐ見る
        static let eyeHeight: CGFloat = 0.71  // キャラの高さのうち、目の位置（下から）
        static let hold: Double = 3           // カーソルが止まってから、追うのをやめるまで
    }
    private let window: PetWindow, view: CharacterView
    private var timer: Timer?
    private var last = NSEvent.mouseLocation
    private var lastMove = Date.distantPast
    private var sent: (CGFloat, CGFloat) = (0, 0)
    /// 画面に出ているか（引っ込んでいるときは、追わない）。
    var isVisible: () -> Bool = { true }
    var enabled = true { didSet { if !enabled { view.stopFollowing(); sent = (0, 0) } } }

    init(window: PetWindow, view: CharacterView) { self.window = window; self.view = view }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 12, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
    }

    private func tick() {
        guard enabled, isVisible() else { return }
        let m = NSEvent.mouseLocation
        if hypot(m.x - last.x, m.y - last.y) > 3 { lastMove = Date(); last = m }
        guard Date().timeIntervalSince(lastMove) < Tune.hold else { view.stopFollowing(); sent = (0, 0); return }
        let c = window.charFrame
        let eye = NSPoint(x: c.midX, y: c.minY + c.height * Tune.eyeHeight)
        let (dx, dy) = Self.gaze(from: eye, to: m)
        guard abs(dx - sent.0) > 0.4 || abs(dy - sent.1) > 0.25 else { return }
        sent = (dx, dy)
        view.followGaze(dx: dx, dy: dy)
    }

    /// 目の位置から見たカーソルの向きを、黒目のずれ（キャンバス上の点）にする。
    static func gaze(from eye: NSPoint, to p: NSPoint) -> (CGFloat, CGFloat) {
        let vx = p.x - eye.x, vy = p.y - eye.y
        guard hypot(vx, vy) > Tune.dead else { return (0, 0) }
        return (tanh(vx / Tune.reach) * Tune.maxX, tanh(vy / Tune.reach) * Tune.maxY)
    }
}
