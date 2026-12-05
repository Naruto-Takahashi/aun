import Foundation

// 予定の追加（S2）。LLM は言葉を抜き出すだけ。日付と時刻はコードで確定し、復唱して「はい」と言われたら書き込む（ADR-0005）。

/// LLM が抜き出した値（計算していない、言われたままの値）。
public struct RawEvent: Sendable, Equatable {
    public var intent = ""            // add_event / other
    public var title = ""
    public var dateKind = "none"      // none / offset / weekday / absolute
    public var dayOffset = 0
    public var weekday = ""           // 月〜日の 1 文字
    public var weekOffset = 0
    public var month = 0, day = 0
    public var hour = -1, minute = 0  // 言われた数字のまま（午後2時なら 2）。なしは -1
    public var ampm = ""              // am / pm / ""（午前・朝 / 午後・夜 と言われたとき）
    public init() {}
}

public protocol EventExtracting: Sendable {
    func extract(_ text: String) async throws -> RawEvent
}

/// 確認前の予定。
public struct EventDraft: Sendable, Equatable {
    public let title: String
    public let start: Date
    public let end: Date
    public init(title: String, start: Date, end: Date) { self.title = title; self.start = start; self.end = end }
}

/// 書き込み口。実装は EventKit。テストでは差し替える。
public protocol EventSink: Sendable {
    /// 書き込み先のカレンダー名。書き込めなければ nil。
    func writableCalendarName() -> String?
    func exists(title: String, start: Date) async -> Bool
    /// 保存して、書き込み先のカレンダー名を返す。
    func save(_ draft: EventDraft) async throws -> String
}

// MARK: 抜き出し → 予定（純粋関数）

public enum EventDraftBuilder {
    public enum Failure: Error, Sendable, Equatable { case notAdd, noTitle, noDate, noTime, past, invalidDate }

    public static func build(_ raw: RawEvent, now: Date, calendar: Calendar, minutes: Int = 60) -> Result<EventDraft, Failure> {
        guard raw.intent == "add_event" else { return .failure(.notAdd) }
        let title = raw.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return .failure(.noTitle) }
        let resolver = DateResolver(now: now, calendar: calendar)

        let spec: DateResolver.Spec
        switch raw.dateKind {
        case "offset": spec = .offset(raw.dayOffset)
        case "weekday":
            guard let i = "日月火水木金土".firstIndex(of: Character(raw.weekday.isEmpty ? " " : String(raw.weekday.prefix(1)))) else { return .failure(.noDate) }
            spec = .weekday("日月火水木金土".distance(from: "日月火水木金土".startIndex, to: i) + 1, weeksAhead: max(0, raw.weekOffset))
        case "absolute": spec = raw.month == 0 && raw.day > 0 ? .dayOfMonth(raw.day) : .absolute(month: raw.month, day: raw.day)   // 月がない「25日」
        default: return .failure(.noDate)
        }
        let minute = raw.minute < 0 ? 0 : raw.minute          // モデルが分に -1 を返すことがある（「なし」の意味）
        guard let h = hour24(raw.hour, ampm: raw.ampm), (0...59).contains(minute) else { return .failure(.noTime) }
        switch resolver.resolve(spec, mode: .write) {
        case .invalid: return .failure(.invalidDate)
        case .past: return .failure(.past)
        case .date(let d):
            guard let start = calendar.date(bySettingHour: h, minute: minute, second: 0, of: d) else { return .failure(.noTime) }
            guard start > now else { return .failure(.past) }
            return .success(EventDraft(title: title, start: start, end: start.addingTimeInterval(Double(minutes) * 60)))
        }
    }

    /// 言われた時を 24 時間表記にする。午前・午後の指定がなければ、1〜7 時は午後とみなす（「3時に歯医者」）。
    public static func hour24(_ hour: Int, ampm: String) -> Int? {
        guard (0...23).contains(hour) else { return nil }
        if hour >= 13 { return hour }                      // 24 時間表記で言われた
        switch ampm {
        case "am": return hour == 12 ? 0 : hour
        case "pm": return hour == 12 ? 12 : hour + 12 * (hour < 12 ? 1 : 0)
        default:
            if (1...7).contains(hour) { return hour + 12 }
            return hour                                    // 0, 8〜12 は、そのまま
        }
    }
}

/// 午前・午後は、モデルの出力ではなく、発話の言葉から決める（モデルは「3時」に午前を付けたり付けなかったりする）。
public enum MeridiemHint {
    public static func from(_ text: String) -> String {
        let t = text.lowercased()
        let pm = ["午後", "夜", "晩", "夕方", "夕", "昼", "pm", "ごご"].contains(where: t.contains)
        let am = ["午前", "朝", "早朝", "明け方", "am", "ごぜん"].contains(where: t.contains)
        return pm == am ? "" : (pm ? "pm" : "am")      // どちらもない、または両方あるときは、決めない
    }
}

/// 時は、発話の言葉から決める（「昼1時」を 12 時とするなど、モデルが取り違えるため）。
public enum HourHint {
    public static func from(_ text: String) -> Int? {
        guard let m = text.firstMatch(of: #/([0-9]{1,2})時(?!間)/#), let n = Int(m.1), (0...24).contains(n) else { return nil }
        return n == 24 ? 0 : n
    }
}

/// 分は、発話の言葉から決める（モデルが時と同じ数を分に入れることがあるため）。
public enum MinuteHint {
    public static func from(_ text: String) -> Int {
        if let m = text.firstMatch(of: #/時([0-9]{1,2})分/#), let n = Int(m.1), n < 60 { return n }
        return text.contains("時半") ? 30 : 0
    }
}

/// 日付は、発話の言葉から決める（モデルが今日を明日にしたり、来週の水曜を今週にしたりするため）。言葉に日付がなければ、モデルの答えのまま。
public enum DateHint {
    public static func apply(to raw: inout RawEvent, text: String) {
        if let m = text.firstMatch(of: #/([0-9]{1,2})月([0-9]{1,2})日/#), let mo = Int(m.1), let d = Int(m.2) {
            raw.dateKind = "absolute"; raw.month = mo; raw.day = d
        } else if let m = text.firstMatch(of: #/([0-9]{1,2})日/#), let d = Int(m.1) {
            raw.dateKind = "absolute"; raw.month = 0; raw.day = d
        } else if let m = text.firstMatch(of: #/([月火水木金土日])曜/#), !text.contains("再来週") {
            raw.dateKind = "weekday"; raw.weekday = String(m.1); raw.weekOffset = text.contains("来週") ? 1 : 0
        } else if text.contains("明後日") { raw.dateKind = "offset"; raw.dayOffset = 2 }
        else if text.contains("明日") { raw.dateKind = "offset"; raw.dayOffset = 1 }
        else if text.contains("今日") { raw.dateKind = "offset"; raw.dayOffset = 0 }
    }
}

// MARK: 書き込み先の選び方（純粋関数）

/// 予定を書き込むカレンダーを選ぶ。名前の指定があればそれ、なければ Google のアカウントの書き込めるもの、それもなければシステムの既定。
public enum CalendarChoice {
    public struct Candidate: Sendable, Equatable {
        public let id: String, title: String, source: String, writable: Bool
        public init(id: String, title: String, source: String, writable: Bool) { self.id = id; self.title = title; self.source = source; self.writable = writable }
    }

    public static func pick(_ candidates: [Candidate], preferred: String?, defaultID: String?) -> Candidate? {
        let writable = candidates.filter(\.writable)
        let norm = { (s: String) in s.trimmingCharacters(in: .whitespaces).lowercased() }
        if let p = preferred.map(norm), !p.isEmpty {
            return writable.first { norm($0.title) == p }    // 指定されたのに無いときは、勝手に別のカレンダーへ入れない
        }
        if let g = writable.filter({ $0.source.lowercased().contains("google") }).sorted(by: { $0.title < $1.title }).first { return g }
        return writable.first { $0.id == defaultID }
    }
}

// MARK: 復唱（純粋関数）

public enum Readback {
    private static let weekdays = ["日曜日", "月曜日", "火曜日", "水曜日", "木曜日", "金曜日", "土曜日"]

    public static func timePhrase(_ d: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: d)
        let h = c.hour ?? 0, m = c.minute ?? 0
        let mm = m == 0 ? "" : m == 30 ? "半" : "\(m)分"
        if h == 12 && m == 0 { return "正午" }
        let (ap, h12) = h < 12 ? ("午前", h) : ("午後", h == 12 ? 12 : h - 12)
        return "\(ap)\(h12)時\(mm)"
    }

    public static func datePhrase(_ d: Date, now: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .weekday], from: d)
        let y = calendar.component(.year, from: now) == c.year ? "" : "\(c.year ?? 0)年"
        return "\(y)\(c.month ?? 0)月\(c.day ?? 0)日、\(weekdays[(c.weekday ?? 1) - 1])"
    }

    /// 年（今年以外）、日付と曜日、午前/午後つきの時刻、タイトル、書き込み先を言う。
    public static func phrase(_ draft: EventDraft, calendarName: String, now: Date, calendar: Calendar) -> String {
        "[通常]\(datePhrase(draft.start, now: now, calendar: calendar))の、\(timePhrase(draft.start, calendar: calendar))から、\(ScheduleRouter.spoken(draft.title))ですね。カレンダーは、\(ScheduleRouter.spoken(calendarName))です。登録しますか？"
    }
}

// MARK: 発話の判定（純粋関数）

public enum Confirmation: Sendable {
    case yes, no, other

    private static let yesWords: Set<String> = ["はい", "はいお願いします", "はいお願い", "お願いします", "お願い", "うん", "うんお願い", "ええ", "ok", "オーケー", "おけ", "いいよ", "いいですよ", "はいいいですよ", "それでお願いします", "登録して", "登録してください", "はい登録して", "そうです", "はいそうです"]
    private static let noWords: Set<String> = ["いいえ", "いや", "いやいや", "やめて", "やめてください", "やめておく", "やめておいて", "やめます", "キャンセル", "だめ", "ダメ", "違う", "ちがう", "違います", "大丈夫", "大丈夫です", "いいです", "結構です", "いらない", "取り消して", "なし"]

    /// 発話全体が、はっきりした肯定・否定のときだけ判定する。「大丈夫」「いいです」は断りの意味で使われやすいので否定。「はい、でも16時」は other。
    public static func classify(_ text: String) -> Confirmation {
        let t = text.lowercased().filter { !"。、．，.,！!？? 　".contains($0) }
        if yesWords.contains(t) { return .yes }
        if noWords.contains(t) { return .no }
        return .other
    }
}

public enum AddTrigger {
    private static let addWords = ["追加", "入れて", "いれて", "入れとい", "いれとい", "登録", "足して"]
    private static let questionWords = ["教えて", "何", "なに", "いつ", "ある？", "あるか", "ですか", "かな"]
    private static let dateWords = ["今日", "明日", "明後日", "あさって", "来週", "再来週", "曜日", "月曜", "火曜", "水曜", "木曜", "金曜", "土曜", "日曜"]

    /// 予定を追加する発話かもしれないか（LLM の抜き出しに回してよいか）。
    /// 追加の動詞と「予定」の語がある、または、日付と時刻の両方があり、質問や読み取りの形でないもの。
    public static func shouldTry(_ text: String) -> Bool {
        let t = ScheduleRouter.normalize(text)
        let hasSchedule = ["予定", "スケジュール"].contains(where: t.contains)
        if hasSchedule && addWords.contains(where: t.contains) { return true }
        if ["消して", "削除", "キャンセル", "取り消", "変更", "ずらして", "動かして", "変えて"].contains(where: t.contains) { return false }
        if ["楽しみ", "だな", "だね", "でした", "だった"].contains(where: t.contains) { return false }   // 感想や過去の話
        if t.hasSuffix("？") || t.hasSuffix("?") || questionWords.contains(where: t.contains) || hasSchedule { return false }
        let hasDate = dateWords.contains(where: t.contains) || t.firstMatch(of: #/\d{1,2}月\d{1,2}日|\d{1,2}日/#) != nil
        let hasClock = t.firstMatch(of: #/\d{1,2}時/#) != nil || ["午前", "午後", "正午"].contains(where: t.contains)
        return hasDate && hasClock
    }
}

// MARK: 流れ（確認の状態を持つ）

/// 予定の追加の流れ。発話を受けて、答える文を返す（nil なら、この流れの対象ではない）。
public final class EventAddFlow: @unchecked Sendable {
    private let extractor: EventExtracting
    private let sink: EventSink
    private let clock: @Sendable () -> Date
    private let calendar: Calendar
    private let expiry: TimeInterval

    private let lock = NSLock()
    private var pending: (draft: EventDraft, calendarName: String, at: Date)?
    private var generation = 0            // 取り消しのたびに増やす。抜き出しの最中に取り消されたかを見分ける

    public init(extractor: EventExtracting, sink: EventSink, calendar: Calendar = .current, expiry: TimeInterval = 60, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.extractor = extractor; self.sink = sink; self.calendar = calendar; self.expiry = expiry; self.clock = clock
    }

    /// 確認待ちの予定（テスト・計測用）。
    public var pendingDraft: EventDraft? { lock.withLock { pending?.draft } }

    /// 確認待ちがあるか（期限内）。
    public var hasPending: Bool {
        lock.withLock { if let p = pending, clock().timeIntervalSince(p.at) <= expiry { return true } else { return false } }
    }

    /// 確認待ちを取り消す（復唱中の割り込みなど）。
    public func cancelPending() { lock.withLock { pending = nil; generation += 1 } }

    private func take() -> (draft: EventDraft, calendarName: String)? {
        lock.withLock {
            defer { pending = nil }                       // 確認は、次の 1 発話だけが対象
            guard let p = pending, clock().timeIntervalSince(p.at) <= expiry else { return nil }
            return (p.draft, p.calendarName)
        }
    }

    /// `onWorking`: 抜き出し（数秒かかる）の直前に呼ぶ。「確認しますね」と言って、無音の間を埋めるために使う。
    public func handle(_ text: String, onWorking: @Sendable () -> Void = {}) async -> String? {
        let now = clock()
        if let p = take() {
            switch Confirmation.classify(text) {
            case .yes: return await commit(p.draft, now: now)
            case .no: return "[通常]わかりました。登録は、やめておきます。"
            case .other: break                            // 確認の返事ではない。取り消して、ふつうの発話として扱う
            }
        }
        guard AddTrigger.shouldTry(text) else { return nil }
        let strong = ["予定", "スケジュール"].contains(where: text.contains)
        let gen = lock.withLock { generation }
        onWorking()
        AunLog.write("add: 抜き出し開始")
        var raw: RawEvent
        do { raw = try await extractor.extract(ScheduleRouter.normalize(text)) } catch {
            return strong ? "[困り]うまく聞き取れませんでした。もう一度、言ってください。" : nil
        }
        AunLog.write("add: 抜き出し結果 \(raw)")
        raw.ampm = MeridiemHint.from(text)
        let said = ScheduleRouter.normalize(text)
        DateHint.apply(to: &raw, text: said)
        raw.minute = MinuteHint.from(said)
        if let h = HourHint.from(said) { raw.hour = h }
        switch EventDraftBuilder.build(raw, now: now, calendar: calendar) {
        case .failure(.notAdd): return nil
        case .failure(let f): return Self.explain(f, strong: strong)
        case .success(let draft):
            guard let name = sink.writableCalendarName() else {
                return "[困り]書き込めるカレンダーが、見つかりません。カレンダーの許可と、設定を確認してください。"
            }
            // 抜き出しの最中に割り込まれたなら、復唱は聞かれていない。確認待ちにしない
            let kept = lock.withLock { () -> Bool in
                guard generation == gen else { return false }
                pending = (draft, name, now); return true
            }
            if !kept { AunLog.write("add: 抜き出しの最中に取り消された"); return "" }
            AunLog.write("add: 確認待ち \(draft.title) \(draft.start)")
            return Readback.phrase(draft, calendarName: name, now: now, calendar: calendar)
        }
    }

    private func commit(_ draft: EventDraft, now: Date) async -> String {
        AunLog.write("add: 書き込み開始")
        guard draft.start > now else { return "[困り]その時刻は、もう過ぎてしまいました。登録していません。" }
        if await sink.exists(title: draft.title, start: draft.start) { return "[通常]同じ予定が、もうあります。登録は、しませんでした。" }
        do {
            let cal = try await sink.save(draft)
            return "[嬉しい]\(ScheduleRouter.spoken(cal))に、登録しました。"
        } catch {
            return "[困り]登録できませんでした。"
        }
    }

    static func explain(_ f: EventDraftBuilder.Failure, strong: Bool) -> String? {
        let hint = "「来週火曜の15時に歯医者」のように、日付と時刻と予定を一緒に、もう一度言ってください。"
        switch f {
        case .notAdd: return nil
        case .noTitle: return "[困り]何の予定か、聞き取れませんでした。\(hint)"
        case .noDate: return strong ? "[困り]日付が、聞き取れませんでした。\(hint)" : nil
        case .noTime: return strong ? "[困り]時刻が、聞き取れませんでした。\(hint)" : nil
        case .past: return "[困り]その日時は、もう過ぎています。登録していません。"
        case .invalidDate: return "[困り]その日付は、ありません。\(hint)"
        }
    }
}
