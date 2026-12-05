import Foundation

/// Ollama（localhost:11434）の /api/chat をストリームで使う会話用の LanguageModel。
public final class OllamaChat: LanguageModel, @unchecked Sendable {
    public let model: String
    private let url = URL(string: "http://localhost:11434/api/chat")!

    public init(model: String = "qwen3:4b-instruct-2507-q4_K_M") { self.model = model }

    /// モデルを読み込んでおく（初回のロードを TTFA から外す）。
    public func warmUp() async {
        await unloadOthers()
        _ = try? await collect(messages: [ChatMessage(role: "user", content: "。")], maxTokens: 1)
    }

    /// 使わないモデルを解放する（メモリの節約。ほかのモデルが読み込まれたままだと、合計が大きくなる）。
    public func unloadOthers() async {
        guard let (data, _) = try? await URLSession.shared.data(from: URL(string: "http://localhost:11434/api/ps")!),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = j["models"] as? [[String: Any]] else { return }
        for m in models {
            guard let name = m["name"] as? String, name != model else { continue }
            var req = URLRequest(url: URL(string: "http://localhost:11434/api/generate")!)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: ["model": name, "keep_alive": 0])
            _ = try? await URLSession.shared.data(for: req)
        }
    }

    /// Task のキャンセルで、接続ごと中止される。
    public func stream(messages: [ChatMessage], maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { cont in
            let task = Task {
                do {
                    var req = URLRequest(url: url)
                    req.httpMethod = "POST"
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    let body: [String: Any] = [
                        "model": model, "stream": true, "think": false, "keep_alive": "30m",
                        "options": ["num_predict": maxTokens, "temperature": 0.8, "num_ctx": 4096],
                        "messages": messages.map { ["role": $0.role, "content": $0.content] },
                    ]
                    req.httpBody = try JSONSerialization.data(withJSONObject: body)
                    let (bytes, _) = try await URLSession.shared.bytes(for: req)
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard let d = line.data(using: .utf8),
                              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
                        if let m = j["message"] as? [String: Any], let c = m["content"] as? String, !c.isEmpty {
                            cont.yield(c)
                        }
                        if j["done"] as? Bool == true { break }
                    }
                    cont.finish()
                } catch {
                    cont.finish(throwing: error)
                }
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }

    /// スキーマに沿った JSON を、1 回で返す（温度 0）。
    public func completeJSON(messages: [ChatMessage], schema: [String: Any], timeout: TimeInterval) async throws -> String {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": model, "stream": false, "think": false, "keep_alive": "30m",
            "format": schema, "options": ["temperature": 0, "num_ctx": 4096],
            "messages": messages.map { ["role": $0.role, "content": $0.content] },
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let m = j["message"] as? [String: Any], let content = m["content"] as? String else {
            throw NSError(domain: "aun", code: 20, userInfo: [NSLocalizedDescriptionKey: "LLM の答えを読めません"])
        }
        return content
    }
}
