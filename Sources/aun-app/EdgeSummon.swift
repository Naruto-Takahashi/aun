import AppKit
import AunCore

/// 画面の端（キャラがいる側）に、マウスを少し押し付けると、キャラを呼ぶ。許可は要らない。
@MainActor
final class EdgeSummon {
    private let presence: PetPresence
    var enabled = true
    private var monitor: Any?
    private var dwell: DispatchWorkItem?
    private var armed = true           // 端から一度離れるまでは、もう一度呼ばない
    private let dwellSeconds = 0.45

    init(presence: PetPresence) { self.presence = presence }

    func start() {
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            MainActor.assumeIsolated { self?.moved() }
        }
    }

    private func moved() {
        let p = NSEvent.mouseLocation
        let z = presence.edgeZone()
        let atEdge = enabled && !presence.isShown
            && (z.side > 0 ? p.x >= z.screen.maxX - 2 : p.x <= z.screen.minX + 2)
            && z.yRange.contains(p.y)
        if !atEdge {
            dwell?.cancel(); dwell = nil
            if !z.screen.insetBy(dx: 40, dy: 0).contains(p) || (z.side > 0 ? p.x < z.screen.maxX - 40 : p.x > z.screen.minX + 40) { armed = true }
            return
        }
        AunLog.write("edge: 端に来た armed=\(armed) zone=\(z.yRange) 位置=\(p)")
        guard armed, dwell == nil else { return }
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated {
            guard let self else { return }
            self.dwell = nil; self.armed = false
            AunLog.write("edge: 呼ぶ")
            self.presence.summonByMouse()
        } }
        dwell = w
        DispatchQueue.main.asyncAfter(deadline: .now() + dwellSeconds, execute: w)
    }
}
