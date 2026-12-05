import Foundation
import Testing
@testable import AunCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private func ev(_ title: String, in minutes: Double, allDay: Bool = false, id: String? = nil) -> CalendarEvent {
    CalendarEvent(title: title, start: now.addingTimeInterval(minutes * 60), end: now.addingTimeInterval((minutes + 30) * 60), isAllDay: allDay, id: id)
}

@Suite struct ReminderTests {
    @Test func dueWithinLeadOnly() {
        let events = [ev("近い", in: 9), ev("ちょうど", in: 10), ev("遠い", in: 11), ev("始まった", in: -1), ev("終日", in: 5, allDay: true)]
        let due = Reminder.due(events: events, now: now, leadMinutes: 10, notified: [])
        #expect(due.map(\.title) == ["近い", "ちょうど"])
    }

    @Test func notifiedAreSkipped() {
        let a = ev("ゼミ", in: 5, id: "a")
        #expect(Reminder.due(events: [a], now: now, leadMinutes: 10, notified: ["a"]).isEmpty)
        #expect(Reminder.due(events: [a], now: now, leadMinutes: 10, notified: ["b"]).count == 1)
    }

    @Test func phrasing() {
        #expect(Reminder.phrase([ev("ゼミ", in: 10)], now: now) == "[通常]あと10分で、ゼミです。")
        #expect(Reminder.phrase([ev("ゼミ", in: 0.4)], now: now) == "[通常]あと1分で、ゼミです。")
        #expect(Reminder.phrase([ev("ゼミ", in: 5), ev("歯医者", in: 5)], now: now) == "[通常]あと5分で、ゼミと、歯医者です。")
        #expect(Reminder.phrase([ev("A", in: 5), ev("B", in: 5), ev("C", in: 5), ev("D", in: 5)], now: now) == "[通常]あと5分で、Aと、B、ほか2件です。")
        #expect(Reminder.phrase([], now: now) == nil)
    }

    @Test func recurringEventsHaveDistinctIdsPerStart() {
        let a = CalendarEvent(title: "定例", start: now, end: now.addingTimeInterval(60), isAllDay: false)
        let b = CalendarEvent(title: "定例", start: now.addingTimeInterval(86400), end: now.addingTimeInterval(86460), isAllDay: false)
        #expect(a.id != b.id)
    }
}
