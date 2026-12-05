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
public final class EventKitSchedule: ScheduleSource, @unchecked Sendable {
    private let store = EKEventStore()
    public init() {}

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
}
