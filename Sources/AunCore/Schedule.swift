import EventKit
import Foundation

/// カレンダーの予定 1 件。
public struct CalendarEvent: Sendable, Equatable {
    public let title: String
    public let start: Date
    public let end: Date
    public let isAllDay: Bool
    /// 同じ予定を見分ける印（繰り返しの予定は、開始時刻まで含める）。
    public let id: String
    public init(title: String, start: Date, end: Date, isAllDay: Bool, id: String? = nil) {
        self.title = title; self.start = start; self.end = end; self.isAllDay = isAllDay
        self.id = id ?? "\(title)@\(start.timeIntervalSince1970)"
    }
}

/// 予定の読み出し口。実装は EventKit（macOS のカレンダー）。テストでは差し替える。
public protocol ScheduleSource: Sendable {
    /// 許可を求める（初回はダイアログが出る）。使えれば true。
    func requestAccess() async -> Bool
    var isAuthorized: Bool { get }
    func events(from: Date, to: Date) async -> [CalendarEvent]
}

/// macOS のカレンダー（EventKit）から読む。macOS のカレンダーに追加してあるアカウント（iCloud、Google など）の予定が見える。
public final class EventKitSchedule: ScheduleSource, EventSink, @unchecked Sendable {
    private let store = EKEventStore()
    /// 予定の書き込み先のカレンダー名（--calendar）。なければ、Google のアカウントの書き込めるもの、それもなければシステムの既定。
    public var preferredCalendar: String?
    public init(preferredCalendar: String? = nil) { self.preferredCalendar = preferredCalendar }

    public var isAuthorized: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    public func requestAccess() async -> Bool {
        if isAuthorized { return true }
        return (try? await store.requestFullAccessToEvents()) ?? false
    }

    public func events(from: Date, to: Date) async -> [CalendarEvent] {
        guard isAuthorized else { return [] }
        let pred = store.predicateForEvents(withStart: from, end: to, calendars: nil)
        return store.events(matching: pred).map {
            CalendarEvent(title: $0.title ?? "", start: $0.startDate, end: $0.endDate, isAllDay: $0.isAllDay,
                          id: "\($0.eventIdentifier ?? $0.title ?? "")@\($0.startDate.timeIntervalSince1970)")
        }
    }

    // MARK: 書き込み（EventSink）。予定の追加は、復唱して「はい」と言われたあとだけ（EventAddFlow）。

    private func writeCalendar() -> EKCalendar? {
        guard isAuthorized else { return nil }
        let cals = store.calendars(for: .event)
        let cands = cals.map { CalendarChoice.Candidate(id: $0.calendarIdentifier, title: $0.title, source: $0.source.title, writable: $0.allowsContentModifications) }
        let picked = CalendarChoice.pick(cands, preferred: preferredCalendar, defaultID: store.defaultCalendarForNewEvents?.calendarIdentifier)
        return picked.flatMap { p in cals.first { $0.calendarIdentifier == p.id } }
    }

    public func writableCalendarName() -> String? { writeCalendar()?.title }

    /// 書き込めるカレンダーの名前（設定の選択肢）。
    public func writableCalendarTitles() -> [String] {
        guard isAuthorized else { return [] }
        return store.calendars(for: .event).filter(\.allowsContentModifications).map(\.title)
    }

    public func exists(title: String, start: Date) async -> Bool {
        guard isAuthorized else { return false }
        let pred = store.predicateForEvents(withStart: start.addingTimeInterval(-60), end: start.addingTimeInterval(60), calendars: nil)
        return store.events(matching: pred).contains { $0.title == title && abs($0.startDate.timeIntervalSince(start)) < 60 }
    }

    public func save(_ draft: EventDraft) async throws -> String {
        guard let cal = writeCalendar() else {
            throw NSError(domain: "aun", code: 30, userInfo: [NSLocalizedDescriptionKey: "書き込めるカレンダーがありません"])
        }
        let e = EKEvent(eventStore: store)
        e.title = draft.title; e.startDate = draft.start; e.endDate = draft.end; e.calendar = cal
        try store.save(e, span: .thisEvent)
        return cal.title
    }
}
