import AppKit

/// キャラの横に出す、字幕の吹き出し。クリックは素通しにする。
@MainActor
final class BubbleWindow: NSPanel {
    private let label = NSTextField(wrappingLabelWithString: "")
    private let maxWidth: CGFloat = 360

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 200, height: 60), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = true
        isFloatingPanel = true; hidesOnDeactivate = false; isReleasedWhenClosed = false
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

        let box = NSView()
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor(calibratedWhite: 1, alpha: 0.94).cgColor
        box.layer?.cornerRadius = 16
        box.layer?.borderWidth = 1
        box.layer?.borderColor = NSColor(calibratedRed: 0.55, green: 0.7, blue: 0.9, alpha: 1).cgColor
        label.font = .systemFont(ofSize: 15)
        label.textColor = NSColor(calibratedWhite: 0.15, alpha: 1)
        label.preferredMaxLayoutWidth = maxWidth - 28
        label.isSelectable = false
        box.addSubview(label)
        contentView = box
    }

    /// 文字を替えて、`anchor`（キャラのウィンドウ）の左上あたりに置く。空なら隠す。
    func show(_ text: String, near anchor: NSWindow) {
        guard !text.isEmpty else { orderOut(nil); return }
        label.stringValue = text
        let size = label.sizeThatFits(NSSize(width: maxWidth - 28, height: .greatestFiniteMagnitude))
        let w = min(maxWidth, size.width + 28), h = size.height + 24
        label.frame = NSRect(x: 14, y: 12, width: w - 28, height: size.height)
        let a = anchor.frame
        setFrame(NSRect(x: a.minX - w + 40, y: a.maxY - h - 120, width: w, height: h), display: true)
        orderFrontRegardless()
    }

    func hide() { orderOut(nil) }
}

/// 吹き出しに出す文字と、隠すタイミングを持つ。
@MainActor
final class BubbleController {
    private let window = BubbleWindow()
    private var text = ""
    private var gen = 0          // 古い予約を無効にするための世代

    /// 新しい返事が始まる。前の字幕を消す。
    func begin() { text = ""; gen += 1 }

    /// `delay` 秒後（その文の声が鳴り始めるとき）に、文を足して見せる。
    func add(_ sentence: String, after delay: Double, near anchor: NSWindow) {
        let g = gen
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [self] in
            MainActor.assumeIsolated {
                guard g == gen else { return }
                text += sentence; window.show(text, near: anchor)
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
