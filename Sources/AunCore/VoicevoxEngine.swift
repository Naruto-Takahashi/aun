import Foundation

/// 入っている VOICEVOX アプリ（エンジン、既定は 127.0.0.1:50021）に、合成を頼む。
/// 声は WhiteCUL を名前で探し、スタイルの名前から ID を決める（ID は環境で変わりうる）。
public final class VoicevoxEngine: @unchecked Sendable, SpeechBackend {
    private let base: URL
    private let lock = NSLock()
    private var ids: [Int: Int]?       // 内部のスタイル（styleNormal など）→ エンジンのスタイル ID

    /// WhiteCUL のスタイル名（VoicevoxClient.styleNormal などと対応）。
    static let styleNames: [Int: String] = [
        VoicevoxClient.styleNormal: "ノーマル", VoicevoxClient.styleHappy: "たのしい",
        VoicevoxClient.styleSad: "かなしい", VoicevoxClient.styleCry: "びえーん",
    ]

    public init(port: Int = 50021) { base = URL(string: "http://127.0.0.1:\(port)")! }

    /// 本物の VOICEVOX エンジンで、WhiteCUL の声があるか。（同じポートの別のサーバーを、取り違えない）
    public func isUp() async -> Bool { await resolveIDs() != nil }

    /// 話者の一覧から、WhiteCUL のスタイル ID を引く。一覧の形が違えば nil。
    static func whiteCULIDs(from speakers: Any) -> [Int: Int]? {
        guard let list = speakers as? [[String: Any]],
              let w = list.first(where: { ($0["name"] as? String) == "WhiteCUL" }),
              let styles = w["styles"] as? [[String: Any]] else { return nil }
        var out: [Int: Int] = [:]
        for (key, name) in styleNames {
            if let s = styles.first(where: { ($0["name"] as? String) == name }), let id = s["id"] as? Int { out[key] = id }
        }
        return out[VoicevoxClient.styleNormal] == nil ? nil : out
    }

    private func cachedIDs() -> [Int: Int]? { lock.lock(); defer { lock.unlock() }; return ids }
    private func store(_ m: [Int: Int]) { lock.lock(); defer { lock.unlock() }; ids = m }

    private func resolveIDs() async -> [Int: Int]? {
        if let cached = cachedIDs() { return cached }
        var vr = URLRequest(url: base.appendingPathComponent("version")); vr.timeoutInterval = 1.5
        guard let (vd, vresp) = try? await URLSession.shared.data(for: vr), (vresp as? HTTPURLResponse)?.statusCode == 200,
              (try? JSONSerialization.jsonObject(with: vd, options: .fragmentsAllowed)) is String else { return nil }
        var sr = URLRequest(url: base.appendingPathComponent("speakers")); sr.timeoutInterval = 3
        guard let (sd, _) = try? await URLSession.shared.data(for: sr),
              let j = try? JSONSerialization.jsonObject(with: sd), let m = Self.whiteCULIDs(from: j) else { return nil }
        store(m)
        return m
    }

    public func synthesize(_ text: String, style: Int, speed: Double) async throws -> VoicevoxClient.Result {
        guard let map = await resolveIDs() else { throw NSError(domain: "voicevox", code: 2, userInfo: [NSLocalizedDescriptionKey: "VOICEVOX のエンジンに WhiteCUL の声が見つかりません"]) }
        let sid = map[style] ?? map[VoicevoxClient.styleNormal]!
        var qc = URLComponents(url: base.appendingPathComponent("audio_query"), resolvingAgainstBaseURL: false)!
        qc.queryItems = [URLQueryItem(name: "text", value: text), URLQueryItem(name: "speaker", value: String(sid))]
        var qreq = URLRequest(url: qc.url!); qreq.httpMethod = "POST"
        let (qd, qresp) = try await URLSession.shared.data(for: qreq)
        guard (qresp as? HTTPURLResponse)?.statusCode == 200, var q = try JSONSerialization.jsonObject(with: qd) as? [String: Any] else {
            throw NSError(domain: "voicevox", code: 3, userInfo: [NSLocalizedDescriptionKey: "audio_query に失敗: \(text)"])
        }
        q["speedScale"] = speed
        let moras = VoicevoxNative.moras(from: q, speed: speed)
        var sc = URLComponents(url: base.appendingPathComponent("synthesis"), resolvingAgainstBaseURL: false)!
        sc.queryItems = [URLQueryItem(name: "speaker", value: String(sid))]
        var sreq = URLRequest(url: sc.url!); sreq.httpMethod = "POST"
        sreq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        sreq.httpBody = try JSONSerialization.data(withJSONObject: q)
        let (wav, sresp) = try await URLSession.shared.data(for: sreq)
        guard (sresp as? HTTPURLResponse)?.statusCode == 200 else {
            throw NSError(domain: "voicevox", code: 4, userInfo: [NSLocalizedDescriptionKey: "synthesis に失敗: \(text)"])
        }
        let (samples, rate) = try VoicevoxClient.parseWAV(wav)
        return VoicevoxClient.Result(samples: samples, sampleRate: rate, moras: moras)
    }
}
