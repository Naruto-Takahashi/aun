import AunCore
import Foundation

private final class NullSink2: EventSink, @unchecked Sendable {
    func writableCalendarName() -> String? { "（計測）" }
    func exists(title: String, start: Date) async -> Bool { false }
    func save(_ draft: EventDraft) async throws -> String { fatalError("書き込みはしない") }
}

/// Ollama と同梱の llama-server で、同じ文を 1 回ずつ流して、速さと正しさを比べる（熱くしないよう、評価用の文だけを 1 回）。
func benchBackendCompare(ollamaModel: String, gguf: URL) async throws {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 10))!
    if !LlamaRuntime.runtimeInstalled { try await LlamaRuntime.installRuntime { _ in } }
    let llama = LlamaServerChat(modelName: "compare", modelPath: gguf)
    let backends: [(String, LLMEventExtractor)] = [("Ollama", LLMEventExtractor(model: ollamaModel)), ("llama-server", LLMEventExtractor(llm: llama))]
    print("== \(addHeldOutCases.count) 件 × 1 回（文字のまま）")
    for (name, ex) in backends {
        if name == "llama-server" { await llama.warmUp() }
        _ = try? await ex.extract("こんにちは")
        var ok = 0, neg = 0, negOK = 0; var lat: [Double] = []; var fails: [String] = []
        for c in addHeldOutCases {
            let flow = EventAddFlow(extractor: ex, sink: NullSink2(), calendar: cal, clock: { now })
            let t0 = ContinuousClock.now
            _ = await flow.handle(c.text)
            let ms = (ContinuousClock.now - t0).milliseconds
            let d = flow.pendingDraft
            if let e = c.expect {
                lat.append(ms)
                let cs = d.map { cal.dateComponents([.year, .month, .day, .hour, .minute], from: $0.start) }
                if let d, let cs, d.title.contains(e.title), cs.year == e.year, cs.month == e.month, cs.day == e.day, cs.hour == e.hour, cs.minute == e.minute { ok += 1 }
                else { fails.append("  ✘ 「\(c.text)」→ \(d?.title ?? "なし") \(cs.map { "\($0.month!)/\($0.day!) \($0.hour!):\($0.minute!)" } ?? "")") }
            } else {
                neg += 1; if d == nil { negOK += 1 } else { fails.append("  ✘ 追加ではないのに確認待ち「\(c.text)」") }
            }
        }
        lat.sort()
        print("\n--- \(name): 追加の発話 正解 \(ok)/\(lat.count) / 追加でない発話の見送り \(negOK)/\(neg)")
        if !lat.isEmpty { print(String(format: "所要時間: 中央値 %.0f ms / 最大 %.0f ms", lat[lat.count / 2], lat.last!)) }
        fails.forEach { print($0) }
    }
    llama.stop()
}
