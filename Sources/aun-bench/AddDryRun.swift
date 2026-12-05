import AunCore
import Foundation

/// 予定の追加を、実際の LLM で抜き出して、復唱まで作る。カレンダーには書かない（書き込み口は偽物）。
private final class NullSink: EventSink, @unchecked Sendable {
    func writableCalendarName() -> String? { "（試し）" }
    func exists(title: String, start: Date) async -> Bool { false }
    func save(_ draft: EventDraft) async throws -> String { fatalError("書き込みはしない") }
}

func benchAddDryRun(model: String, texts: [String]) async throws {
    let ex = OllamaEventExtractor(model: model)
    _ = try? await ex.extract("こんにちは")      // ロードを除く
    for t in texts {
        if let raw = try? await ex.extract(t) { print("   raw: \(raw)") }
        let flow = EventAddFlow(extractor: ex, sink: NullSink())
        let t0 = ContinuousClock.now
        let r = await flow.handle(t)
        let ms = (ContinuousClock.now - t0).milliseconds
        print(String(format: "%5.0fms  「%@」 → %@", ms, t, r ?? "（対象外。通常の会話へ）"))
    }
}
