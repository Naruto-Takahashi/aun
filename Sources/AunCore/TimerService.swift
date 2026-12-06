import Foundation

/// 「5 分タイマー」「30 分後にランプ消して」のような依頼を、LLM を通さずに受ける。時間が来たら、声で知らせる（家電の操作つきなら、その操作も）。
public enum TimerRouter {
    public enum Request: Equatable, Sendable {
        case set(seconds: Int, deviceText: String?)       // deviceText: 「ランプ消して」の部分（時間が来たら、これを家電の依頼として実行する）
        case cancel
        case remaining
    }

    /// 「5 分」「1 時間半」「30 秒」「1 時間 30 分」などの長さ（秒）。なければ nil。
    static func duration(in t: String) -> Int? {
        var total = 0, found = false
        for m in t.matches(of: #/(\d+)\s*時間(半)?/#) { total += (Int(m.1) ?? 0) * 3600 + (m.2 != nil ? 1800 : 0); found = true }
        for m in t.matches(of: #/(\d+)\s*分(半)?/#) { total += (Int(m.1) ?? 0) * 60 + (m.2 != nil ? 30 : 0); found = true }
        for m in t.matches(of: #/(\d+)\s*秒/#) { total += Int(m.1) ?? 0; found = true }
        return found && total > 0 ? total : nil
    }

    public static func match(_ text: String) -> Request? {
        let t = String(text.unicodeScalars.map { (0xFF10...0xFF19).contains($0.value) ? Character(UnicodeScalar($0.value - 0xFF10 + 0x30)!) : Character($0) })   // 全角の数字だけを半角にする（カタカナは、そのまま）
            .replacingOccurrences(of: " ", with: "")
        let hasTimer = t.contains("タイマー") || t.contains("たいまー")
        if hasTimer, ["止めて", "とめて", "キャンセル", "やめて", "取り消", "消して", "解除"].contains(where: t.contains) { return .cancel }
        if hasTimer, ["あと", "残り", "のこり", "何分", "あとどれ"].contains(where: t.contains), duration(in: t) == nil { return .remaining }
        guard let sec = duration(in: t) else { return nil }
        // 「N 分後に〜して」「N 分経ったら〜して」: あとで実行する。「教えて」などは、知らせるだけ
        if let m = t.firstMatch(of: #/(?:後に|後|たったら|経ったら)(.*)$/#), !hasTimer {
            return later(sec, String(m.1))
        }
        // 「30 秒フロアランプつけて」: 先頭に時間があって、家電の操作なら、その時間のあとにする（「N 分間」は、別の意味なので除く）
        if !hasTimer, !t.contains("間"), t.firstMatch(of: #/^\d+(?:時間半?|分半?|秒)(?:\d+(?:分半?|秒))*/#) != nil {
            let rest = t.replacing(#/^\d+(?:時間半?|分半?|秒)(?:\d+(?:分半?|秒))*(?:に|で|したら)?/#, with: "")
            if ["つけて", "点けて", "消して", "入れて", "切って", "オン", "オフ"].contains(where: rest.contains) { return .set(seconds: sec, deviceText: rest) }
        }
        if hasTimer { return .set(seconds: sec, deviceText: nil) }
        return nil
    }

    private static func later(_ sec: Int, _ rest: String) -> Request {
        let notifyOnly = ["", "教えて", "知らせて", "呼んで", "言って", "声かけて", "声をかけて", "お知らせ", "おしえて"]
        let r = rest.trimmingCharacters(in: CharacterSet(charactersIn: "、。ね よ"))
        return .set(seconds: sec, deviceText: notifyOnly.contains(r) ? nil : rest)
    }

    /// 「90 秒」→「1 分 30 秒」のように、声で言いやすく。
    public static func say(_ seconds: Int) -> String {
        let h = seconds / 3600, m = seconds % 3600 / 60, s = seconds % 60
        return [h > 0 ? "\(h)時間" : "", m > 0 ? "\(m)分" : "", s > 0 ? "\(s)秒" : ""].joined()
    }
}

/// 動いているタイマー。保存して、起動し直しても残す。
public actor TimerService {
    struct Entry: Codable, Equatable { var id: String; var fireAt: Date; var seconds: Int; var deviceText: String? }

    private let url: URL?
    private let home: HomeControl
    private var entries: [Entry] = []
    private var tasks: [String: Task<Void, Never>] = [:]
    private let now: @Sendable () -> Date
    /// 時間が来たときに、声で知らせる。
    private var notify: (@Sendable (String) -> Void)?

    public init(url: URL? = AppPaths.support.appendingPathComponent("timers.json"), home: HomeControl, now: @escaping @Sendable () -> Date = { Date() }) {
        self.url = url; self.home = home; self.now = now
        if let url, let d = try? Data(contentsOf: url), let e = try? JSONDecoder().decode([Entry].self, from: d) { entries = e }
    }

    public func setNotify(_ f: @escaping @Sendable (String) -> Void) { notify = f }

    /// 起動時に、残っているタイマーを動かし直す。時刻を過ぎて 1 分以上たったものは、捨てる。
    public func resume() {
        let t = now()
        entries = entries.filter { $0.fireAt.timeIntervalSince(t) > -60 }
        save()
        for e in entries { schedule(e) }
    }

    /// 依頼なら実行して、返事（感情タグ付き）を返す。そうでなければ nil。
    public func handle(_ text: String) async -> String? {
        guard let req = TimerRouter.match(text) else { return nil }
        switch req {
        case .set(let sec, let dev):
            if let dev, await home.preview(dev) == nil { return nil }            // 家電の依頼として読めなければ、タイマーにしない（LLM に任せる）
            let e = Entry(id: UUID().uuidString, fireAt: now().addingTimeInterval(Double(sec)), seconds: sec, deviceText: dev)
            entries.append(e); save(); schedule(e)
            if let dev, let what = await home.preview(dev) { return "[通常]\(TimerRouter.say(sec))後に、\(what)ようにしました。" }
            return "[通常]\(TimerRouter.say(sec))のタイマーを始めました。"
        case .cancel:
            let n = entries.count
            for e in entries { tasks[e.id]?.cancel() }
            tasks = [:]; entries = []; save()
            return n == 0 ? "[通常]動いているタイマーはありません。" : "[通常]タイマーを止めました。"
        case .remaining:
            guard let e = entries.min(by: { $0.fireAt < $1.fireAt }) else { return "[通常]動いているタイマーはありません。" }
            return "[通常]あと\(TimerRouter.say(max(1, Int(e.fireAt.timeIntervalSince(now())))))です。"
        }
    }

    private func schedule(_ e: Entry) {
        let wait = max(0, e.fireAt.timeIntervalSince(now()))
        tasks[e.id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            await self?.fire(e.id)
        }
    }

    private func fire(_ id: String) async {
        guard let e = entries.first(where: { $0.id == id }) else { return }
        entries.removeAll { $0.id == id }; tasks[id] = nil; save()
        var say = "[通常]\(TimerRouter.say(e.seconds))たちました。"
        if let dev = e.deviceText, let r = await home.handle(dev) { say = r }
        notify?(say)
    }

    private func save() {
        guard let url else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(entries) { try? d.write(to: url, options: .atomic) }
    }
}
