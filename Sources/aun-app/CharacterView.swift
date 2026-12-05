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
    /// 動きを重ねるための入れ物。body: 表情や状態に合わせた身振り / breath: 呼吸。どちらも足元（下の真ん中）を支点にする。
    private let body = CALayer(), breath = CALayer()
    private var idleTimer: Timer?
    private var thinking = false
    private var armPose = ArmPose.basic
    private var armToken = 0
    private var hairAngle: CGFloat = 0, hairVelocity: CGFloat = 0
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
        layoutBody()
        pet?.relayout(keepingRight: right)
        applyPose()
    }

    private func layoutBody() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for l in [body, breath] {
            l.bounds = CGRect(origin: .zero, size: frame.size)
            l.anchorPoint = CGPoint(x: 0.5, y: 0)
            l.position = CGPoint(x: 0, y: 0)
        }
        body.position = CGPoint(x: frame.width / 2, y: 0)
        breath.position = CGPoint(x: frame.width / 2, y: 0)
        CATransaction.commit()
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
        layer?.addSublayer(body); body.addSublayer(breath); breath.addSublayer(root)
        layoutBody()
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
        for k in ["!後髪", "!体", "!顔色など/鼻"] { layers[k]?.isHidden = false }
        let (lArm, rArm) = armPose.keys
        show(["!左腕/*\(lArm)"], prefix: "!左腕/")
        show(["!右腕/*\(rArm)"], prefix: "!右腕/")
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
        breathStep()
        swayArms()
        scheduleBlink()
        scheduleIdleGesture()
        scheduleGaze()
    }

    // 呼吸: 足元を支点に、縦にわずかに伸びて縮む（体が膨らむ感じ）。吸う・吐くの長さと、膨らみの大きさを、毎回少し変える
    // （周期が一定だと、機械的に見えるため）。レイヤーアニメーションなので、CPU をほとんど使わない。
    private var breathIn = true
    private func breathStep() {
        let d = Double.random(in: 1.6...2.4)                   // 半周期（往復で 3.2〜4.8 秒）
        let amp = CGFloat.random(in: 0.8...1.25)
        let target = breathIn ? pose3D(ty: -1 * amp, sx: 1 - 0.004 * amp, sy: 1 + 0.007 * amp) : pose3D()
        let from = breath.presentation()?.transform ?? breath.transform
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            guard let self else { return }
            self.breathIn.toggle(); self.breathStep()
        }
        breath.transform = target.caTransform3DValue
        let a = CABasicAnimation(keyPath: "transform")
        a.fromValue = NSValue(caTransform3D: from); a.toValue = target; a.duration = d
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        breath.add(a, forKey: "breath")
        CATransaction.commit()
    }

    // 腕: 肩を支点に、体とは別の周期（5.3 秒）で、ごくわずかに振れる。体より遅れて動く「余韻」になる。
    // 垂らした腕（基本）は肩が上、上げた腕（手のひら・手の甲・指さし）は肩が下にあるので、支点を分ける。
    private func swayArms() {
        for (name, l) in layers where name.hasPrefix("!左腕/") || name.hasPrefix("!右腕/") {
            let basic = name.hasSuffix("*基本")
            setAnchor(l, y: basic ? 0.93 : 0.1)
            guard basic else { continue }
            let sign = name.hasPrefix("!左腕/") ? 1.0 : -1.0
            let a = CABasicAnimation(keyPath: "transform.rotation.z")
            a.fromValue = -sign * 0.006; a.toValue = sign * 0.010           // 約 -0.3° 〜 +0.6°
            a.duration = 5.3; a.autoreverses = true; a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            a.beginTime = CACurrentMediaTime() + 0.4
            a.fillMode = .backwards
            l.add(a, forKey: "armSway")
        }
        // 髪: 頭のあたりを支点にする（動きに遅れてなびく）
        if let h = layers["!後髪"] { setAnchor(h, y: 0.88) }
        swayHairIdle()
    }

    /// 見た目の位置を変えずに、レイヤーの支点を移す（y: 下からの割合）。
    private func setAnchor(_ l: CALayer, y: CGFloat) {
        let f = l.frame
        CATransaction.begin(); CATransaction.setDisableActions(true)
        l.anchorPoint = CGPoint(x: 0.5, y: y)
        l.position = CGPoint(x: f.midX, y: f.minY + f.height * y)
        CATransaction.commit()
    }

    // MARK: 腕の差分（手のひら・手の甲・指さし）

    enum ArmPose {
        case basic, palms, fists, point, hand
        var keys: (String, String) {
            switch self {
            case .basic: return ("基本", "基本")
            case .palms: return ("手のひら", "手のひら")      // 両手を上げて、開く（あいさつ・驚き）
            case .fists: return ("手の甲", "手の甲")          // 胸の前で、こぶし（がんばる・照れ）
            case .point: return ("基本", "指さし")            // 右手で指さし（ここです）
            case .hand: return ("基本", "手のひら")            // 片手を挙げる（やあ、またね）
            }
        }
    }

    /// 腕の差分に切り替えて、少しして戻す。`wave`: 手を振る。切り替えは、ぽんと跳ねるように見せて、つなぎ目を目立たなくする。
    func armGesture(_ pose: ArmPose, hold: Double, wave: Bool = false) {
        armToken += 1
        let token = armToken
        setArms(pose, wave: wave)
        DispatchQueue.main.asyncAfter(deadline: .now() + hold) { [weak self] in
            guard let self, self.armToken == token else { return }
            self.setArms(.basic, wave: false)
        }
    }

    private func setArms(_ pose: ArmPose, wave: Bool) {
        armPose = pose
        apply()
        let k = frame.height / 720
        for (name, l) in layers where (name.hasPrefix("!左腕/") || name.hasPrefix("!右腕/")) && !l.isHidden {
            let left = name.hasPrefix("!左腕/")
            // 出現: 肩のほうから、少し縮んだ状態から戻る（バネ）
            let pop = CASpringAnimation(keyPath: "transform.scale")
            pop.fromValue = pose == .basic ? 1.04 : 0.9; pop.toValue = 1
            pop.damping = 9; pop.stiffness = 220; pop.mass = 1
            pop.duration = pop.settlingDuration
            l.add(pop, forKey: "pop")
            if wave && !name.hasSuffix("*基本") {
                // 腕の絵は 1 枚で、肩（袖のつけ根）が体に重なっている。回すと、肩で切れて見えるので、回さない。
                // 手を振る代わりに、上げた手を、小さく上下に弾ませる。
                let w = CAKeyframeAnimation(keyPath: "transform.translation.y")
                w.values = [0, 5, 0, 5, 0, 4, 0].map { $0 * k }
                w.keyTimes = [0, 0.16, 0.34, 0.52, 0.7, 0.86, 1]
                w.duration = 1.0; w.isAdditive = true
                w.timingFunctions = (0..<6).map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
                l.add(w, forKey: "wave")
            }
            _ = k
        }
        hairSwing(0.035)                    // 腕を動かすと、髪も少しなびく
    }

    // MARK: 髪の二次運動（動きに遅れて、揺れる）

    /// 待機中の、ごくゆっくりした揺れ（周期 6.7 秒、±0.4°）。
    private func swayHairIdle() {
        guard let h = layers["!後髪"] else { return }
        let a = CABasicAnimation(keyPath: "transform.rotation.z")
        a.fromValue = -0.004; a.toValue = 0.004
        a.duration = 6.7; a.autoreverses = true; a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        h.add(a, forKey: "hairIdle")
    }

    /// 動かされたときの揺れ。`amplitude`（rad）から、減衰しながら、数回揺れて戻る。
    func hairSwing(_ amplitude: CGFloat) {
        guard let h = layers["!後髪"] else { return }
        let n = 40, dur = 1.6
        let values: [CGFloat] = (0...n).map { i in
            let t = Double(i) / Double(n) * dur
            return amplitude * CGFloat(exp(-2.6 * t) * sin(2 * .pi * 1.4 * t))
        }
        let a = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        a.values = values; a.duration = dur; a.isAdditive = true
        h.add(a, forKey: "hairSwing")
    }

    /// 体の横の動き（画面の点/秒）に遅れて、髪が傾く。毎フレーム呼ぶ。
    func driveHair(vx: CGFloat, dt: Double) {
        guard let h = layers["!後髪"] else { return }
        let target = max(-0.14, min(0.14, -vx * 0.00009))
        let k: CGFloat = 70, c: CGFloat = 7
        let d = CGFloat(min(dt, 0.05))
        hairVelocity += (k * (target - hairAngle) - c * hairVelocity) * d
        hairAngle += hairVelocity * d
        CATransaction.begin(); CATransaction.setDisableActions(true)
        h.setAffineTransform(CGAffineTransform(rotationAngle: hairAngle))
        CATransaction.commit()
    }

    /// 動きが終わったら、髪を戻す（いまの角度から、バネで 0 へ）。
    func settleHair() {
        guard let h = layers["!後髪"] else { return }
        let from = hairAngle
        hairAngle = 0; hairVelocity = 0
        CATransaction.begin(); CATransaction.setDisableActions(true)
        h.setAffineTransform(.identity)
        CATransaction.commit()
        let a = CASpringAnimation(keyPath: "transform.rotation.z")
        a.fromValue = from; a.toValue = 0; a.damping = 5; a.stiffness = 60; a.mass = 1
        a.duration = a.settlingDuration
        h.add(a, forKey: "hairSettle")
    }

    // 視線: 黒目を、白目の中で、ほんの少し動かす。ときどき、はっきり横へ見て、戻る。
    private var gazeTimer: Timer?
    private func scheduleGaze() {
        gazeTimer?.invalidate()
        gazeTimer = Timer.scheduledTimer(withTimeInterval: .random(in: 1.8...5.5), repeats: false) { [weak self] _ in
            guard let self else { return }
            let glance = Double.random(in: 0...1) < 0.25 && self.segments.isEmpty
            if glance {
                let dx = CGFloat.random(in: 7...10) * (Bool.random() ? 1 : -1)
                self.moveGaze(dx: dx, dy: CGFloat.random(in: -2...1))
                Timer.scheduledTimer(withTimeInterval: .random(in: 0.7...1.4), repeats: false) { [weak self] _ in self?.moveGaze(dx: 0, dy: 0) }
            } else {
                self.moveGaze(dx: .random(in: -4...4), dy: .random(in: -1.5...1.5))
            }
            self.scheduleGaze()
        }
    }

    /// 黒目をずらす（キャンバス上の点数）。素早く（約 0.09 秒）動かす。
    private func moveGaze(dx: CGFloat, dy: CGFloat) {
        guard case .open = look.eyes else { return }
        CATransaction.begin(); CATransaction.setAnimationDuration(0.09)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        for (name, l) in layers where name.contains("!黒目") {
            l.transform = CATransform3DMakeTranslation(dx * scale, -dy * scale, 0)
        }
        CATransaction.commit()
    }

    /// まばたき: 3〜6 秒おき。ときどき（15%）、続けて 2 回。
    private func scheduleBlink() {
        blinkTimer?.invalidate()
        blinkTimer = Timer.scheduledTimer(withTimeInterval: .random(in: 3.0...6.2), repeats: false) { [weak self] _ in
            guard let self else { return }
            self.blinkOnce(double: Double.random(in: 0...1) < 0.15)
            self.scheduleBlink()
        }
    }

    private func blinkOnce(double: Bool) {
        guard case .open = look.eyes else { return }
        apply(blinking: true)
        Timer.scheduledTimer(withTimeInterval: 0.10, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.apply()
            if double { Timer.scheduledTimer(withTimeInterval: 0.13, repeats: false) { [weak self] _ in self?.blinkOnce(double: false) } }
        }
    }

    /// 待機のしぐさ: 20〜36 秒おきに、うなずくか、首をかしげる（話していないとき）。
    private func scheduleIdleGesture() {
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: .random(in: 20...36), repeats: false) { [weak self] _ in
            guard let self else { return }
            if self.segments.isEmpty && !self.thinking { self.perform(Double.random(in: 0...1) < 0.55 ? .nod : .playful) }
            self.scheduleIdleGesture()
        }
    }

    // MARK: 身振り（表情や状態に合わせた、小さな動き）

    enum Gesture { case hop, nod, playful, shy, droop }

    /// 値は、立ち絵の高さ 720 のときの点数。傾き(度)は、時計回りが正。下向きの移動が正。
    private func pose3D(ty: CGFloat = 0, rot: CGFloat = 0, sx: CGFloat = 1, sy: CGFloat = 1) -> NSValue {
        let k = frame.height / 720
        var t = CATransform3DIdentity
        t = CATransform3DTranslate(t, 0, -ty * k, 0)
        t = CATransform3DRotate(t, -rot * .pi / 180, 0, 0, 1)
        t = CATransform3DScale(t, sx, sy, 1)
        return NSValue(caTransform3D: t)
    }

    func perform(_ g: Gesture) {
        let id = pose3D()
        let (dur, times, values): (Double, [NSNumber], [NSValue])
        switch g {
        case .hop:      (dur, times, values) = (0.56, [0, 0.18, 0.5, 0.78, 1], [id, pose3D(ty: 2, sx: 1.012, sy: 0.988), pose3D(ty: -5, sx: 0.992, sy: 1.014), pose3D(ty: 1.5, sx: 1.008, sy: 0.993), id])
        case .nod:      (dur, times, values) = (0.36, [0, 0.45, 1], [id, pose3D(ty: 3, sx: 1.006, sy: 0.994), id])
        case .playful:  (dur, times, values) = (0.54, [0, 0.35, 0.72, 1], [id, pose3D(ty: -4, rot: 1.6), pose3D(ty: 1, rot: -0.8), id])
        case .shy:      (dur, times, values) = (0.72, [0, 0.3, 0.7, 1], [id, pose3D(ty: 1, rot: -1.3), pose3D(ty: 0.5, rot: 1.1), id])
        case .droop:    (dur, times, values) = (0.78, [0, 0.45, 1], [id, pose3D(ty: 4, sx: 1.006, sy: 0.992), id])
        }
        let a = CAKeyframeAnimation(keyPath: "transform")
        a.values = values; a.keyTimes = times; a.duration = dur
        a.timingFunctions = (1..<values.count).map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
        body.add(a, forKey: "gesture")
    }

    /// 返事を考えている間は、ほんの少し首をかしげる。
    func setThinking(_ on: Bool) {
        guard on != thinking else { return }
        thinking = on
        CATransaction.begin(); CATransaction.setAnimationDuration(0.3)
        body.transform = on ? CATransform3DRotate(CATransform3DIdentity, 1.5 * .pi / 180, 0, 0, 1) : CATransform3DIdentity
        CATransaction.commit()
    }

    private static func armPose(for e: Emotion) -> ArmPose? {
        switch e {
        case .happy: return .fists          // ぐっ
        case .surprised: return .palms      // わっ
        case .shy: return .fists            // 胸の前でもじもじ
        case .troubled: return .palms       // あわあわ
        case .worried, .neutral: return nil
        }
    }

    private static func gesture(for e: Emotion) -> Gesture? {
        switch e {
        case .happy, .surprised: return .hop
        case .shy: return .shy
        case .troubled, .worried: return .droop
        case .neutral: return nil
        }
    }

    // MARK: 口パク

    /// チャンクの再生開始の予定時刻とモーラを渡す。積まれた順に、終わるまで口を動かす。
    func queueSpeech(start: ContinuousClock.Instant, moras: [SynthesizedSpeech.Mora], emotion: Emotion) {
        segments.append((start, moras, emotion))
        setThinking(false)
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
        if shownEmotion != cur.emotion { shownEmotion = cur.emotion; set(emotion: cur.emotion); if let g = Self.gesture(for: cur.emotion) { perform(g); hairSwing(0.03) }; if let p = Self.armPose(for: cur.emotion) { armGesture(p, hold: 1.0) } }   // その文の声が鳴り始めるときに、表情を替える
        let t = (now - cur.start).seconds - lipSyncDelay
        let shape = LipSync.shape(at: t, moras: cur.moras)
        set(mouth: shape == .closed ? nil : shape)
    }

    /// 話しかけられている間の見た目（目を見開いて、聞いている）。
    func setListening(_ on: Bool) {
        if on {
            var l = Look(); l.eyes = .open(white: "白目見開き", pupil: "基本"); l.brow = "上がり眉"
            look = l
            perform(.nod)                       // 聞き始めに、小さくうなずく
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
