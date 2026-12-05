import AVFoundation
import AunCore
import Foundation

private final class NullSink: EventSink, @unchecked Sendable {
    func writableCalendarName() -> String? { "（計測）" }
    func exists(title: String, start: Date) async -> Bool { false }
    func save(_ draft: EventDraft) async throws -> String { fatalError("書き込みはしない") }
}

private let tokyo: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    return c
}()
private let evalNow = tokyo.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 10))!

/// say で作った音声を、SpeechAnalyzer で文字にする（実際の認識の誤りを含めるため）。
private func transcribe(_ text: String) async throws -> String {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("aun-eval-\(abs(text.hashValue)).aiff")
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    p.arguments = ["-v", "Kyoko", "-o", url.path, text]
    try p.run(); p.waitUntilExit()
    let rec = try await StreamingRecognizer.begin()
    for b in try convertFile(url, to: rec.inputFormat) { rec.feed(b) }
    let out = try await rec.finish()
    try? FileManager.default.removeItem(at: url)
    return out.trimmingCharacters(in: .whitespacesAndNewlines)
}

private struct Outcome { var found = false, title = false, date = false, time = false, all = false; var ms = 0.0; var draft: EventDraft? }

func benchAddEval(model: String, set: String, runs: Int) async throws {
    let cases = set == "heldout" ? addHeldOutCases : addTunedCases + addRound1Cases
    let ex = OllamaEventExtractor(model: model)
    _ = try? await ex.extract("こんにちは")       // ロードを除く
    print("== 予定の抜き出し \(set)（\(cases.count) 件 × \(runs) 回、\(model)）")

    // 発話 → 認識結果（1 回だけ作る）
    var heard: [String] = []
    for c in cases { heard.append((try? await transcribe(c.text)) ?? c.text) }

    for (label, texts) in [("文字のまま", cases.map(\.text)), ("音声認識を通す", heard)] {
        var add = [Outcome](), neg = [Bool]()
        var lat = [Double]()
        var failures: [String] = []
        for (c, text) in zip(cases, texts) {
            for _ in 0..<runs {
                let flow = EventAddFlow(extractor: ex, sink: NullSink(), calendar: tokyo, clock: { evalNow })
                let t0 = ContinuousClock.now
                _ = await flow.handle(text)
                let ms = (ContinuousClock.now - t0).milliseconds
                let d = flow.pendingDraft
                if let e = c.expect {
                    lat.append(ms)
                    var o = Outcome(); o.ms = ms; o.draft = d
                    if let d {
                        o.found = true
                        o.title = d.title.contains(e.title)
                        let cs = tokyo.dateComponents([.year, .month, .day, .hour, .minute], from: d.start)
                        o.date = cs.year == e.year && cs.month == e.month && cs.day == e.day
                        o.time = cs.hour == e.hour && cs.minute == e.minute
                    }
                    o.all = o.found && o.title && o.date && o.time
                    add.append(o)
                    if !o.all {
                        let got = d.map { "\($0.title) \(tokyo.dateComponents([.month, .day, .hour, .minute], from: $0.start))" } ?? "確認待ちなし"
                        failures.append("  ✘ 「\(text)」 期待 \(e.title) \(e.month)/\(e.day) \(e.hour):\(String(format: "%02d", e.minute)) → \(got.replacingOccurrences(of: "\n", with: " "))")
                    }
                } else {
                    neg.append(d == nil)
                    if d != nil { failures.append("  ✘ 追加ではない「\(text)」が、確認待ちになった: \(d!.title)") }
                }
            }
        }
        func pct(_ n: Int, _ d: Int) -> String { d == 0 ? "-" : String(format: "%.0f%% (%d/%d)", 100 * Double(n) / Double(d), n, d) }
        print("\n--- \(label)")
        print("追加の発話: すべて正解 \(pct(add.filter(\.all).count, add.count)) / 追加と判定 \(pct(add.filter(\.found).count, add.count)) / 日付 \(pct(add.filter(\.date).count, add.count)) / 時刻 \(pct(add.filter(\.time).count, add.count)) / タイトル \(pct(add.filter(\.title).count, add.count))")
        print("追加ではない発話: 正しく見送り \(pct(neg.filter { $0 }.count, neg.count))")
        let sorted = lat.sorted(); if !sorted.isEmpty { print(String(format: "所要時間（追加の発話の中央値）: %.0f ms", sorted[sorted.count / 2])) }
        for f in Set(failures).sorted() { print(f) }
    }
    print("\n認識結果が元の文と違うもの:")
    for (c, h) in zip(cases, heard) where c.text != h { print("  「\(c.text)」→「\(h)」") }
}
