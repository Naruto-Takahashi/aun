import AppKit
import AunCore

/// 吹き出しの色（感情ごと）。
struct BubbleStyle {
    let fill: NSColor, line: NSColor
    static func of(_ e: Emotion) -> BubbleStyle {
        func c(_ r: Int, _ g: Int, _ b: Int) -> NSColor { NSColor(calibratedRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1) }
        switch e {
        case .neutral: return .init(fill: c(255, 255, 255), line: c(74, 90, 115))
        case .happy: return .init(fill: c(255, 247, 230), line: c(232, 162, 58))
        case .worried: return .init(fill: c(234, 241, 255), line: c(91, 134, 214))
        case .surprised: return .init(fill: c(255, 251, 224), line: c(214, 176, 30))
        case .troubled: return .init(fill: c(241, 238, 252), line: c(138, 120, 208))
        case .shy: return .init(fill: c(255, 238, 243), line: c(229, 127, 160))
        }
    }
}

/// 四隅のうち右下だけを尖らせた角丸の箱。尖らせた角が、キャラへの吹き口になる。
final class BubbleBox: NSView {
    var style = BubbleStyle.of(.neutral) { didSet { needsDisplay = true } }
    var scale: CGFloat = 1 { didSet { needsDisplay = true } }
    private var radius: CGFloat { 18 * scale }
    private var lineWidth: CGFloat { max(1.5, 2 * scale) }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2), k = radius
        let p = NSBezierPath()
        p.move(to: NSPoint(x: r.minX + k, y: r.minY))
        p.line(to: NSPoint(x: r.maxX, y: r.minY))                                   // 右下は尖らせる
        p.line(to: NSPoint(x: r.maxX, y: r.maxY - k))
        p.appendArc(withCenter: NSPoint(x: r.maxX - k, y: r.maxY - k), radius: k, startAngle: 0, endAngle: 90)
        p.line(to: NSPoint(x: r.minX + k, y: r.maxY))
        p.appendArc(withCenter: NSPoint(x: r.minX + k, y: r.maxY - k), radius: k, startAngle: 90, endAngle: 180)
        p.line(to: NSPoint(x: r.minX, y: r.minY + k))
        p.appendArc(withCenter: NSPoint(x: r.minX + k, y: r.minY + k), radius: k, startAngle: 180, endAngle: 270)
        p.close()
        style.fill.setFill(); p.fill()
        style.line.setStroke(); p.lineWidth = lineWidth; p.lineJoinStyle = .miter; p.stroke()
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
        label.textColor = NSColor(calibratedWhite: 0.13, alpha: 1)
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
        let w = min(maxWidth, size.width + 2 * px), h = size.height + 2 * py
        label.frame = NSRect(x: px, y: py, width: w - 2 * px, height: size.height)
        let a = (anchor as? PetWindow)?.charFrame ?? anchor.frame      // 余白を除いた、キャラそのものの枠
        setFrame(NSRect(x: a.minX - w + 40 * scale, y: a.maxY - h - 120 * scale, width: w, height: h), display: true)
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
