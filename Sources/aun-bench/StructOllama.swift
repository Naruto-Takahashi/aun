import AunCore
import Foundation

func benchStructOllama(model: String, set: String, cases: [StructCase]) async throws {
    func int(_ d: String) -> [String: Any] { ["type": "integer", "description": d] }
    let schema: [String: Any] = [
        "type": "object",
        "properties": [
            "intent": ["type": "string", "enum": structIntents],
            "date_kind": ["type": "string", "enum": ["none", "offset", "weekday", "absolute"]],
            "title": ["type": "string"], "location": ["type": "string"],
            "shift_minutes": int("ずらす分数"),
            "day_offset": int("今日0 明日1 あさって2"),
            "weekday": ["type": "string", "enum": ["", "月", "火", "水", "木", "金", "土", "日"]], "week_offset": int("来週1 それ以外0"),
            "month": int("月 なし0"), "day": int("日 なし0"),
            "hour": int("24時間表記の時 なし-1"), "minute": int("分"),
        ],
        "required": ["intent", "date_kind", "title", "location", "shift_minutes", "day_offset", "weekday",
                     "week_offset", "month", "day", "hour", "minute"],
    ]
    let clock = ContinuousClock()
    var results: [(StructCase, ParsedIntent, Score, Double)] = []
    for round in 0..<2 {
        results = []
        for c in cases {
            var req = URLRequest(url: URL(string: "http://localhost:11434/api/chat")!)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = [
                "model": model, "stream": false, "think": false, "keep_alive": "10m",
                "format": schema, "options": ["temperature": 0],
                "messages": [["role": "system", "content": structSystem], ["role": "user", "content": c.text]],
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let t0 = clock.now
            let (data, _) = try await URLSession.shared.data(for: req)
            let ms = (clock.now - t0).milliseconds
            var raw = RawIntent()
            if let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let m = j["message"] as? [String: Any], let content = m["content"] as? String,
               let cd = content.data(using: .utf8),
               let o = try? JSONSerialization.jsonObject(with: cd) as? [String: Any] {
                raw.intent = o["intent"] as? String ?? ""
                raw.title = o["title"] as? String ?? ""
                raw.dateKind = o["date_kind"] as? String ?? "none"
                raw.location = o["location"] as? String ?? ""
                raw.shiftMinutes = o["shift_minutes"] as? Int ?? 0
                raw.dayOffset = o["day_offset"] as? Int ?? -1
                raw.weekday = o["weekday"] as? String ?? ""
                raw.weekOffset = o["week_offset"] as? Int ?? 0
                raw.month = o["month"] as? Int ?? 0
                raw.day = o["day"] as? Int ?? 0
                raw.hour = o["hour"] as? Int ?? -1
                raw.minute = o["minute"] as? Int ?? 0
            }
            let p = resolve(raw)
            if round == 1 && !score(c, p).date { print("   raw[\(c.text)] kind=\(raw.dateKind) dayOffset=\(raw.dayOffset) weekday=\(raw.weekday) weekOffset=\(raw.weekOffset) month=\(raw.month) day=\(raw.day)") }
            results.append((c, p, score(c, p), ms))
        }
        if round == 1 { report(label: "ollama \(model) [\(set)]", results: results) }  // 1 周目はロード込みなので捨てる
    }
}
