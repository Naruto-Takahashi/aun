import Foundation

/// 「今日の予定は？」のような定型の依頼を、LLM を通さずに答える（設計書の Router）。読み取り専用。
public struct ScheduleRouter: Sendable {
    public enum Query: Sendable, Equatable {
        case today, tomorrow, next
        case date(Date)                 // その日 1 日（0 時）
        case week(from: Date, to: Date) // [from, to)
        case unsupported                // 来月など。確認できないと答える
        case writeUnsupported           // 予定の追加・変更・削除。まだできないと答える（LLM に作り話をさせない）
    }

    public init() {}

    // MARK: 発話 → 依頼（純粋関数）

    private static let scheduleWords = ["予定", "スケジュール", "何ある", "何がある", "なにある", "なにがある", "用事"]
    /// 予定の追加（「予定」の語と一緒のときだけ）。
    private static let addWords = ["追加", "入れて", "いれて", "いれとい", "入れとい", "登録", "足して", "作って", "つくって"]
    /// 予定の変更・削除（「予定」の語か、日付の語と一緒のとき）。
    private static let editWords = ["変更", "動かして", "ずらして", "変えて", "延期", "消して", "削除", "キャンセル", "取り消", "とりけし"]
    private static let writeWords = addWords + editWords
    private static let dateWords = ["今日", "明日", "明後日", "来週", "今週", "曜日", "月曜", "火曜", "水曜", "木曜", "金曜", "土曜", "日曜"]

    /// 予定の語と、日・時の語が両方あるときだけ拾う。書き込みの依頼は拾わない（LLM に任せる）。
    public static func match(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> Query? {
        let t = normalize(text)
        let hasSchedule = scheduleWords.contains(where: t.contains)
        // 書き込み系の発話は、LLM に回さない（実際には何もしていないのに「登録しました」と言わせない）
        if hasSchedule && addWords.contains(where: t.contains) { return .writeUnsupported }
        let hasDate = dateWords.contains(where: t.contains) || t.firstMatch(of: #/\d{1,2}月\d{1,2}日|\d{1,2}時/#) != nil
        if editWords.contains(where: t.contains) && (hasSchedule || hasDate) { return .writeUnsupported }
        guard hasSchedule, !writeWords.contains(where: t.contains) else { return nil }
        let cal = calendar
        let today = cal.startOfDay(for: now)
        func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: today)! }

        // 対応していない期間は、LLM に回さず、確認できないと答える
        if ["来月", "再来週", "先週", "今月", "来年", "去年", "週末", "さ来週", "先月"].contains(where: t.contains) { return .unsupported }

        // M月D日
        if let m = t.firstMatch(of: #/(\d{1,2})月(\d{1,2})日/#), let mo = Int(m.1), let d = Int(m.2) {
            guard var c = cal.date(from: DateComponents(year: cal.component(.year, from: today), month: mo, day: d)),
                  cal.component(.month, from: c) == mo else { return .unsupported }
            if c < day(-60) { c = cal.date(byAdding: .year, value: 1, to: c)! }   // だいぶ前なら、来年のこと
            return .date(c)
        }
        // D日（月は今月。過ぎていれば来月）
        if let m = t.firstMatch(of: #/(\d{1,2})日/#), let d = Int(m.1), (1...31).contains(d) {
            let dc = cal.dateComponents([.year, .month], from: today)
            guard var c = cal.date(from: DateComponents(year: dc.year, month: dc.month, day: d)),
                  cal.component(.day, from: c) == d else { return .unsupported }
            if c < today { c = cal.date(byAdding: .month, value: 1, to: c).flatMap { cal.date(from: DateComponents(year: cal.component(.year, from: $0), month: cal.component(.month, from: $0), day: d)) } ?? c }
            return .date(c)
        }
        // 曜日（来週火曜、火曜日、次の火曜）
        if let m = t.firstMatch(of: #/([月火水木金土日])曜/#), let idx = "日月火水木金土".firstIndex(of: Character(String(m.1))) {
            let wd = "日月火水木金土".distance(from: "日月火水木金土".startIndex, to: idx) + 1   // 1=日 … 7=土
            let todayWd = cal.component(.weekday, from: today)
            if t.contains("来週") {
                let toMonday = (2 - todayWd + 7) % 7 == 0 ? 7 : (2 - todayWd + 7) % 7   // 次の月曜まで
                let offset = toMonday + ((wd + 5) % 7)                                  // 月曜から数えた曜日の位置
                return .date(day(offset))
            }
            return .date(day((wd - todayWd + 7) % 7))
        }
        if t.contains("今週") || t.contains("来週") {
            let todayWd = cal.component(.weekday, from: today)
            let sinceMonday = (todayWd + 5) % 7
            let monday = day(-sinceMonday)
            if t.contains("来週") { return .week(from: cal.date(byAdding: .day, value: 7, to: monday)!, to: cal.date(byAdding: .day, value: 14, to: monday)!) }
            return .week(from: today, to: cal.date(byAdding: .day, value: 7, to: monday)!)
        }
        if t.contains("昨日") || t.contains("きのう") { return .date(day(-1)) }
        if t.contains("明後日") || t.contains("あさって") { return .date(day(2)) }
        if t.contains("明日") || t.contains("あした") { return .tomorrow }
        if ["次", "つぎ", "直近", "これから", "今から", "あと何分", "あとなんぷん", "あとどのくらい"].contains(where: t.contains) { return .next }
        if t.contains("今日") || t.contains("きょう") { return .today }
        return nil
    }

    /// 空白を除き、漢数字（十二月十六日 など）を算用数字にする。
    static func normalize(_ text: String) -> String {
        var t = text.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "　", with: "")
        let kan = ["〇": 0, "一": 1, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        let re = #/[〇一二三四五六七八九十]+(?=[月日])/#
        t = t.replacing(re) { m in
            let s = String(m.output)
            if s == "十" { return "10" }
            if let i = s.firstIndex(of: "十") {
                let tens = s[..<i].first.flatMap { kan[String($0)] } ?? 1
                let ones = s[s.index(after: i)...].first.flatMap { kan[String($0)] } ?? 0
                return String(tens * 10 + ones)
            }
            return String(s.compactMap { kan[String($0)] }.map(String.init).joined())
        }
        return t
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
        case .date(let d):
            let e = cal.date(byAdding: .day, value: 1, to: d)!
            let all = within(events, from: d, to: e)
            let label = datePhrase(d, now: now, cal: cal)
            if all.isEmpty { return "[通常]\(label)は、予定が入っていません。" }
            return "[通常]\(label)の予定は、\(all.count)件です。" + list(all, dayStart: d, cal: cal)
        case .week(let from, let to):
            let all = within(events, from: from, to: to).filter { $0.isAllDay || $0.end > now }.sorted { $0.start < $1.start }   // 週は日付順
            let label = from > now ? "来週" : "今週の残り"
            if all.isEmpty { return "[通常]\(label)は、予定が入っていません。" }
            var s = "[通常]\(label)の予定は、\(all.count)件です。"
            for e in all.prefix(3) {
                s += e.isAllDay ? "\(datePhrase(e.start, now: now, cal: cal))、終日、\(spoken(e.title))。"
                                : "\(whenPhrase(e.start, now: now, cal: cal))から、\(spoken(e.title))。"
            }
            if all.count > 3 { s += "ほか、\(all.count - 3)件あります。" }
            return s
        case .writeUnsupported:
            return "[困り]予定の追加や変更、削除は、まだできません。今日、明日、日付で、予定を聞くことならできます。"
        case .unsupported:
            return "[困り]その期間の予定は、まだ確認できません。今日、明日、日付、曜日、今週、来週で聞いてください。"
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

    /// 「今日」「明日」「明後日」「12月16日」。
    private static func datePhrase(_ d: Date, now: Date, cal: Calendar) -> String {
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: d)).day ?? 0
        switch days {
        case 0: return "今日"
        case 1: return "明日"
        case 2: return "明後日"
        case -1: return "昨日"
        default:
            let c = cal.dateComponents([.month, .day], from: d)
            return "\(c.month ?? 0)月\(c.day ?? 0)日"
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
        guard let q = Self.match(text, now: now, calendar: calendar) else { return nil }
        guard source.isAuthorized else {
            return "[困り]カレンダーの許可が、まだありません。システム設定のプライバシーとセキュリティで、許可してください。"
        }
        if q == .unsupported || q == .writeUnsupported { return Self.speak(q, events: [], now: now, calendar: calendar) }
        let start = calendar.startOfDay(for: now)
        let range: (Date, Date)
        switch q {
        case .date(let d): range = (d, calendar.date(byAdding: .day, value: 1, to: d)!)
        case .week(let f, let t): range = (f, t)
        case .next: range = (start, calendar.date(byAdding: .day, value: 8, to: start)!)
        default: range = (start, calendar.date(byAdding: .day, value: 2, to: start)!)
        }
        let events = await source.events(from: range.0, to: range.1)
        return Self.speak(q, events: events, now: now, calendar: calendar)
    }
}
