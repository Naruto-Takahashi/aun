import Foundation

/// scripts/tts_server.py（VOICEVOX Core、WhiteCUL）に合成を頼む（試作用。C API 直結に置き換える予定）。
public final class VoicevoxClient: @unchecked Sendable {
    public struct Result: Sendable {
        public let samples: [Float]
        public let sampleRate: Double
        public let moras: SynthesizedSpeech.Mora.List
    }
    public static let styleNormal = 23, styleHappy = 24, styleSad = 25, styleCry = 26

    private let url: URL
    public init(port: Int = 50021) { url = URL(string: "http://127.0.0.1:\(port)")! }

    public func isUp() async -> Bool {
        var req = URLRequest(url: url); req.timeoutInterval = 1
        return (try? await URLSession.shared.data(for: req)) != nil
    }

    public func synthesize(_ text: String, style: Int = styleNormal, speed: Double = 1.1) async throws -> Result {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = try JSONSerialization.data(withJSONObject: ["text": text, "style": style, "speed": speed])
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw NSError(domain: "voicevox", code: 1, userInfo: [NSLocalizedDescriptionKey: "tts failed: \(text)"])
        }
        let (samples, rate) = try Self.parseWAV(data)
        var moras: SynthesizedSpeech.Mora.List = []
        if let h = http.value(forHTTPHeaderField: "X-Moras"), let d = h.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
            for m in arr {
                guard let t = m["t"] as? String, let s = m["s"] as? Double, let e = m["e"] as? Double else { continue }
                moras.append(.init(text: t, vowel: m["v"] as? String ?? "", start: .seconds(s), end: .seconds(e)))
            }
        }
        return Result(samples: samples, sampleRate: rate, moras: moras)
    }

    /// 16bit PCM モノラルの WAV を Float に直す。
    static func parseWAV(_ d: Data) throws -> ([Float], Double) {
        func u32(_ o: Int) -> Int { Int(d[o]) | Int(d[o+1]) << 8 | Int(d[o+2]) << 16 | Int(d[o+3]) << 24 }
        var pos = 12
        var rate = 24000.0
        while pos + 8 <= d.count {
            let id = String(decoding: d[pos..<pos+4], as: UTF8.self)
            let size = u32(pos + 4)
            if id == "fmt " { rate = Double(u32(pos + 12)) }
            if id == "data" {
                let n = min(size, d.count - pos - 8) / 2
                var out = [Float](repeating: 0, count: n)
                let base = pos + 8
                for i in 0..<n {
                    let v = UInt16(d[base + 2 * i]) | UInt16(d[base + 2 * i + 1]) << 8
                    out[i] = Float(Int16(bitPattern: v)) / 32768
                }
                return (out, rate)
            }
            pos += 8 + size + (size & 1)
        }
        throw NSError(domain: "voicevox", code: 2, userInfo: [NSLocalizedDescriptionKey: "bad wav"])
    }
}

extension SynthesizedSpeech.Mora {
    public typealias List = [SynthesizedSpeech.Mora]
}
