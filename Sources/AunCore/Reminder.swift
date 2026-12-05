import Foundation

/// 予定の前の声かけ。何を・いつ言うかは純粋関数で決める。
public enum Reminder {
    /// いま声をかけるべき予定: 開始が `leadMinutes` 分以内で、まだ始まっておらず、終日ではなく、まだ言っていないもの。
    public static func due(events: [CalendarEvent], now: Date, leadMinutes: Int, notified: Set<String>) -> [CalendarEvent] {
        let limit = now.addingTimeInterval(Double(leadMinutes) * 60)
        return events.filter { !$0.isAllDay && $0.start > now && $0.start <= limit && !notified.contains($0.id) }
            .sorted { $0.start < $1.start }
    }

    /// 読み上げる文。同じ時刻に始まる予定は、まとめて言う。
    public static func phrase(_ events: [CalendarEvent], now: Date) -> String? {
        guard let first = events.first else { return nil }
        let mins = max(1, Int((first.start.timeIntervalSince(now) / 60).rounded(.up)))
        let same = events.filter { $0.start == first.start }
        let titles = same.prefix(2).map { ScheduleRouter.spoken($0.title) }.joined(separator: "と、")
        let more = same.count > 2 ? "、ほか\(same.count - 2)件" : ""
        return "[通常]あと\(mins)分で、\(titles)\(more)です。"
    }
}

/// 予定を見張って、時間になったら声をかける。
public final class ReminderService: @unchecked Sendable {
    private let engine: TalkEngine
    private let source: ScheduleSource
    private let lock = NSLock()
    private var _lead: Int
    /// 何分前に声をかけるか（0 でオフ）。動いている間も変えられる。
    public var leadMinutes: Int { get { lock.withLock { _lead } } set { lock.withLock { _lead = newValue } } }
    private var notified = Set<String>()
    private var task: Task<Void, Never>?

    public init(engine: TalkEngine, source: ScheduleSource, leadMinutes: Int = 10) {
        self.engine = engine; self.source = source; self._lead = leadMinutes
    }

    public func start(interval: Duration = .seconds(30)) {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(for: interval)
            }
        }
    }

    public func stop() { task?.cancel(); task = nil }

    func tick(now: Date = Date()) async {
        let leadMinutes = self.leadMinutes
        guard leadMinutes > 0, source.isAuthorized else { return }
        let events = await source.events(from: now, to: now.addingTimeInterval(Double(leadMinutes + 1) * 60))
        let due = Reminder.due(events: events, now: now, leadMinutes: leadMinutes, notified: notified)
        guard let text = Reminder.phrase(due, now: now) else { return }
        // 話し中・応答中なら、言えない。次の見張りでもう一度試す（始まってしまえば、もう言わない）
        if engine.announce(text) {
            for e in due where e.start == due[0].start { notified.insert(e.id) }
        }
    }
}
