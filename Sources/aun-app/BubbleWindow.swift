import AppKit
import AunCore

/// 吹き出しの色（感情ごと）。`accent` は縁と色味、`tint` は背景に薄く重ねる色。
struct BubbleStyle {
    let accent: NSColor
    static func of(_ e: Emotion) -> BubbleStyle {
        func c(_ r: Int, _ g: Int, _ b: Int) -> NSColor { NSColor(calibratedRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1) }
        switch e {
        case .neutral: return .init(accent: c(110, 150, 220))
        case .happy: return .init(accent: c(240, 170, 60))
        case .worried: return .init(accent: c(90, 140, 230))
        case .surprised: return .init(accent: c(225, 190, 40))
        case .troubled: return .init(accent: c(150, 125, 225))
        case .shy: return .init(accent: c(240, 125, 165))
        }
    }
}

/// 吹き出しの見た目の数値。
enum BubbleTune {
    static let radius: CGFloat = 16          // 角の丸み
    static let tintAlpha: CGFloat = 0.14     // 感情の色を、背景に重ねる濃さ
    static let lineAlpha: CGFloat = 0.85     // 縁の濃さ
}

/// すりガラスの角丸の箱。
final class BubbleBox: NSVisualEffectView {
    var style = BubbleStyle.of(.neutral) { didSet { restyle() } }
    var scale: CGFloat = 1 { didSet { needsLayout = true } }
    var sharpOnRight = true { didSet { needsLayout = true } }
    private let tint = CAShapeLayer(), line = CAShapeLayer(), mask = CAShapeLayer()
    private var lineWidth: CGFloat { max(1.2, 1.5 * scale) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .popover; blendingMode = .behindWindow; state = .active
        wantsLayer = true
        tint.lineWidth = 0; line.fillColor = nil
        layer?.addSublayer(tint); layer?.addSublayer(line)
        layer?.mask = mask
        restyle()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func restyle() {
        tint.fillColor = style.accent.withAlphaComponent(BubbleTune.tintAlpha).cgColor
        line.strokeColor = style.accent.withAlphaComponent(BubbleTune.lineAlpha).cgColor
    }

    override func layout() {
        super.layout()
        let path = outline(in: bounds)
        mask.path = path; tint.path = path; line.path = path
        line.lineWidth = lineWidth * 2          // 外半分はマスクで切れるので、倍にして内側の太さを保つ
        CATransaction.begin(); CATransaction.setDisableActions(true)
        [tint, line, mask].forEach { $0.frame = bounds }
        CATransaction.commit()
        window?.invalidateShadow()
    }

    /// 角丸の箱。キャラに近い側の下の角だけ、尖らせる（`sharpOnRight` なら右下、でなければ左下）。
    private func outline(in r: NSRect) -> CGPath {
        let k = BubbleTune.radius * scale
        let p = CGMutablePath()
        let right = sharpOnRight
        p.move(to: CGPoint(x: r.minX + (right ? k : 0), y: r.minY))
        if right {
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY), radius: k)
            p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.minY), radius: k)
            p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY), radius: k)
        } else {
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.maxY), radius: k)
            p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY), radius: k)
            p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.minY), radius: k)
        }
        p.closeSubpath()
        return p
    }
}

/// キャラの横に出す、字幕の吹き出し。クリックは素通しにする。
@MainActor
final class BubbleWindow: NSPanel {
    private let label = NSTextField(wrappingLabelWithString: "")
    private let box = BubbleBox()
    /// キャラの大きさに合わせた倍率（大きさ 100% で 1）。文字・余白・角を、まとめて拡大・縮小する。
    var scale: CGFloat = 1 { didSet { box.scale = scale; applyFont() } }
    var fontSize: CGFloat = 15 { didSet { applyFont() } }
    private var maxWidth: CGFloat { 360 * scale }
    private func applyFont() { label.font = .systemFont(ofSize: fontSize * scale, weight: .medium) }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 200, height: 60), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = true
        isFloatingPanel = true; hidesOnDeactivate = false; isReleasedWhenClosed = false
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

        label.font = .systemFont(ofSize: 15, weight: .medium)
        label.textColor = .labelColor
        label.isSelectable = false
        box.addSubview(label)
        contentView = box
    }

    /// 文字を替えて、`anchor`（キャラのウィンドウ）の左上あたりに置く。空なら隠す。
    func show(_ text: String, emotion: Emotion, near anchor: NSWindow) {
        guard !text.isEmpty else { orderOut(nil); return }
        label.stringValue = text
        box.style = BubbleStyle.of(emotion)
        let px = 14 * scale, py = 12 * scale
        label.preferredMaxLayoutWidth = maxWidth - 2 * px
        let size = label.sizeThatFits(NSSize(width: maxWidth - 2 * px, height: .greatestFiniteMagnitude))
        let body = min(maxWidth, size.width + 2 * px)
        let w = body, h = size.height + 2 * py
        let a = (anchor as? PetWindow)?.charFrame ?? anchor.frame      // 余白を除いた、キャラそのものの枠
        let y = a.maxY - h - 120 * scale
        // 既定はキャラの左。左に入りきらないとき（画面の左端）は、右に出す。
        let screen = (anchor.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let margin = 8 * scale
        var x = a.minX - w + 40 * scale
        var onLeft = true
        if x < screen.minX + margin { onLeft = false; x = a.maxX - 40 * scale }
        if screen.width > 0 { x = min(max(x, screen.minX + margin), screen.maxX - w - margin) }
        let yy = screen.height > 0 ? min(max(y, screen.minY + margin), screen.maxY - h - margin) : y
        box.sharpOnRight = onLeft              // 左に出すなら右下、右に出すなら左下を尖らせる（キャラ側）
        label.frame = NSRect(x: px, y: py, width: body - 2 * px, height: size.height)
        setFrame(NSRect(x: x, y: yy, width: w, height: h), display: true)
        box.needsLayout = true
        orderFrontRegardless()
    }

    func hide() { orderOut(nil) }
}

/// 吹き出しに出す文字と、隠すタイミングを持つ。
@MainActor
final class BubbleController {
    private let window = BubbleWindow()
    /// 吹き出しを出すか（オフなら、声だけ）。
    var enabled = true { didSet { if !enabled { window.hide() } } }
    var fontSize: CGFloat { get { window.fontSize } set { window.fontSize = newValue } }
    /// キャラの高さ（720 で等倍）に合わせて、吹き出しも拡大・縮小する。さらに、利用者が決めた倍率（`userScale`）を掛ける。
    private var follow = CGFloat(1)
    var userScale: CGFloat = 1 { didSet { window.scale = follow * userScale } }
    func follow(characterHeight h: CGFloat) { follow = h / 720; window.scale = follow * userScale }
    private var text = ""
    private var gen = 0          // 古い予約を無効にするための世代

    /// 大きさの確認用に、見本の文を出す（しばらくして消える）。
    func sample(near anchor: NSWindow) {
        gen += 1; text = ""
        window.show("こんにちは。吹き出しは、こんな大きさです。", emotion: .neutral, near: anchor)
        end(hideAfter: 2.5)
    }

    /// 新しい返事が始まる。前の字幕を消す。
    func begin() { text = ""; gen += 1 }

    /// `delay` 秒後（その文の声が鳴り始めるとき）に、文を足して見せる。
    func add(_ sentence: String, emotion: Emotion, after delay: Double, near anchor: NSWindow) {
        let g = gen
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [self] in
            MainActor.assumeIsolated {
                guard g == gen else { return }
                text += sentence
                guard enabled else { return }
                window.show(text, emotion: emotion, near: anchor)
            }
        }
    }

    /// 返事が終わった（または割り込まれた）。しばらくしてから隠す。
    func end(hideAfter seconds: Double) {
        gen += 1
        let g = gen
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [self] in
            MainActor.assumeIsolated { if g == gen { window.hide() } }
        }
    }
}
