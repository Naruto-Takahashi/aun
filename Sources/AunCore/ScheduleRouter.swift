import Foundation

/// 「今日の予定は？」のような定型の依頼を、LLM を通さずに答える（設計書の Router）。読み取り専用。
public struct ScheduleRouter: Sendable {
    public enum Query: Sendable, Equatable { case today, tomorrow, next }

    public init() {}

    // MARK: 発話 → 依頼（純粋関数）

    private static let scheduleWords = ["予定", "スケジュール", "何ある", "何がある", "なにある", "なにがある", "用事"]
    private static let writeWords = ["追加", "入れて", "いれて", "登録", "変更", "動かして", "消して", "削除", "キャンセル", "足して", "作って", "つくって", "取り消"]

    /// 予定の語と、日・時の語が両方あるときだけ拾う。書き込みの依頼は拾わない（LLM に任せる）。
    public static func match(_ text: String) -> Query? {
        let t = text.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "　", with: "")
        guard scheduleWords.contains(where: t.contains), !writeWords.contains(where: t.contains) else { return nil }
        if t.contains("明日") || t.contains("あした") { return .tomorrow }
        if ["次", "つぎ", "直近", "これから", "今から", "あと何分", "あとなんぷん", "あとどのくらい"].contains(where: t.contains) { return .next }
        if t.contains("今日") || t.contains("きょう") { return .today }
        return nil
    }

    // MARK: 答え（純粋関数）

    /// 読み上げる文。先頭に感情タグを付ける。
    public static func speak(_ q: Query, events: [CalendarEvent], now: Date, calendar: Calendar) -> String {
        let cal = calendar
        let dayStart = cal.startOfDay(for: now)
        func day(_ offset: Int) -> Date { cal.date(byAdding: .day, value: offset, to: dayStart)! }

        switch q {
        case .today:
            let end = day(1)
            let all = within(events, from: dayStart, to: end)
            let rest = all.filter { $0.isAllDay || $0.end > now }
            if all.isEmpty { return "[通常]今日は、予定が入っていません。" }
            if rest.isEmpty { return "[通常]今日は、もう予定はありません。" }
            let head = all.count == rest.count ? "今日の予定は、\(rest.count)件です。" : "今日の残りの予定は、\(rest.count)件です。"
            return "[通常]" + head + list(rest, dayStart: dayStart, cal: cal)
        case .tomorrow:
            let s = day(1), e = day(2)
            let list0 = within(events, from: s, to: e)
            if list0.isEmpty { return "[通常]明日は、予定が入っていません。" }
            return "[通常]明日の予定は、\(list0.count)件です。" + list(list0, dayStart: s, cal: cal)
        case .next:
            guard let n = events.filter({ !$0.isAllDay && $0.start > now }).min(by: { $0.start < $1.start }) else {
                return "[通常]このさき、予定は入っていません。"
            }
            let mins = Int((n.start.timeIntervalSince(now) / 60).rounded(.up))
            return "[通常]次の予定は、\(whenPhrase(n.start, now: now, cal: cal))からの、\(spoken(n.title))です。\(untilPhrase(mins))。"
        }
    }

    private static func within(_ events: [CalendarEvent], from: Date, to: Date) -> [CalendarEvent] {
        events.filter { $0.start < to && $0.end > from }
            .sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) }
    }

    /// 3 件までを読み、残りは「ほか N 件」。
    private static func list(_ events: [CalendarEvent], dayStart: Date, cal: Calendar) -> String {
        var s = ""
        for e in events.prefix(3) {
            let label = (e.isAllDay || e.start < dayStart) ? "終日" : "\(timePhrase(e.start, cal: cal))から"
            s += "\(label)、\(spoken(e.title))。"
        }
        if events.count > 3 { s += "ほか、\(events.count - 3)件あります。" }
        return s
    }

    static func timePhrase(_ d: Date, cal: Calendar) -> String {
        let c = cal.dateComponents([.hour, .minute], from: d)
        let h = c.hour ?? 0, m = c.minute ?? 0
        return m == 0 ? "\(h)時" : m == 30 ? "\(h)時半" : "\(h)時\(m)分"
    }

    private static func whenPhrase(_ d: Date, now: Date, cal: Calendar) -> String {
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: d)).day ?? 0
        let t = timePhrase(d, cal: cal)
        switch days {
        case 0: return t
        case 1: return "明日の\(t)"
        case 2: return "明後日の\(t)"
        default:
            let c = cal.dateComponents([.month, .day], from: d)
            return "\(c.month ?? 0)月\(c.day ?? 0)日の\(t)"
        }
    }

    private static func untilPhrase(_ mins: Int) -> String {
        if mins < 60 { return "あと\(max(mins, 1))分です" }
        let h = mins / 60, m = mins % 60
        if mins >= 48 * 60 { return "あと\(h / 24)日ほどです" }
        return m == 0 ? "あと\(h)時間です" : "あと\(h)時間\(m)分です"
    }

    /// VOICEVOX が読める形にする。絵文字や記号を落とし、長いものは切る。
    static func spoken(_ title: String) -> String {
        var out = ""
        for ch in title {
            if ch.isLetter || ch.isNumber || "ー・、。 　-".contains(ch) { out.append(ch) }
            else if ch == "/" || ch == "／" || ch == "(" || ch == ")" || ch == "（" || ch == "）" { out.append(" ") }
        }
        let t = out.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return "予定" }
        return t.count > 20 ? String(t.prefix(20)) : t
    }

    // MARK: 実行

    /// 発話が予定の依頼なら、読み上げる文を返す。違えば nil。
    public func answer(to text: String, source: ScheduleSource, now: Date = Date(), calendar: Calendar = .current) async -> String? {
        guard let q = Self.match(text) else { return nil }
        guard source.isAuthorized else {
            return "[困り]カレンダーの許可が、まだありません。システム設定のプライバシーとセキュリティで、許可してください。"
        }
        let start = calendar.startOfDay(for: now)
        let horizon = calendar.date(byAdding: .day, value: q == .next ? 8 : 2, to: start)!
        let events = await source.events(from: start, to: horizon)
        return Self.speak(q, events: events, now: now, calendar: calendar)
    }
}
