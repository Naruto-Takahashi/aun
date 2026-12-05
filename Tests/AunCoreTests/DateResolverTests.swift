import Foundation
import Testing
@testable import AunCore

private let tokyo: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    return c
}()
private func day(_ d: Int, month: Int = 12, year: Int = 2026) -> Date { tokyo.date(from: DateComponents(year: year, month: month, day: d))! }
// 2026-12-06（日）10:00
private let now = tokyo.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 10))!
private let r = DateResolver(now: now, calendar: tokyo)

@Suite struct DateResolverTests {
    @Test func offsets() {
        #expect(r.resolve(.offset(0), mode: .write) == .date(day(6)))
        #expect(r.resolve(.offset(2), mode: .write) == .date(day(8)))
        #expect(r.resolve(.offset(-1), mode: .read) == .date(day(5)))
        #expect(r.resolve(.offset(-1), mode: .write) == .past(day(5)))
    }

    @Test func weekdays() {
        #expect(r.resolve(.weekday(1, weeksAhead: 0), mode: .write) == .date(day(6)))    // 今日が日曜なら、日曜は今日
        #expect(r.resolve(.weekday(3, weeksAhead: 0), mode: .write) == .date(day(8)))    // 火曜
        #expect(r.resolve(.weekday(3, weeksAhead: 1), mode: .write) == .date(day(8)))    // 来週火曜（来週は月曜始まり。今日が日曜なら、明日から）
        #expect(r.resolve(.weekday(6, weeksAhead: 1), mode: .write) == .date(day(11)))   // 来週金曜
        #expect(r.resolve(.weekday(3, weeksAhead: 2), mode: .write) == .date(day(15)))   // 再来週火曜
        #expect(r.resolve(.weekday(9, weeksAhead: 0), mode: .write) == .invalid)
    }

    @Test func absoluteDates() {
        #expect(r.resolve(.absolute(month: 12, day: 16), mode: .write) == .date(day(16)))
        #expect(r.resolve(.absolute(month: 1, day: 5), mode: .write) == .date(day(5, month: 1, year: 2027)))   // だいぶ前なら、来年
        #expect(r.resolve(.absolute(month: 12, day: 1), mode: .read) == .date(day(1)))                         // 読みは、直近の過去を許す
        #expect(r.resolve(.absolute(month: 12, day: 1), mode: .write) == .past(day(1)))                        // 書きは、拒む（黙って翌年に送らない）
        #expect(r.resolve(.absolute(month: 2, day: 30), mode: .write) == .invalid)
        #expect(r.resolve(.absolute(month: 13, day: 1), mode: .read) == .invalid)
    }

    @Test func dayOfMonth() {
        #expect(r.resolve(.dayOfMonth(16), mode: .write) == .date(day(16)))
        #expect(r.resolve(.dayOfMonth(3), mode: .write) == .date(day(3, month: 1, year: 2027)))   // 過ぎていれば、来月
        #expect(r.resolve(.dayOfMonth(31), mode: .write) == .date(day(31)))
        #expect(r.resolve(.dayOfMonth(32), mode: .read) == .invalid)
    }

    /// 読みと書きで、同じ言葉が同じ日になる。
    @Test func readAndWriteAgree() {
        let readDay = ScheduleRouter.match("来週火曜の予定は？", now: now, calendar: tokyo)
        #expect(readDay == .date(day(8)))
        if case .date(let d)? = readDay {
            #expect(r.resolve(.weekday(3, weeksAhead: 1), mode: .write) == .date(d))
        }
        let readAbs = ScheduleRouter.match("12月16日の予定は？", now: now, calendar: tokyo)
        #expect(readAbs == .date(day(16)))
        #expect(r.resolve(.absolute(month: 12, day: 16), mode: .write) == .date(day(16)))
        let readNext = ScheduleRouter.match("3日の予定は？", now: now, calendar: tokyo)
        #expect(readNext == .date(day(3, month: 1, year: 2027)))
        #expect(r.resolve(.dayOfMonth(3), mode: .write) == .date(day(3, month: 1, year: 2027)))
    }
}
