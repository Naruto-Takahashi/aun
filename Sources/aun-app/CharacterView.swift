import AppKit
import AunCore

/// 立ち絵（WhiteCUL）。scripts/psd_export.py が書き出したレイヤー PNG を CALayer で重ね、
/// 表情・口・まばたきをレイヤーの表示切り替えで表す。毎フレームの合成はしない。
final class CharacterView: NSView {
    struct Look {
        enum Eyes { case open(white: String, pupil: String), closed(String) }
        var eyes: Eyes = .open(white: "白目基本", pupil: "基本")
        var brow = "基本眉"
        var tint: String?            // 赤面 / 青ざめ
        var mark: String?            // 汗 / 涙
        var restMouth = "ほほえみ"
        var cheek = true
    }

    static func look(for e: Emotion) -> Look {
        var l = Look()
        switch e {
        case .neutral: break
        case .happy: l.eyes = .closed("にっこり"); l.brow = "上がり眉"
        case .worried: l.brow = "困り眉"; l.mark = "汗"; l.restMouth = "ん"
        case .surprised: l.eyes = .open(white: "白目見開き", pupil: "基本"); l.brow = "上がり眉"; l.restMouth = "お"
        case .troubled: l.eyes = .open(white: "白目見開き", pupil: "カメラ目線"); l.brow = "困り眉2"; l.tint = "青ざめ"; l.mark = "汗"; l.restMouth = "ん"
        case .shy: l.eyes = .open(white: "白目基本", pupil: "目そらし"); l.brow = "困り眉"; l.tint = "赤面"; l.restMouth = "ん"
        }
        return l
    }

    static let mouthNames: [MouthShape: String] = [
        .a: "え", .i: "あは", .u: "ちゅ", .e: "あは", .o: "お",
    ]

    private let canvas: CGSize
    private let scale: CGFloat
    private let root = CALayer()
    private var layers: [String: CALayer] = [:]     // "!口/*ほほえみ" のようなパスで引く
    private(set) var look = Look()
    private var mouthOverride: MouthShape?
    private var blinkTimer: Timer?
    private var segments: [(start: ContinuousClock.Instant, moras: [SynthesizedSpeech.Mora], emotion: Emotion)] = []
    private var shownEmotion: Emotion?
    private var link: CADisplayLink?
    /// 音声の出力遅延ぶん、口を遅らせる（秒）。
    var lipSyncDelay = 0.04
    var onClick: (() -> Void)?
    var onContextMenu: ((NSEvent) -> Void)?
    private let baseHeight: CGFloat

    private let baseWidth: CGFloat
    private var zoom: CGFloat = 1
    private var pose = (rot: CGFloat(0), sx: CGFloat(1), sy: CGFloat(1))

    /// 大きさを変える（キャラの右下の角は動かさない）。レイヤーは、作ったときの大きさのまま、拡大・縮小で合わせる。
    func resize(toHeight h: CGFloat) {
        zoom = h / baseHeight
        let pet = window as? PetWindow
        let right = pet?.charFrame.maxX
        setFrameSize(NSSize(width: baseWidth * zoom, height: h))
        CATransaction.begin(); CATransaction.setDisableActions(true)
        root.anchorPoint = .zero; root.position = .zero
        root.bounds = CGRect(x: 0, y: 0, width: baseWidth, height: baseHeight)
        CATransaction.commit()
        pet?.relayout(keepingRight: right)
        applyPose()
    }

    /// 足元を支点にした、傾き（rad、反時計回りが正）と、縦横の伸び縮み。登場・退場の動きに使う。
    func setPose(rot: CGFloat = 0, sx: CGFloat = 1, sy: CGFloat = 1) { pose = (rot, sx, sy); applyPose() }

    private func applyPose() {
        let px = baseWidth * zoom / 2
        var t = CGAffineTransform(scaleX: zoom, y: zoom)
        t = t.concatenating(CGAffineTransform(translationX: -px, y: 0))
        t = t.concatenating(CGAffineTransform(scaleX: pose.sx, y: pose.sy))
        t = t.concatenating(CGAffineTransform(rotationAngle: pose.rot))
        t = t.concatenating(CGAffineTransform(translationX: px, y: 0))
        CATransaction.begin(); CATransaction.setDisableActions(true)
        root.setAffineTransform(t)
        CATransaction.commit()
    }

    init(assetsDir: URL, height: CGFloat) throws {
        let data = try Data(contentsOf: assetsDir.appendingPathComponent("manifest.json"))
        guard let m = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let size = m["size"] as? [Double], let tree = m["layers"] as? [[String: Any]] else {
            throw NSError(domain: "aun", code: 1, userInfo: [NSLocalizedDescriptionKey: "bad manifest"])
        }
        canvas = CGSize(width: size[0], height: size[1])
        scale = height / canvas.height
        baseHeight = height
        baseWidth = canvas.width * scale
        super.init(frame: NSRect(x: 0, y: 0, width: canvas.width * scale, height: height))
        wantsLayer = true
        layer?.backgroundColor = .clear
        root.frame = bounds
        layer?.addSublayer(root)
        build(tree, dir: assetsDir, path: "")
        apply()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func build(_ nodes: [[String: Any]], dir: URL, path: String) {
        for n in nodes {
            let name = n["name"] as? String ?? ""
            let full = path.isEmpty ? name : path + "/" + name
            if (n["kind"] as? String) == "group" {
                build(n["children"] as? [[String: Any]] ?? [], dir: dir, path: full)
            } else if let png = n["png"] as? String, let b = n["bbox"] as? [Double],
                      let img = NSImage(contentsOf: dir.appendingPathComponent(png)),
                      let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                let l = CALayer()
                l.contents = cg
                l.minificationFilter = .trilinear
                l.magnificationFilter = .linear
                l.frame = CGRect(x: b[0] * scale, y: (canvas.height - b[1] - b[3]) * scale, width: b[2] * scale, height: b[3] * scale)
                l.isHidden = true
                root.addSublayer(l)
                layers[full] = l
            }
        }
    }

    // MARK: 表情

    func set(emotion: Emotion) { look = Self.look(for: emotion); apply() }

    func set(mouth: MouthShape?) {
        guard mouth != mouthOverride else { return }
        mouthOverride = mouth; apply()
    }

    /// 現在の見た目を、レイヤーの表示に反映する。
    private func apply(blinking: Bool = false) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        func show(_ keys: Set<String>, prefix: String) {
            for (k, l) in layers where k.hasPrefix(prefix) { l.isHidden = !keys.contains(k) }
        }
        // 常に表示するもの
        for k in ["!後髪", "!体", "!左腕/*基本", "!右腕/*基本", "!顔色など/鼻"] { layers[k]?.isHidden = false }
        // 目
        var eyeKeys: Set<String> = []
        switch blinking ? Look.Eyes.closed("なごみ") : look.eyes {
        case .open(let white, let pupil):
            eyeKeys = ["!目/*基本目セット/!白目/*\(white)", "!目/*基本目セット/!黒目/*\(pupil)"]
        case .closed(let name):
            eyeKeys = ["!目/*\(name)"]
        }
        show(eyeKeys, prefix: "!目/")
        show(["!眉/*\(look.brow)"], prefix: "!眉/")
        show(Set(look.cheek ? ["!顔色など/*ほっぺ"] : []).union(look.tint.map { ["!顔色など/*\($0)"] } ?? []), prefix: "!顔色など/*")
        show(Set(look.mark.map { ["記号など/\($0)"] } ?? []), prefix: "記号など/")
        // 口
        let mouth = mouthOverride.flatMap { Self.mouthNames[$0] } ?? look.restMouth
        show(["!口/*\(mouth)"], prefix: "!口/")
    }

    // MARK: 待機の動き（まばたき・呼吸）

    func startIdle() {
        // 呼吸: レイヤーアニメーションなので、描画サーバー側で動き、CPU をほとんど使わない
        let a = CABasicAnimation(keyPath: "transform.translation.y")
        a.fromValue = 0; a.toValue = 3 * scale * 2
        a.duration = 2.4; a.autoreverses = true; a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        root.add(a, forKey: "breath")
        scheduleBlink()
    }

    private func scheduleBlink() {
        blinkTimer?.invalidate()
        blinkTimer = Timer.scheduledTimer(withTimeInterval: .random(in: 2.5...5.5), repeats: false) { [weak self] _ in
            guard let self else { return }
            if case .open = self.look.eyes { self.apply(blinking: true)
                Timer.scheduledTimer(withTimeInterval: 0.12, repeats: false) { [weak self] _ in self?.apply() }
            }
            self.scheduleBlink()
        }
    }

    // MARK: 口パク

    /// チャンクの再生開始の予定時刻とモーラを渡す。積まれた順に、終わるまで口を動かす。
    func queueSpeech(start: ContinuousClock.Instant, moras: [SynthesizedSpeech.Mora], emotion: Emotion) {
        segments.append((start, moras, emotion))
        if link == nil {
            let l = displayLink(target: self, selector: #selector(tick(_:)))
            l.add(to: .main, forMode: .common)
            link = l
        }
    }

    func stopSpeech() {
        segments.removeAll(); shownEmotion = nil
        link?.invalidate(); link = nil
        set(mouth: nil)
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = ContinuousClock.now
        // 終わったチャンクを捨てる
        segments.removeAll { (now - $0.start).seconds - lipSyncDelay > LipSync.duration(of: $0.moras) + 0.15 }
        guard let cur = segments.first(where: { now >= $0.start }) else {
            if segments.isEmpty { stopSpeech() } else { set(mouth: nil) }
            return
        }
        if shownEmotion != cur.emotion { shownEmotion = cur.emotion; set(emotion: cur.emotion) }   // その文の声が鳴り始めるときに、表情を替える
        let t = (now - cur.start).seconds - lipSyncDelay
        let shape = LipSync.shape(at: t, moras: cur.moras)
        set(mouth: shape == .closed ? nil : shape)
    }

    /// 話しかけられている間の見た目（目を見開いて、聞いている）。
    func setListening(_ on: Bool) {
        if on {
            var l = Look(); l.eyes = .open(white: "白目見開き", pupil: "基本"); l.brow = "上がり眉"
            look = l
        } else { look = Self.look(for: .neutral) }
        apply()
    }

    // MARK: 入力（クリックで話す、ドラッグで移動）

    private var dragOrigin: NSPoint?
    private var moved = false
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { dragOrigin = event.locationInWindow; moved = false }
    override func mouseDragged(with event: NSEvent) {
        guard let o = dragOrigin, let w = window else { return }
        let p = NSEvent.mouseLocation
        if abs(event.locationInWindow.x - o.x) + abs(event.locationInWindow.y - o.y) > 3 { moved = true }
        if moved { w.setFrameOrigin(NSPoint(x: p.x - o.x, y: p.y - o.y)) }
    }
    override func mouseUp(with event: NSEvent) { if !moved { onClick?() } }
    override func rightMouseDown(with event: NSEvent) { onContextMenu?(event) }

    // MARK: 検証用

    /// 見た目を PNG に書き出す（画面収録の権限なしで確認するため）。
    func snapshot(to url: URL, background: NSColor? = nil) throws {
        let w = Int(bounds.width), h = Int(bounds.height)
        guard let ctx = CGContext(data: nil, width: w * 2, height: h * 2, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: 2, y: 2)
        if let bg = background { ctx.setFillColor(bg.cgColor); ctx.fill(bounds) }
        CATransaction.flush()
        root.render(in: ctx)
        guard let img = ctx.makeImage() else { return }
        let rep = NSBitmapImageRep(cgImage: img)
        try rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
