import Foundation

/// 同梱の llama-server（OpenAI 互換の HTTP）を、aun の中から起動・停止して、会話に使う LanguageModel。
/// 別プロセスなので、LLM が落ちても、キャラは落ちない。
public final class LlamaServerChat: LanguageModel, @unchecked Sendable {
    public let model: String
    private let modelPath: URL
    private let port: Int
    private let lock = NSLock()
    private var process: Process?
    private var base: URL { URL(string: "http://127.0.0.1:\(port)")! }

    public init(modelName: String, modelPath: URL, port: Int = 8765) { model = modelName; self.modelPath = modelPath; self.port = port }

    private func setProcess(_ p: Process?) { lock.lock(); defer { lock.unlock() }; process = p }
    private var current: Process? { lock.lock(); defer { lock.unlock() }; return process }

    /// llama-server を起動して、使えるようになるまで待つ。
    public func warmUp() async {
        if await isHealthy() { return }
        let p = Process()
        p.executableURL = LlamaRuntime.serverURL
        // --reasoning off: Qwen3 の「考える」出力を、声に出さない
        p.arguments = ["-m", modelPath.path, "--host", "127.0.0.1", "--port", String(port), "-c", "4096", "-ngl", "99", "--jinja", "--reasoning", "off", "--no-webui"]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return }
        setProcess(p)
        for _ in 0..<120 { if await isHealthy() { break }; try? await Task.sleep(for: .milliseconds(500)) }
    }

    public func stop() { current?.terminate(); setProcess(nil) }

    private func isHealthy() async -> Bool {
        var r = URLRequest(url: base.appendingPathComponent("health")); r.timeoutInterval = 1
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return false }
        return String(decoding: d, as: UTF8.self).contains("ok")
    }

    private func body(_ messages: [ChatMessage], stream: Bool, maxTokens: Int, temperature: Double) -> [String: Any] {
        ["stream": stream, "max_tokens": maxTokens, "temperature": temperature,
         "messages": messages.map { ["role": $0.role, "content": $0.content] }]
    }

    public func stream(messages: [ChatMessage], maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { cont in
            let task = Task {
                do {
                    var req = URLRequest(url: base.appendingPathComponent("v1/chat/completions"))
                    req.httpMethod = "POST"
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    req.httpBody = try JSONSerialization.data(withJSONObject: body(messages, stream: true, maxTokens: maxTokens, temperature: 0.8))
                    let (bytes, _) = try await URLSession.shared.bytes(for: req)
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" { break }
                        if let d = Self.delta(fromSSE: payload), !d.isEmpty { cont.yield(d) }
                    }
                    cont.finish()
                } catch { cont.finish(throwing: error) }
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }

    /// SSE の 1 行（JSON）から、増えた文字を取り出す。
    static func delta(fromSSE payload: String) -> String? {
        guard let j = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any],
              let c = (j["choices"] as? [[String: Any]])?.first, let d = c["delta"] as? [String: Any] else { return nil }
        return d["content"] as? String
    }

    public func completeJSON(messages: [ChatMessage], schema: [String: Any], timeout: TimeInterval) async throws -> String {
        var req = URLRequest(url: base.appendingPathComponent("v1/chat/completions"))
        req.httpMethod = "POST"; req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var b = body(messages, stream: false, maxTokens: 300, temperature: 0)
        b["response_format"] = ["type": "json_schema", "json_schema": ["name": "event", "strict": true, "schema": schema]]
        req.httpBody = try JSONSerialization.data(withJSONObject: b)
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let m = (j["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any], let content = m["content"] as? String else {
            throw NSError(domain: "aun", code: 21, userInfo: [NSLocalizedDescriptionKey: "LLM の答えを読めません"])
        }
        return content
    }
}
