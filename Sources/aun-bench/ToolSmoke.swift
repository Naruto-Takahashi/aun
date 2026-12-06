import AunCore
import Foundation

/// llama-server に `tools` を渡して、道具を呼ぶべき発話と、呼ばない発話を、正しく分けられるかを見る（各 1 回）。
func benchToolSmoke(gguf: URL) async throws {
    if !LlamaRuntime.runtimeInstalled { try await LlamaRuntime.installRuntime { _ in } }
    let chat = LlamaServerChat(modelName: "tool", modelPath: gguf)
    await chat.warmUp()
    defer { chat.stop() }
    let tools: [[String: Any]] = [[
        "type": "function",
        "function": [
            "name": "web_search",
            "description": "ウェブで調べる。最新の出来事、天気、ニュース、知らない固有名詞など、自分の知識では答えられないときだけ使う。",
            "parameters": ["type": "object", "properties": ["query": ["type": "string", "description": "検索語。個人の予定や名前は入れない"]], "required": ["query"]],
        ],
    ]]
    let cases: [(String, Bool)] = [
        ("今日の東京の天気を教えて", true), ("最新の macOS のバージョンっていくつ？", true), ("昨日のワールドカップの結果は？", true),
        ("こんにちは", false), ("2 たす 3 は？", false), ("ちょっと疲れたなあ", false), ("明日の10時に歯医者って言ったよね？", false),
    ]
    var ok = 0
    for (text, want) in cases {
        let body: [String: Any] = ["model": "tool", "messages": [["role": "system", "content": "あなたは親しみやすい秘書の WhiteCUL です。短く答える。"], ["role": "user", "content": text]], "tools": tools, "max_tokens": 120, "temperature": 0]
        var req = URLRequest(url: URL(string: "http://127.0.0.1:8765/v1/chat/completions")!)
        req.httpMethod = "POST"; req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let t0 = ContinuousClock.now
        let (data, _) = try await URLSession.shared.data(for: req)
        let ms = (ContinuousClock.now - t0).milliseconds
        let msg = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]).flatMap { ($0["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any] }
        let calls = msg?["tool_calls"] as? [[String: Any]]
        let called = !(calls ?? []).isEmpty
        let args = (calls?.first?["function"] as? [String: Any])?["arguments"] as? String ?? ""
        let good = called == want
        if good { ok += 1 }
        print("\(good ? "○" : "✘") 「\(text)」 期待 \(want ? "検索" : "検索しない") → \(called ? "検索 \(args)" : "返事: \((msg?["content"] as? String ?? "").prefix(40))") (\(Int(ms)) ms)")
    }
    print("分け方が合っていた: \(ok)/\(cases.count)")
}
