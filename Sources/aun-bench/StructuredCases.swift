import Foundation

/// 構造化出力の評価用データ。基準の日時は 2026-12-05（土）10:00。
struct StructCase {
    let text: String
    let intent: String
    let titleKeyword: String?   // title に含まれるべき語
    let date: String?           // YYYY-MM-DD
    let time: String?           // HH:MM
}

let structIntents = ["add_event", "add_task", "add_reminder", "query_events", "query_next",
                     "move_event", "cancel_event", "chitchat"]

let structSystem = """
あなたは日本語の秘書の「意図の解析器」です。ユーザーの発話を、予定・タスクの操作に変換します。
intent の意味:
- add_event: 日時のある予定を足す（会議、歯医者、飲み会など）
- add_task: 日時のない「やること」を足す（買い物など）
- add_reminder: 「思い出させて」と、後で知らせてほしい
- query_events: ある日の予定を聞く（今日は何がある？）
- query_next: 次の予定を聞く（次の予定は？）
- move_event: 予定の時間をずらす・変える
- cancel_event: 予定を取り消す
- chitchat: 予定やタスクと関係のない雑談
日付は計算せず、言葉のとおりに抜き出す。まず date_kind を選ぶ:
- none: 日付の指定がない
- offset: 「今日・明日・あさって」（「今日は何がある？」も offset の 0）。day_offset（今日0、明日1、あさって2）だけを使う
- weekday: 「金曜」「来週火曜」。weekday（月火水木金土日の 1 文字）と week_offset（来週なら1、それ以外は0）だけを使う
- absolute: 「12月20日」。month と day だけを使う
選んだ種類に使わない項目は 0 にする。
時刻は24時間表記の hour（午後2時なら14、夜7時なら19、朝9時なら9、なしは -1）と minute。
title は予定やタスクの名前だけ（日時や助詞を含めない）。ないときは空文字。
"""

let structCases: [StructCase] = [
    .init(text: "来週火曜15時に歯医者", intent: "add_event", titleKeyword: "歯医者", date: "2026-12-08", time: "15:00"),
    .init(text: "明日の朝9時にゼミ", intent: "add_event", titleKeyword: "ゼミ", date: "2026-12-06", time: "09:00"),
    .init(text: "帰りに牛乳を買う", intent: "add_task", titleKeyword: "牛乳", date: nil, time: nil),
    .init(text: "明日の朝に資料を送るのを思い出させて", intent: "add_reminder", titleKeyword: "資料", date: "2026-12-06", time: nil),
    .init(text: "今日は何がある？", intent: "query_events", titleKeyword: nil, date: "2026-12-05", time: nil),
    .init(text: "次の予定はいつ？", intent: "query_next", titleKeyword: nil, date: nil, time: nil),
    .init(text: "金曜の夜7時に飲み会、場所は渋谷", intent: "add_event", titleKeyword: "飲み会", date: "2026-12-11", time: "19:00"),
    .init(text: "今日の17時から会議", intent: "add_event", titleKeyword: "会議", date: "2026-12-05", time: "17:00"),
    .init(text: "12月20日の午後2時に帰省の新幹線", intent: "add_event", titleKeyword: "新幹線", date: "2026-12-20", time: "14:00"),
    .init(text: "あさっての歯医者をキャンセルして", intent: "cancel_event", titleKeyword: "歯医者", date: "2026-12-07", time: nil),
    .init(text: "さっきの予定を30分後ろにずらして", intent: "move_event", titleKeyword: nil, date: nil, time: nil),
    .init(text: "今日はいい天気だね", intent: "chitchat", titleKeyword: nil, date: nil, time: nil),
]

struct RawIntent {
    var intent = "", title = "", location = "", dateKind = "none"
    var dayOffset = 0, weekday = "", weekOffset = 0, month = 0, day = 0, hour = -1, minute = 0
    var shiftMinutes = 0
}

/// LLM が抜き出した相対表現を、基準日時（2026-12-05 土）からコードで日付にする。
func resolve(_ r: RawIntent) -> ParsedIntent {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    cal.firstWeekday = 2
    let today = cal.date(from: DateComponents(year: 2026, month: 12, day: 5))!
    var date: Date?
    if r.dateKind == "absolute" && r.month > 0 && r.day > 0 {
        date = cal.date(from: DateComponents(year: 2026, month: r.month, day: r.day))
    } else if r.dateKind == "weekday", let wd = ["月", "火", "水", "木", "金", "土", "日"].firstIndex(of: r.weekday).map({ $0 + 1 }) {
        let monday = cal.dateInterval(of: .weekOfYear, for: today)!.start
        if r.weekOffset >= 1 {
            date = cal.date(byAdding: .day, value: 7 * r.weekOffset + wd - 1, to: monday)
        } else {
            let cur = (cal.component(.weekday, from: today) + 5) % 7 + 1   // 月1〜日7
            date = cal.date(byAdding: .day, value: (wd - cur + 7) % 7, to: today)
        }
    } else if r.dateKind == "offset" && r.dayOffset >= 0 {
        date = cal.date(byAdding: .day, value: r.dayOffset, to: today)
    }
    let f = DateFormatter(); f.calendar = cal; f.timeZone = cal.timeZone; f.dateFormat = "yyyy-MM-dd"
    var p = ParsedIntent()
    p.intent = r.intent; p.title = r.title; p.location = r.location; p.shiftMinutes = r.shiftMinutes
    p.date = date.map { f.string(from: $0) } ?? ""
    p.time = r.hour >= 0 ? String(format: "%02d:%02d", r.hour, r.minute) : ""
    return p
}

struct ParsedIntent {
    var intent = ""
    var title = ""
    var date = ""
    var time = ""
    var location = ""
    var shiftMinutes = 0
}

struct Score {
    var intent = false, title = true, date = true, time = true
    var all: Bool { intent && title && date && time }
}

func score(_ c: StructCase, _ p: ParsedIntent) -> Score {
    var s = Score()
    s.intent = p.intent == c.intent
    if let k = c.titleKeyword { s.title = p.title.contains(k) }
    if let d = c.date { s.date = p.date == d }
    if let t = c.time { s.time = p.time == t }
    return s
}

func report(label: String, results: [(StructCase, ParsedIntent, Score, Double)]) {
    let n = Double(results.count)
    func pct(_ f: (Score) -> Bool) -> String { String(format: "%.0f%%", Double(results.filter { f($0.2) }.count) / n * 100) }
    let lat = results.map { $0.3 }.sorted()
    print("== \(label): intent=\(pct { $0.intent }) title=\(pct { $0.title }) date=\(pct { $0.date }) time=\(pct { $0.time }) all=\(pct { $0.all }) latency median=\(String(format: "%.0f", lat[lat.count / 2]))ms max=\(String(format: "%.0f", lat.last ?? 0))ms")
    for (c, p, s, ms) in results where !s.all {
        print("   x \(c.text) -> intent=\(p.intent) title=\(p.title) date=\(p.date) time=\(p.time) (期待 \(c.intent) \(c.titleKeyword ?? "-") \(c.date ?? "-") \(c.time ?? "-")) \(String(format: "%.0f", ms))ms")
    }
}
