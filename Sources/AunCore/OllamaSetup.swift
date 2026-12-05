import Foundation

/// Ollama の状態を見て、モデルを取得する（初期セットアップ用）。
public enum OllamaSetup {
    static let base = URL(string: "http://localhost:11434")!
    public static let downloadPage = URL(string: "https://ollama.com/download")!

    /// Ollama が入っているか（アプリの場所か、コマンド）。
    public static var isInstalled: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: "/Applications/Ollama.app")
            || ["/opt/homebrew/bin/ollama", "/usr/local/bin/ollama"].contains { fm.fileExists(atPath: $0) }
    }

    /// 動いていて、入っているモデルの名前（動いていなければ nil）。
    public static func installedModels() async -> [String]? {
        var req = URLRequest(url: base.appendingPathComponent("api/tags")); req.timeoutInterval = 1.5
        guard let (d, _) = try? await URLSession.shared.data(for: req),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let ms = j["models"] as? [[String: Any]] else { return nil }
        return ms.compactMap { $0["name"] as? String }
    }

    /// この Mac の RAM に合う、会話用のモデル（実測は 32GB の Mac のみ。小さい RAM の目安は未検証）。
    public static func recommendedModel(ramBytes: UInt64 = ProcessInfo.processInfo.physicalMemory) -> (name: String, sizeGB: Double) {
        let gb = Double(ramBytes) / 1_073_741_824
        if gb < 12 { return ("qwen3:4b-instruct-2507-q4_K_M", 2.5) }
        return ("qwen3:8b", 5.2)
    }

    /// モデルを取得する。`progress(進み 0〜1 または nil, 状態)`。Task のキャンセルで中止される。
    public static func pull(model: String, progress: @escaping @Sendable (Double?, String) -> Void) async throws {
        var req = URLRequest(url: base.appendingPathComponent("api/pull"))
        req.httpMethod = "POST"; req.timeoutInterval = 3600
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "stream": true])
        let (bytes, _) = try await URLSession.shared.bytes(for: req)
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard let j = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            if let e = j["error"] as? String { throw NSError(domain: "aun", code: 30, userInfo: [NSLocalizedDescriptionKey: "モデルの取得に失敗: \(e)"]) }
            let status = j["status"] as? String ?? ""
            if let total = j["total"] as? Double, total > 0, let done = j["completed"] as? Double { progress(done / total, status) }
            else if let total = j["total"] as? Int, total > 0, let done = j["completed"] as? Int { progress(Double(done) / Double(total), status) }
            else { progress(nil, status) }
        }
    }
}

/// 起動できる状態か。足りないものがあれば、セットアップの画面を出す。
public struct SetupStatus: Sendable {
    public var voice: VoiceDiscovery.Kind?
    public var ollamaRunning: Bool
    public var modelInstalled: Bool
    public init(voice: VoiceDiscovery.Kind?, ollamaRunning: Bool, modelInstalled: Bool) { self.voice = voice; self.ollamaRunning = ollamaRunning; self.modelInstalled = modelInstalled }
    public var ready: Bool { voice != nil && ollamaRunning && modelInstalled }

    /// aun に同梱する llama-server を使う場合: 本体とモデルが、取得済みか。
    public static func check(llama model: LlamaRuntime.Model) async -> SetupStatus {
        let v = await VoiceDiscovery.discover()
        return SetupStatus(voice: v?.kind, ollamaRunning: LlamaRuntime.runtimeInstalled, modelInstalled: LlamaRuntime.modelInstalled(model))
    }

    public static func check(model: String) async -> SetupStatus {
        let v = await VoiceDiscovery.discover()
        let models = await OllamaSetup.installedModels()
        let has = models?.contains { $0 == model || $0 == model + ":latest" } ?? false
        return SetupStatus(voice: v?.kind, ollamaRunning: models != nil, modelInstalled: has)
    }
}
