import Foundation

/// 「いつ」を表す言葉（発話や、LLM が抜き出した値）を、日付にする。読み（予定の確認）と書き（予定の追加）で同じ規則を使う。
/// 基準日時とカレンダーは引数で渡す（テストで固定できる）。
public struct DateResolver: Sendable {
    public enum Spec: Sendable, Equatable {
        case offset(Int)                      // 今日から何日後（0 = 今日）
        case weekday(Int, weeksAhead: Int)    // 曜日（1 = 日 … 7 = 土）。weeksAhead 0: 今日以降で最初のその曜日、1: 来週のその曜日
        case absolute(month: Int, day: Int)   // M月D日
        case dayOfMonth(Int)                  // D日（月は今月。過ぎていれば来月）
    }

    public enum Mode: Sendable {
        case read    // 過去の日付も許す（「昨日の予定」）
        case write   // 過去の日付は拒む（予定は未来にしか入れない）
    }

    public enum Result: Sendable, Equatable {
        case date(Date)      // その日の 0 時
        case invalid         // 存在しない日付（2月30日 など）
        case past(Date)      // 書きのとき、過ぎてしまった日付
    }

    public let now: Date
    public let calendar: Calendar
    public init(now: Date = Date(), calendar: Calendar = .current) { self.now = now; self.calendar = calendar }

    public var today: Date { calendar.startOfDay(for: now) }
    private func day(_ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: today)! }

    public func resolve(_ spec: Spec, mode: Mode) -> Result {
        let cal = calendar
        switch spec {
        case .offset(let n):
            let d = day(n)
            return check(d, mode)
        case .weekday(let wd, let ahead):
            guard (1...7).contains(wd) else { return .invalid }
            let todayWd = cal.component(.weekday, from: today)
            if ahead >= 1 {
                let toMonday = ((2 - todayWd + 7) % 7) == 0 ? 7 : (2 - todayWd + 7) % 7   // 次の月曜まで（週は月曜始まり）
                return check(day(toMonday + 7 * (ahead - 1) + ((wd + 5) % 7)), mode)
            }
            return check(day((wd - todayWd + 7) % 7), mode)
        case .absolute(let m, let d):
            let year = cal.component(.year, from: today)
            guard var c = valid(year: year, month: m, day: d) else { return .invalid }
            if c < day(-60) {                // だいぶ前なら、来年のこと
                guard let n = valid(year: year + 1, month: m, day: d) else { return .invalid }
                c = n
            }
            return check(c, mode)
        case .dayOfMonth(let d):
            let dc = cal.dateComponents([.year, .month], from: today)
            guard var c = valid(year: dc.year!, month: dc.month!, day: d) else { return .invalid }
            if c < today {                   // 過ぎていれば、来月
                let next = cal.date(byAdding: .month, value: 1, to: cal.date(from: DateComponents(year: dc.year, month: dc.month, day: 1))!)!
                let nc = cal.dateComponents([.year, .month], from: next)
                guard let n = valid(year: nc.year!, month: nc.month!, day: d) else { return .invalid }
                c = n
            }
            return check(c, mode)
        }
    }

    private func check(_ d: Date, _ mode: Mode) -> Result {
        mode == .write && d < today ? .past(d) : .date(d)
    }

    private func valid(year: Int, month: Int, day: Int) -> Date? {
        guard let d = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              calendar.component(.month, from: d) == month, calendar.component(.day, from: d) == day else { return nil }
        return d
    }
}
