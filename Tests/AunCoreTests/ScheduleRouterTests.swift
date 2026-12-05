import Foundation
import Testing
@testable import AunCore

private let tokyo: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    return c
}()

private func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date {   // 2026-12-<d> h:m（東京）
    tokyo.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))!
}

private func ev(_ title: String, _ s: Date, _ e: Date, allDay: Bool = false) -> CalendarEvent {
    CalendarEvent(title: title, start: s, end: e, isAllDay: allDay)
}

private let now = at(6, 10)   // 2026-12-06 10:00

@Suite struct ScheduleRouterTests {
    @Test func matchesScheduleQuestions() {
        #expect(ScheduleRouter.match("今日の予定を教えて") == .today)
        #expect(ScheduleRouter.match("今日何か予定ある？") == .today)
        #expect(ScheduleRouter.match("明日何ある？") == .tomorrow)
        #expect(ScheduleRouter.match("明日の予定は") == .tomorrow)
        #expect(ScheduleRouter.match("次の予定は何？") == .next)
        #expect(ScheduleRouter.match("次の予定まであと何分？") == .next)
    }

    @Test func ignoresNonScheduleTalk() {
        #expect(ScheduleRouter.match("ただいま、今日は疲れたよ") == nil)
        #expect(ScheduleRouter.match("今日何時？") == nil)
        #expect(ScheduleRouter.match("明日の天気を教えて") == nil)
        #expect(ScheduleRouter.match("予定って大事ですよね") == nil)   // 日・時の語がない
    }

    @Test func doesNotRouteWrites() {
        #expect(ScheduleRouter.match("明日の予定を追加して") == nil)
        #expect(ScheduleRouter.match("今日の予定をキャンセルして") == nil)
        #expect(ScheduleRouter.match("来週火曜 15時に歯医者の予定を入れて") == nil)
    }

    @Test func speaksTodayWithTimesAndCap() {
        let events = [
            ev("ゼミ", at(6, 15), at(6, 16)),
            ev("歯医者", at(6, 17, 30), at(6, 18)),
            ev("夕食", at(6, 19, 10), at(6, 20)),
            ev("読書会", at(6, 21), at(6, 22)),
            ev("睡眠", at(6, 23), at(6, 23, 30)),
        ]
        let s = ScheduleRouter.speak(.today, events: events, now: now, calendar: tokyo)
        #expect(s.hasPrefix("[通常]今日の予定は、5件です。"))
        #expect(s.contains("15時から、ゼミ。"))
        #expect(s.contains("17時半から、歯医者。"))
        #expect(s.contains("19時10分から、夕食。"))
        #expect(!s.contains("読書会"))
        #expect(s.contains("ほか、2件あります。"))
        #expect(!s.contains(":"))   // 15:00 のような形にしない
    }

    @Test func todayOnlyRemainingAndEmptyCases() {
        let done = [ev("朝会", at(6, 9), at(6, 9, 30))]
        #expect(ScheduleRouter.speak(.today, events: done, now: now, calendar: tokyo) == "[通常]今日は、もう予定はありません。")
        #expect(ScheduleRouter.speak(.today, events: [], now: now, calendar: tokyo) == "[通常]今日は、予定が入っていません。")
        let mixed = done + [ev("ゼミ", at(6, 15), at(6, 16))]
        #expect(ScheduleRouter.speak(.today, events: mixed, now: now, calendar: tokyo).hasPrefix("[通常]今日の残りの予定は、1件です。"))
    }

    @Test func tomorrowAndAllDay() {
        let events = [ev("研修", at(7, 0), at(8, 0), allDay: true), ev("面談", at(7, 10), at(7, 11))]
        let s = ScheduleRouter.speak(.tomorrow, events: events, now: now, calendar: tokyo)
        #expect(s.hasPrefix("[通常]明日の予定は、2件です。"))
        #expect(s.contains("終日、研修。"))
        #expect(s.contains("10時から、面談。"))
        #expect(ScheduleRouter.speak(.tomorrow, events: [], now: now, calendar: tokyo) == "[通常]明日は、予定が入っていません。")
    }

    @Test func nextEventMinutes() {
        let events = [ev("終日の予定", at(6, 0), at(7, 0), allDay: true), ev("過去", at(6, 8), at(6, 9)), ev("ゼミ", at(6, 10, 40), at(6, 11)), ev("後", at(6, 15), at(6, 16))]
        #expect(ScheduleRouter.speak(.next, events: events, now: now, calendar: tokyo) == "[通常]次の予定は、10時40分からの、ゼミです。あと40分です。")
        let later = [ev("会議", at(6, 13), at(6, 14))]
        #expect(ScheduleRouter.speak(.next, events: later, now: now, calendar: tokyo).hasSuffix("あと3時間です。"))
        let tmr = [ev("会議", at(7, 9), at(7, 10))]
        #expect(ScheduleRouter.speak(.next, events: tmr, now: now, calendar: tokyo).contains("明日の9時からの"))
        let far = [ev("会議", at(7, 22), at(7, 23))]   // 36 時間後
        #expect(ScheduleRouter.speak(.next, events: far, now: now, calendar: tokyo).hasSuffix("あと36時間です。"))
        #expect(ScheduleRouter.speak(.next, events: [], now: now, calendar: tokyo) == "[通常]このさき、予定は入っていません。")
    }

    @Test func titlesAreMadeSpeakable() {
        #expect(ScheduleRouter.spoken("🎉 誕生日会 🎂") == "誕生日会")
        #expect(ScheduleRouter.spoken("🎉") == "予定")
        #expect(ScheduleRouter.spoken("定例(週次)") == "定例 週次")
        #expect(ScheduleRouter.spoken(String(repeating: "あ", count: 40)).count == 20)
    }

    private struct Fake: ScheduleSource {
        var authorized: Bool
        var list: [CalendarEvent] = []
        func requestAccess() async -> Bool { authorized }
        var isAuthorized: Bool { authorized }
        func events(from: Date, to: Date) async -> [CalendarEvent] { list }
    }

    @Test func answerHandlesPermissionAndPassThrough() async {
        let r = ScheduleRouter()
        let denied = await r.answer(to: "今日の予定は？", source: Fake(authorized: false), now: now, calendar: tokyo)
        #expect(denied?.contains("許可が、まだありません") == true)
        let ok = await r.answer(to: "今日の予定は？", source: Fake(authorized: true, list: [ev("ゼミ", at(6, 15), at(6, 16))]), now: now, calendar: tokyo)
        #expect(ok?.contains("ゼミ") == true)
        let other = await r.answer(to: "こんにちは", source: Fake(authorized: true), now: now, calendar: tokyo)
        #expect(other == nil)
    }
}
