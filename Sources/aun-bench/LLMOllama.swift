import AunCore
import Foundation

/// Ollama（localhost:11434）の /api/chat をストリームで叩き、TTFT・生成速度を測る。
func benchOllama(model: String, rounds: Int = 3) async throws {
    let prompts = [
        "今日の予定は会議が2件です。一言で伝えて。",
        "来週火曜15時に歯医者、を予定として復唱して。",
        "明日の天気が不安です。励ますひとことをお願い。長めに3文で。",
    ]
    let system = "あなたは親しみやすい日本語の秘書です。返事は1〜2文で短く。"
    let clock = ContinuousClock()
    for r in 0..<rounds {
        for p in prompts {
            var req = URLRequest(url: URL(string: "http://localhost:11434/api/chat")!)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = [
                "model": model, "stream": true, "keep_alive": "10m",
                "think": false,
                "options": ["num_predict": 120, "temperature": 0.3],
                "messages": [["role": "system", "content": system], ["role": "user", "content": p]],
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let t0 = clock.now
            let (bytes, _) = try await URLSession.shared.bytes(for: req)
            var first: Duration?
            var text = ""
            var evalCount = 0
            var evalNs = 0.0
            for try await line in bytes.lines {
                guard let d = line.data(using: .utf8),
                      let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
                if let m = j["message"] as? [String: Any], let c = m["content"] as? String, !c.isEmpty {
                    if first == nil { first = clock.now - t0 }
                    text += c
                }
                if j["done"] as? Bool == true {
                    evalCount = j["eval_count"] as? Int ?? 0
                    evalNs = j["eval_duration"] as? Double ?? 0
                }
            }
            let total = clock.now - t0
            let tps = evalNs > 0 ? Double(evalCount) / (evalNs / 1e9) : 0
            print("ollama \(model) r\(r) TTFT=\(String(format: "%.0f", first?.milliseconds ?? -1))ms total=\(String(format: "%.0f", total.milliseconds))ms tok/s=\(String(format: "%.0f", tps)) chars=\(text.count)")
        }
    }
}
