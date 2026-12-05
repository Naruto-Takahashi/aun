import Foundation
import CryptoKit

/// 同梱用の LLM（llama.cpp の llama-server）と、そのモデル（GGUF）の置き場と、取得。
public enum LlamaRuntime {
    /// 固定する版。ファイルの中身は、sha256 で確かめる。
    public static let tag = "b13019"
    public static let archiveURL = URL(string: "https://github.com/ggml-org/llama.cpp/releases/download/\(tag)/llama-\(tag)-bin-macos-arm64.tar.gz")!
    public static let archiveSHA256 = "0e976435f32abaf81d92b5ca9854aa99e00c07f0309f127bc5334360bb5ce7b7"
    public static let approxRuntimeMB = 17

    public struct Model: Sendable, Equatable {
        public let id: String, label: String, file: String, url: URL, sha256: String, bytes: Int64
        public var sizeGB: Double { Double(bytes) / 1_073_741_824 }
    }
    public static let models: [Model] = [
        Model(id: "qwen3-4b-instruct-2507", label: "Qwen3 4B Instruct（軽め）", file: "Qwen3-4B-Instruct-2507-Q4_K_M.gguf",
              url: URL(string: "https://huggingface.co/unsloth/Qwen3-4B-Instruct-2507-GGUF/resolve/main/Qwen3-4B-Instruct-2507-Q4_K_M.gguf")!,
              sha256: "3605803b982cb64aead44f6c1b2ae36e3acdb41d8e46c8a94c6533bc4c67e597", bytes: 2_497_281_120),
        Model(id: "qwen3-8b", label: "Qwen3 8B（標準）", file: "Qwen3-8B-Q4_K_M.gguf",
              url: URL(string: "https://huggingface.co/Qwen/Qwen3-8B-GGUF/resolve/main/Qwen3-8B-Q4_K_M.gguf")!,
              sha256: "d98cdcbd03e17ce47681435b5150e34c1417f50b5c0019dd560e4882c5745785", bytes: 5_027_783_488),
    ]
    /// この Mac の RAM に合うモデル（実測は 32GB の Mac のみ。小さい RAM の目安は未検証）。
    public static func recommended(ramBytes: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Model {
        Double(ramBytes) / 1_073_741_824 < 12 ? models[0] : models[1]
    }

    public static var dir: URL { AppPaths.support.appendingPathComponent("llama") }
    public static var serverURL: URL { dir.appendingPathComponent("runtime/llama-\(tag)/llama-server") }
    public static func modelURL(_ m: Model) -> URL { dir.appendingPathComponent("models/\(m.file)") }
    public static var runtimeInstalled: Bool { FileManager.default.isExecutableFile(atPath: serverURL.path) }
    public static func modelInstalled(_ m: Model) -> Bool { FileManager.default.fileExists(atPath: modelURL(m).path) }

    public enum Failure: Error, LocalizedError {
        case badChecksum(String), http(Int), failed(String)
        public var errorDescription: String? {
            switch self {
            case .badChecksum(let n): "\(n) のチェックサムが合いません。取得を中止しました"
            case .http(let c): "取得先が \(c) を返しました"
            case .failed(let m): "取得に失敗しました: \(m)"
            }
        }
    }

    /// ファイルの sha256（大きいので、少しずつ読む）。
    static func sha256(of url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url); defer { try? h.close() }
        var hasher = SHA256()
        while let d = try h.read(upToCount: 4 << 20), !d.isEmpty { hasher.update(data: d) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// `url` を `dest` に取得する。途中からの再開と、sha256 の確認つき。`progress(0〜1)`。
    public static func download(_ url: URL, to dest: URL, sha256 expected: String, bytes: Int64?, progress: @escaping @Sendable (Double) -> Void) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        let part = dest.appendingPathExtension("part")
        if !fm.fileExists(atPath: part.path) { fm.createFile(atPath: part.path, contents: nil) }
        let have = (try fm.attributesOfItem(atPath: part.path)[.size] as? Int64) ?? 0
        var req = URLRequest(url: url)
        if have > 0 { req.setValue("bytes=\(have)-", forHTTPHeaderField: "Range") }
        let (stream, resp) = try await URLSession.shared.bytes(for: req)
        guard let http = resp as? HTTPURLResponse else { throw Failure.failed("応答がありません") }
        var written = have
        let fh = try FileHandle(forWritingTo: part)
        defer { try? fh.close() }
        if http.statusCode == 206 { try fh.seekToEnd() }
        else if http.statusCode == 200 { try fh.truncate(atOffset: 0); written = 0 }          // 再開できないので、最初から
        else if http.statusCode == 416 { written = have }                                      // もう全部ある
        else { throw Failure.http(http.statusCode) }
        let total = bytes ?? (http.expectedContentLength > 0 ? http.expectedContentLength + (http.statusCode == 206 ? have : 0) : 0)
        var buf = Data(); buf.reserveCapacity(1 << 20)
        var last = Date()
        if http.statusCode != 416 {
            for try await b in stream {
                buf.append(b)
                if buf.count >= 1 << 20 {
                    try fh.write(contentsOf: buf); written += Int64(buf.count); buf.removeAll(keepingCapacity: true)
                    if total > 0, Date().timeIntervalSince(last) > 0.3 { progress(Double(written) / Double(total)); last = Date() }
                }
                try Task.checkCancellation()
            }
            if !buf.isEmpty { try fh.write(contentsOf: buf); written += Int64(buf.count) }
        }
        try fh.close()
        guard try sha256(of: part) == expected else { try? fm.removeItem(at: part); throw Failure.badChecksum(dest.lastPathComponent) }
        try? fm.removeItem(at: dest)
        try fm.moveItem(at: part, to: dest)
        progress(1)
    }

    /// llama-server 本体を取得して、展開する。
    public static func installRuntime(progress: @escaping @Sendable (Double) -> Void) async throws {
        let fm = FileManager.default
        let archive = dir.appendingPathComponent("downloads/llama-\(tag).tar.gz")
        try await download(archiveURL, to: archive, sha256: archiveSHA256, bytes: nil, progress: progress)
        let out = dir.appendingPathComponent("runtime")
        try? fm.removeItem(at: out)
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        p.arguments = ["xzf", archive.path, "-C", out.path]
        try p.run(); p.waitUntilExit()
        guard p.terminationStatus == 0, runtimeInstalled else { throw Failure.failed("llama-server を展開できません") }
        try? fm.removeItem(at: archive)
    }

    public static func installModel(_ m: Model, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await download(m.url, to: modelURL(m), sha256: m.sha256, bytes: m.bytes, progress: progress)
    }
}
