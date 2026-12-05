import AppKit
import AunCore

// aun-app: キャラを画面に出す。
//   aun-app                         … 常駐ウィンドウ（待機: まばたき・呼吸）
//   aun-app --demo                  … TTS サーバーが要る。セリフを喋って、口パク・表情を確認する
//   aun-app --snapshot out.png [--emotion 嬉しい] [--mouth a]  … 見た目を PNG に書き出して終了

let args = Array(CommandLine.arguments.dropFirst())
func opt(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }

/// assets/whitecul を、カレントから親をたどって探す。
func findAssets() -> URL? {
    if let e = ProcessInfo.processInfo.environment["AUN_ASSETS"] { return URL(fileURLWithPath: e) }
    var dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    for _ in 0..<6 {
        let c = dir.appendingPathComponent("assets/whitecul")
        if FileManager.default.fileExists(atPath: c.appendingPathComponent("manifest.json").path) { return c }
        dir.deleteLastPathComponent()
    }
    return nil
}

final class PetWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    init(view: NSView) {
        super.init(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        contentView = view
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        isFloatingPanel = true; hidesOnDeactivate = false; isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    }
}

guard let assets = findAssets() else {
    print("assets/whitecul が見つかりません。scripts/psd_export.py で PSD を書き出してください。")
    exit(1)
}
let height = CGFloat(Double(opt("--height") ?? "") ?? 720)
let view = try CharacterView(assetsDir: assets, height: height)

if let out = opt("--snapshot") {
    if let e = opt("--emotion").flatMap(Emotion.init(rawValue:)) { view.set(emotion: e) }
    if let m = opt("--mouth").flatMap(MouthShape.init(rawValue:)) { view.set(mouth: m) }
    try view.snapshot(to: URL(fileURLWithPath: out), background: .white)
    print("snapshot: \(out)")
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let window = PetWindow(view: view)
if let screen = NSScreen.main {
    let f = screen.visibleFrame
    window.setFrameOrigin(NSPoint(x: f.maxX - window.frame.width - 24, y: f.minY))
}
window.orderFrontRegardless()
view.startIdle()

if args.contains("--demo") {
    let tts = VoicevoxClient()
    let player = AudioPlayer()
    try player.start()
    let lines: [(Emotion, String)] = [
        (.neutral, "こんにちは、マスター。今日も一日、よろしくお願いします。"),
        (.happy, "やりましたね。とても嬉しいです。"),
        (.worried, "少し心配です。無理をしていませんか。"),
        (.surprised, "えっ、本当ですか。驚きました。"),
        (.shy, "そんなに見つめられると、照れてしまいます。"),
        (.troubled, "うう、困りました。どうしましょう。"),
    ]
    Task {
        guard await tts.isUp() else { print("TTS サーバーが起動していません（scripts/tts_server.sh）"); exit(1) }
        for (emotion, text) in lines {
            view.set(emotion: emotion)
            guard let r = try? await tts.synthesize(text, style: emotion.voiceStyle) else { continue }
            print("[\(emotion.rawValue)] \(text)")
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                player.enqueue(samples: r.samples, sampleRate: r.sampleRate, started: {
                    let now = ContinuousClock.now
                    DispatchQueue.main.async { view.startSpeech(start: now, moras: r.moras) }
                }, finished: { _ in cont.resume() })
            }
            try? await Task.sleep(for: .milliseconds(700))
        }
        view.set(emotion: .neutral)
        try? await Task.sleep(for: .seconds(1))
        exit(0)
    }
}
app.run()
