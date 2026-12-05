import Foundation

/// Ollama（会話と同じモデル）に、発話から予定の言葉を抜き出させる。日付の計算はさせない。
public final class OllamaEventExtractor: EventExtracting, @unchecked Sendable {
    public let model: String
    public init(model: String) { self.model = model }

    static let system = """
    あなたは日本語の秘書の「予定の抜き出し器」です。ユーザーの発話が、日時のある予定を足す依頼なら intent を add_event に、そうでなければ other にします。
    日付は計算せず、言葉のとおりに抜き出す。まず date_kind を選ぶ:
    - none: 日付の指定がない
    - offset: 「今日・明日・あさって」など日数で言うもの。day_offset（今日0、明日1、あさって2）だけを使う
    - weekday: 「金曜」「来週火曜」。weekday（月火水木金土日の 1 文字）と week_offset（来週なら1、再来週なら2、それ以外は0）だけを使う
    - absolute: 「12月20日」。month と day だけを使う
    選んだ種類に使わない項目は 0 にする。
    時刻は hour に、言われた数字のまま入れる（午後3時なら3、15時なら15、朝9時なら9、なしは -1）と minute。午前・朝と言われたら ampm を am、午後・夜と言われたら pm、言われていなければ空文字にする。
    title は予定の名前だけ（日時や助詞、「入れて」などを含めない）。ないときは空文字。
    """

    static var schema: [String: Any] {
        func int(_ d: String) -> [String: Any] { ["type": "integer", "description": d] }
        return [
            "type": "object",
            "properties": [
                "intent": ["type": "string", "enum": ["add_event", "other"]],
                "date_kind": ["type": "string", "enum": ["none", "offset", "weekday", "absolute"]],
                "title": ["type": "string"],
                "day_offset": int("今日0 明日1 あさって2"),
                "weekday": ["type": "string", "enum": ["", "月", "火", "水", "木", "金", "土", "日"]], "week_offset": int("来週1 それ以外0"),
                "month": int("月 なし0"), "day": int("日 なし0"),
                "hour": int("言われた数字のままの時 なし-1"), "minute": int("分"),
                "ampm": ["type": "string", "enum": ["", "am", "pm"]],
            ],
            "required": ["intent", "date_kind", "title", "day_offset", "weekday", "week_offset", "month", "day", "hour", "minute", "ampm"],
        ]
    }

    public func extract(_ text: String) async throws -> RawEvent {
        var req = URLRequest(url: URL(string: "http://localhost:11434/api/chat")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": model, "stream": false, "think": false, "keep_alive": "30m",
            "format": Self.schema, "options": ["temperature": 0, "num_ctx": 4096],
            "messages": [["role": "system", "content": Self.system], ["role": "user", "content": text]],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let m = j["message"] as? [String: Any], let content = m["content"] as? String,
              let o = try JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any] else {
            throw NSError(domain: "aun", code: 20, userInfo: [NSLocalizedDescriptionKey: "予定の抜き出しの結果を読めません"])
        }
        var r = RawEvent()
        r.intent = o["intent"] as? String ?? ""
        r.title = o["title"] as? String ?? ""
        r.dateKind = o["date_kind"] as? String ?? "none"
        r.dayOffset = o["day_offset"] as? Int ?? 0
        r.weekday = o["weekday"] as? String ?? ""
        r.weekOffset = o["week_offset"] as? Int ?? 0
        r.month = o["month"] as? Int ?? 0
        r.day = o["day"] as? Int ?? 0
        r.hour = o["hour"] as? Int ?? -1
        r.minute = o["minute"] as? Int ?? 0
        r.ampm = o["ampm"] as? String ?? ""
        return r
    }
}
