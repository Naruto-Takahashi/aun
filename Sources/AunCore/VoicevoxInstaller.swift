import Foundation
import CryptoKit

/// VOICEVOX Core・ONNX Runtime・辞書・WhiteCUL の声を、公式のダウンローダーで取得する。
/// 利用規約は、ダウンローダーが出す文面をそのまま利用者に見せ、同意されたときだけ先へ進める。
public final class VoicevoxInstaller: @unchecked Sendable {
    /// バージョンは固定する（声のファイル名や、ダウンローダーの動きが変わらないように）。
    public static let version = "0.17.1"
    public static let onnxruntimeVersion = "1.17.3"
    public static let modelFile = "8.vvm"            // WhiteCUL を含む（約 59MB）
    public static let downloaderURL = URL(string: "https://github.com/VOICEVOX/voicevox_core/releases/download/\(version)/download-osx-arm64")!
    public static let downloaderSHA256 = "0ccc1c5260a9210e105134c58761dc6ae0f11b7a489de25d74408d45a2055e02"
    /// おおよその取得量（表示用）。
    public static let approxSizeMB = 190

    public enum Failure: Error, LocalizedError {
        case declined, badChecksum, failed(String), noWhiteCUL
        public var errorDescription: String? {
            switch self {
            case .declined: "利用規約に同意されなかったので、取得を中止しました"
            case .badChecksum: "ダウンローダーのチェックサムが合いません。取得を中止しました"
            case .failed(let m): "取得に失敗しました: \(m)"
            case .noWhiteCUL: "WhiteCUL の声が、取得したファイルに見つかりません"
            }
        }
    }

    private let root: URL, downloader: URL?
    private var downloadsDir: URL { root.deletingLastPathComponent().appendingPathComponent("downloads") }
    private var process: Process?
    private let lock = NSLock()
    private var cancelled = false

    /// `root`: 取得先（既定は Application Support の voicevox_core）。`downloader`: テスト用に、ダウンローダーを差し替える。
    public init(root: URL = AppPaths.voicevox, downloader: URL? = nil) { self.root = root; self.downloader = downloader }

    public static func isInstalled(root: URL = AppPaths.voicevox) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent("c_api/lib/libvoicevox_core.dylib").path)
            && FileManager.default.fileExists(atPath: root.appendingPathComponent("models/vvms/\(modelFile)").path)
    }

    public func cancel() { markCancelled()?.terminate() }
    private func markCancelled() -> Process? { lock.lock(); defer { lock.unlock() }; cancelled = true; return process }
    private func setProcess(_ p: Process?, resetCancel: Bool = false) { lock.lock(); defer { lock.unlock() }; process = p; if resetCancel { cancelled = false } }
    private var wasCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    /// 取得する。`consent(規約の文面)` が true を返したときだけ、同意として進める。`progress` は、経過の 1 行。
    public func install(consent: @escaping @Sendable (String) async -> Bool, progress: @escaping @Sendable (String) -> Void) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        let exe: URL
        if let d = downloader { exe = d } else { exe = try await fetchDownloader(progress: progress) }
        let partial = root.deletingLastPathComponent().appendingPathComponent("voicevox_core.partial")
        try? fm.removeItem(at: partial)
        try fm.createDirectory(at: partial.deletingLastPathComponent(), withIntermediateDirectories: true)

        let args = ["--only", "c-api", "onnxruntime", "dict", "models", "--models-pattern", Self.modelFile,
                    "--c-api-version", Self.version, "--onnxruntime-version", Self.onnxruntimeVersion, "-o", partial.path]
        do { try await run(exe, args: args, consent: consent, progress: progress) }
        catch { try? fm.removeItem(at: partial); throw error }       // 途中のものは残さない

        let metas = Process(); metas.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        metas.arguments = ["-p", partial.appendingPathComponent("models/vvms/\(Self.modelFile)").path, "metas.json"]
        let out = Pipe(); metas.standardOutput = out; metas.standardError = Pipe()
        if downloader == nil {
            try metas.run(); let data = out.fileHandleForReading.readDataToEndOfFile(); metas.waitUntilExit()
            guard String(decoding: data, as: UTF8.self).contains("WhiteCUL") else { throw Failure.noWhiteCUL }
        }
        try? fm.removeItem(at: root)
        try fm.moveItem(at: partial, to: root)
        progress("取得が終わりました")
    }

    private func fetchDownloader(progress: @escaping @Sendable (String) -> Void) async throws -> URL {
        let dest = downloadsDir.appendingPathComponent("download-osx-arm64")
        progress("ダウンローダーを取得しています")
        let (tmp, _) = try await URLSession.shared.download(from: Self.downloaderURL)
        let data = try Data(contentsOf: tmp)
        guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == Self.downloaderSHA256 else { throw Failure.badChecksum }
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dest.path)
        return dest
    }

    /// ダウンローダーを動かし、同意の問いが出たら、文面を見せて答える。
    private func run(_ exe: URL, args: [String], consent: @escaping @Sendable (String) async -> Bool, progress: @escaping @Sendable (String) -> Void) async throws {
        let p = Process(); p.executableURL = exe; p.arguments = args
        let inp = Pipe(), outp = Pipe()
        p.standardInput = inp; p.standardOutput = outp; p.standardError = outp
        setProcess(p, resetCancel: true)
        try p.run()
        defer { setProcess(nil) }

        var buffer = "", since = ""          // since: 直前の同意の問いから、いままでの出力
        var lineBuf = ""
        for try await sc in outp.fileHandleForReading.bytes.unicodeScalars {     // 1 文字ずつ。最後の空白を待たせない
            let ch = Character(sc)
            buffer.append(ch); since.append(ch); lineBuf.append(ch)
            if ch == "\n" || ch == "\r" {
                let t = Self.strip(lineBuf).trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { progress(t) }
                lineBuf = ""
            }
            if since.hasSuffix("[y,n,r] : ") {
                let terms = Self.strip(since)
                since = ""
                if await consent(terms) { try inp.fileHandleForWriting.write(contentsOf: Data("y\n".utf8)) }
                else {
                    try? inp.fileHandleForWriting.write(contentsOf: Data("n\n".utf8))
                    p.terminate(); throw Failure.declined
                }
            }
        }
        p.waitUntilExit()
        if wasCancelled { throw Failure.failed("中止しました") }
        if p.terminationStatus != 0 { throw Failure.failed("ダウンローダーが終了コード \(p.terminationStatus) で終わりました") }
    }

    /// 色のエスケープ記号を取り除く。
    static func strip(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{1B}\\[[0-9;]*[A-Za-z]", with: "", options: .regularExpression)
    }
}
