import AunCore
import Foundation
import FoundationModels

/// @Generable マクロは Xcode 本体が要る（Command Line Tools だけでは plugin が無い）ので、
/// 実行時にスキーマを組み立てる DynamicGenerationSchema を使う。
func benchStructFM(set: String, cases: [StructCase], greedy: Bool) async throws {
    guard case .available = SystemLanguageModel.default.availability else { print("fm unavailable"); return }
    func str(_ name: String, _ desc: String, anyOf: [String]? = nil) -> DynamicGenerationSchema.Property {
        let s: DynamicGenerationSchema = anyOf.map { DynamicGenerationSchema(name: name, anyOf: $0) }
            ?? DynamicGenerationSchema(type: String.self)
        return .init(name: name, description: desc, schema: s)
    }
    func int(_ name: String, _ desc: String) -> DynamicGenerationSchema.Property {
        .init(name: name, description: desc, schema: DynamicGenerationSchema(type: Int.self))
    }
    let root = DynamicGenerationSchema(name: "Intent", description: "発話の解析結果", properties: [
        str("intent", "操作の種類", anyOf: structIntents),
        str("date_kind", "日付の表現の種類", anyOf: ["none", "offset", "weekday", "absolute"]),
        str("title", "予定やタスクの名前だけ。なければ空文字"),
        str("location", "場所。なければ空文字"),
        int("shift_minutes", "ずらす分数。なければ 0"),
        int("day_offset", "今日0 明日1 あさって2"),
        str("weekday", "曜日の 1 文字。なければ空文字", anyOf: ["", "月", "火", "水", "木", "金", "土", "日"]), int("week_offset", "来週1 それ以外0"),
        int("month", "月 なし0"), int("day", "日 なし0"),
        int("hour", "24時間表記の時 なし-1"), int("minute", "分"),
    ])
    let schema = try GenerationSchema(root: root, dependencies: [])
    let clock = ContinuousClock()
    var results: [(StructCase, ParsedIntent, Score, Double)] = []
    for round in 0..<2 {
        results = []
        for c in cases {
            let session = LanguageModelSession(instructions: structSystem)
            let t0 = clock.now
            var raw = RawIntent()
            do {
                let o = try await session.respond(to: c.text, schema: schema, options: greedy ? GenerationOptions(sampling: .greedy) : GenerationOptions()).content
                raw.intent = try o.value(String.self, forProperty: "intent")
                raw.title = try o.value(String.self, forProperty: "title")
                raw.dateKind = try o.value(String.self, forProperty: "date_kind")
                raw.location = try o.value(String.self, forProperty: "location")
                raw.shiftMinutes = try o.value(Int.self, forProperty: "shift_minutes")
                raw.dayOffset = try o.value(Int.self, forProperty: "day_offset")
                raw.weekday = try o.value(String.self, forProperty: "weekday")
                raw.weekOffset = try o.value(Int.self, forProperty: "week_offset")
                raw.month = try o.value(Int.self, forProperty: "month")
                raw.day = try o.value(Int.self, forProperty: "day")
                raw.hour = try o.value(Int.self, forProperty: "hour")
                raw.minute = try o.value(Int.self, forProperty: "minute")
            } catch { raw.intent = "ERROR: \(error)" }
            let p = resolve(raw)
            if round == 1 && !score(c, p).date { print("   raw[\(c.text)] kind=\(raw.dateKind) dayOffset=\(raw.dayOffset) weekday=\(raw.weekday) weekOffset=\(raw.weekOffset) month=\(raw.month) day=\(raw.day)") }
            let ms = (clock.now - t0).milliseconds
            results.append((c, p, score(c, p), ms))
        }
        if round == 1 { report(label: "foundation-models\(greedy ? " greedy" : "") [\(set)]", results: results) }
    }
}
