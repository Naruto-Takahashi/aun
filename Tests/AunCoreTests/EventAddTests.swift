import Foundation
import Testing
@testable import AunCore

private let tokyo: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    return c
}()
// 2026-12-06（日）10:00
private let now = tokyo.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 10))!
private func at(_ d: Int, _ h: Int, _ m: Int = 0, month: Int = 12, year: Int = 2026) -> Date {
    tokyo.date(from: DateComponents(year: year, month: month, day: d, hour: h, minute: m))!
}

private func raw(_ f: (inout RawEvent) -> Void) -> RawEvent { var r = RawEvent(); r.intent = "add_event"; f(&r); return r }

@Suite struct EventDraftBuilderTests {
    private func build(_ r: RawEvent) -> Result<EventDraft, EventDraftBuilder.Failure> { EventDraftBuilder.build(r, now: now, calendar: tokyo) }

    @Test func buildsAPlainEvent() throws {
        let d = try build(raw { $0.title = "歯医者"; $0.dateKind = "weekday"; $0.weekday = "火"; $0.weekOffset = 1; $0.hour = 15 }).get()
        #expect(d.title == "歯医者")
        #expect(d.start == at(8, 15))
        #expect(d.end == at(8, 16))
    }

    @Test func meridiemRules() {
        #expect(EventDraftBuilder.hour24(3, ampm: "") == 15)      // 「3時に歯医者」は午後
        #expect(EventDraftBuilder.hour24(3, ampm: "am") == 3)     // 午前と言われたら午前
        #expect(EventDraftBuilder.hour24(3, ampm: "pm") == 15)
        #expect(EventDraftBuilder.hour24(9, ampm: "") == 9)
        #expect(EventDraftBuilder.hour24(12, ampm: "") == 12)
        #expect(EventDraftBuilder.hour24(12, ampm: "am") == 0)
        #expect(EventDraftBuilder.hour24(12, ampm: "pm") == 12)
        #expect(EventDraftBuilder.hour24(15, ampm: "") == 15)
        #expect(EventDraftBuilder.hour24(15, ampm: "am") == 15)   // 24 時間表記が優先
        #expect(EventDraftBuilder.hour24(0, ampm: "") == 0)
        #expect(EventDraftBuilder.hour24(-1, ampm: "") == nil)
        #expect(EventDraftBuilder.hour24(24, ampm: "") == nil)
    }

    @Test func failures() {
        #expect(build(RawEvent()) == .failure(.notAdd))
        #expect(build(raw { $0.dateKind = "offset"; $0.hour = 9 }) == .failure(.noTitle))
        #expect(build(raw { $0.title = "歯医者"; $0.hour = 9 }) == .failure(.noDate))
        #expect(build(raw { $0.title = "歯医者"; $0.dateKind = "offset"; $0.dayOffset = 1 }) == .failure(.noTime))
        #expect(build(raw { $0.title = "歯医者"; $0.dateKind = "offset"; $0.dayOffset = 1; $0.hour = 9; $0.minute = 75 }) == .failure(.noTime))
        #expect(build(raw { $0.title = "歯医者"; $0.dateKind = "absolute"; $0.month = 2; $0.day = 30; $0.hour = 9 }) == .failure(.invalidDate))
        #expect(build(raw { $0.title = "歯医者"; $0.dateKind = "absolute"; $0.month = 12; $0.day = 1; $0.hour = 9 }) == .failure(.past))      // 黙って翌年に送らない
        #expect(build(raw { $0.title = "歯医者"; $0.dateKind = "offset"; $0.dayOffset = 0; $0.hour = 9 }) == .failure(.past))                 // 今日の 9 時は、10 時には過去
        #expect(build(raw { $0.title = "歯医者"; $0.dateKind = "weekday"; $0.weekday = "?"; $0.hour = 9 }) == .failure(.noDate))
    }

    @Test func negativeMinuteMeansZero() throws {
        let d = try build(raw { $0.title = "飲み会"; $0.dateKind = "offset"; $0.dayOffset = 0; $0.hour = 20; $0.minute = -1; $0.ampm = "pm" }).get()
        #expect(d.start == at(6, 20))
    }

    @Test func farFutureAbsoluteGoesToNextYear() throws {
        let d = try build(raw { $0.title = "面談"; $0.dateKind = "absolute"; $0.month = 1; $0.day = 5; $0.hour = 10 }).get()
        #expect(d.start == at(5, 10, month: 1, year: 2027))
    }
}

@Suite struct MeridiemHintTests {
    @Test func fromWords() {
        #expect(MeridiemHint.from("明日の午後3時に歯医者") == "pm")
        #expect(MeridiemHint.from("夜7時から読書会") == "pm")
        #expect(MeridiemHint.from("明日の朝9時にゼミ") == "am")
        #expect(MeridiemHint.from("午前10時に面談") == "am")
        #expect(MeridiemHint.from("明日の3時に打ち合わせ") == "")       // 言われていなければ、決めない（コードの規則で午後）
        #expect(MeridiemHint.from("朝から夜まで") == "")
    }
}

@Suite struct ReadbackTests {
    @Test func phrasing() {
        let d = EventDraft(title: "歯医者", start: at(8, 15), end: at(8, 16))
        #expect(Readback.phrase(d, calendarName: "自宅", now: now, calendar: tokyo) == "[通常]12月8日、火曜日の、午後3時から、歯医者ですね。カレンダーは、自宅です。登録しますか？")
        let next = EventDraft(title: "面談", start: at(5, 9, 30, month: 1, year: 2027), end: at(5, 10, 30, month: 1, year: 2027))
        #expect(Readback.phrase(next, calendarName: "職場", now: now, calendar: tokyo).contains("2027年1月5日、火曜日の、午前9時半から"))
        #expect(Readback.timePhrase(at(8, 12), calendar: tokyo) == "正午")
        #expect(Readback.timePhrase(at(8, 0, 10), calendar: tokyo) == "午前0時10分")
        #expect(Readback.timePhrase(at(8, 19), calendar: tokyo) == "午後7時")
    }
}

@Suite struct ConfirmationTests {
    @Test func clearYes() {
        for t in ["はい", "はい。", "はい、お願いします。", "お願いします", "うん", "OK", "いいよ", "登録して"] { #expect(Confirmation.classify(t) == .yes, "\(t)") }
    }
    @Test func noIncludingAmbiguousPhrases() {
        for t in ["いいえ", "やめて", "キャンセル", "大丈夫", "大丈夫です。", "いいです", "違う"] { #expect(Confirmation.classify(t) == .no, "\(t)") }
    }
    @Test func mixedOrUnrelatedIsOther() {
        for t in ["はい、でも16時", "はい、16時にして", "明日の天気は？", "えっと", "", "うんうん、そうだね。ところで"] { #expect(Confirmation.classify(t) == .other, "\(t)") }
    }
}

@Suite struct AddTriggerTests {
    @Test func triggers() {
        #expect(AddTrigger.shouldTry("来週火曜15時に歯医者"))
        #expect(AddTrigger.shouldTry("12月20日の10時に面談を入れて"))
        #expect(AddTrigger.shouldTry("明日の予定を追加して"))
        #expect(AddTrigger.shouldTry("明日の午後3時にゼミ"))
    }
    @Test func nonTriggers() {
        #expect(!AddTrigger.shouldTry("明日の予定を教えて"))
        #expect(!AddTrigger.shouldTry("今日は何時から空いてる？"))
        #expect(!AddTrigger.shouldTry("明日の15時の予定は？"))
        #expect(!AddTrigger.shouldTry("ただいま、今日は疲れたよ"))
        #expect(!AddTrigger.shouldTry("今日何時？"))
        #expect(!AddTrigger.shouldTry("明日の15時の予定を消して"))
        #expect(!AddTrigger.shouldTry("15時の面談を変更して"))
        #expect(!AddTrigger.shouldTry("こんにちは"))
    }
}

private final class FakeSink: EventSink, @unchecked Sendable {
    var calendar: String? = "自宅"
    var existing: [(String, Date)] = []
    var saved: [EventDraft] = []
    var failSave = false
    func writableCalendarName() -> String? { calendar }
    func exists(title: String, start: Date) async -> Bool { existing.contains { $0.0 == title && $0.1 == start } }
    func save(_ d: EventDraft) async throws -> String {
        if failSave { throw NSError(domain: "x", code: 1) }
        saved.append(d); return calendar ?? ""
    }
}
private struct FakeExtractor: EventExtracting {
    var result: RawEvent
    var fail = false
    func extract(_ text: String) async throws -> RawEvent { if fail { throw NSError(domain: "x", code: 1) }; return result }
}
private final class Clock: @unchecked Sendable { var t = now }

@Suite struct EventAddFlowTests {
    private let good = raw { $0.title = "歯医者"; $0.dateKind = "weekday"; $0.weekday = "火"; $0.weekOffset = 1; $0.hour = 3; $0.ampm = "pm" }

    private func make(_ r: RawEvent, sink: FakeSink = FakeSink(), clock: Clock = Clock(), fail: Bool = false) -> (EventAddFlow, FakeSink, Clock) {
        (EventAddFlow(extractor: FakeExtractor(result: r, fail: fail), sink: sink, calendar: tokyo, expiry: 60, clock: { clock.t }), sink, clock)
    }

    @Test func modelMeridiemIsIgnored() async {
        // モデルが「3時」に am を付けても、発話に午前の言葉がなければ、午後（1〜7 時の規則）
        let (f, _, _) = make(raw { $0.title = "打ち合わせ"; $0.dateKind = "offset"; $0.dayOffset = 1; $0.hour = 3; $0.ampm = "am" })
        let rb = await f.handle("明日の3時に打ち合わせ")
        #expect(rb?.contains("午後3時から") == true)
    }

    @Test func onWorkingIsCalledOnlyWhenExtracting() async {
        final class Flag: @unchecked Sendable { var n = 0 }
        let flag = Flag()
        let (f, _, _) = make(good)
        _ = await f.handle("来週火曜15時に歯医者", onWorking: { flag.n += 1 })
        #expect(flag.n == 1)
        _ = await f.handle("はい", onWorking: { flag.n += 1 })           // 確認の返事では、抜き出さない
        _ = await f.handle("こんにちは", onWorking: { flag.n += 1 })     // 対象外の発話でも、抜き出さない
        #expect(flag.n == 1)
    }

    @Test func readbackThenYesWrites() async {
        let (f, sink, _) = make(good)
        let rb = await f.handle("来週火曜15時に歯医者")
        #expect(rb?.contains("12月8日、火曜日の、午後3時から、歯医者ですね") == true)
        #expect(f.hasPending)
        #expect(sink.saved.isEmpty)                       // 確認の前には、書かない
        let done = await f.handle("はい。")
        #expect(done == "[嬉しい]自宅に、登録しました。")
        #expect(sink.saved.count == 1)
        #expect(sink.saved[0].start == at(8, 15))
        #expect(!f.hasPending)
    }

    @Test func noCancels() async {
        let (f, sink, _) = make(good)
        _ = await f.handle("来週火曜15時に歯医者")
        let r = await f.handle("やめて")
        #expect(r?.contains("やめておきます") == true)
        #expect(sink.saved.isEmpty)
        #expect(await f.handle("はい") == nil)            // 確認は 1 回きり。もう「はい」は効かない
    }

    @Test func mixedReplyCancelsAndWritesNothing() async {
        let (f, sink, _) = make(good)
        _ = await f.handle("来週火曜15時に歯医者")
        _ = await f.handle("はい、でも16時にして")          // 確認の返事ではない
        #expect(sink.saved.isEmpty)
        #expect(!f.hasPending)
        #expect(await f.handle("はい") == nil)
    }

    @Test func expiresAfterAMinute() async {
        let (f, sink, clock) = make(good)
        _ = await f.handle("来週火曜15時に歯医者")
        clock.t = now.addingTimeInterval(61)
        #expect(!f.hasPending)
        #expect(await f.handle("はい") == nil)
        #expect(sink.saved.isEmpty)
    }

    @Test func interruptDuringExtractionLeavesNothingPending() async {
        // 抜き出しの最中（数秒）に割り込まれたら、あとで復唱ができても、確認待ちを残さない（聞かれていない復唱に「はい」で書き込まない）
        final class Box: @unchecked Sendable { var flow: EventAddFlow? }
        struct Cancelling: EventExtracting {
            let box: Box; let result: RawEvent
            func extract(_ text: String) async throws -> RawEvent { box.flow?.cancelPending(); return result }
        }
        let sink = FakeSink()
        let box = Box()
        let flow = EventAddFlow(extractor: Cancelling(box: box, result: good), sink: sink, calendar: tokyo, clock: { now })
        box.flow = flow
        let r = await flow.handle("来週火曜15時に歯医者")
        #expect(r == "")                                  // 何も言わない
        #expect(!flow.hasPending)
        #expect(await flow.handle("はい") == nil)
        #expect(sink.saved.isEmpty)
    }

    @Test func interruptCancelsPending() async {
        let (f, sink, _) = make(good)
        _ = await f.handle("来週火曜15時に歯医者")
        f.cancelPending()
        #expect(await f.handle("はい") == nil)
        #expect(sink.saved.isEmpty)
    }

    @Test func duplicateIsNotWritten() async {
        let sink = FakeSink(); sink.existing = [("歯医者", at(8, 15))]
        let (f, _, _) = make(good, sink: sink)
        _ = await f.handle("来週火曜15時に歯医者")
        let r = await f.handle("はい")
        #expect(r?.contains("もうあります") == true)
        #expect(sink.saved.isEmpty)
    }

    @Test func saveFailureIsReportedHonestly() async {
        let sink = FakeSink(); sink.failSave = true
        let (f, _, _) = make(good, sink: sink)
        _ = await f.handle("来週火曜15時に歯医者")
        let r = await f.handle("はい")
        #expect(r == "[困り]登録できませんでした。")
        #expect(r?.contains("登録しました") == false)
    }

    @Test func timeHasPassedByConfirmation() async {
        let clock = Clock()
        let (f, sink, _) = make(raw { $0.title = "面談"; $0.dateKind = "offset"; $0.dayOffset = 0; $0.hour = 10; $0.minute = 30 }, clock: clock)
        clock.t = at(6, 10, 29).addingTimeInterval(30)     // 10:29:30 に復唱
        #expect(await f.handle("今日の10時半に面談") != nil)
        clock.t = at(6, 10, 30).addingTimeInterval(10)     // 10:30:10（確認の期限内だが、予定の開始を過ぎた）
        let r = await f.handle("はい")
        #expect(r?.contains("過ぎてしまいました") == true)
        #expect(sink.saved.isEmpty)
    }

    @Test func notWritableCalendar() async {
        let sink = FakeSink(); sink.calendar = nil
        let (f, _, _) = make(good, sink: sink)
        let r = await f.handle("来週火曜15時に歯医者")
        #expect(r?.contains("書き込めるカレンダーが") == true)
        #expect(!f.hasPending)
    }

    @Test func missingPartsAreExplainedNotWritten() async {
        let (f1, s1, _) = make(raw { $0.title = "歯医者"; $0.dateKind = "weekday"; $0.weekday = "火"; $0.weekOffset = 1 })   // 時刻なし
        let r1 = await f1.handle("来週火曜に歯医者の予定を入れて")
        #expect(r1?.contains("時刻が、聞き取れませんでした") == true)
        #expect(s1.saved.isEmpty && !f1.hasPending)
        let (f2, _, _) = make(raw { $0.title = "歯医者"; $0.dateKind = "absolute"; $0.month = 12; $0.day = 1; $0.hour = 9 })
        #expect(await f2.handle("12月1日の9時に歯医者")?.contains("もう過ぎています") == true)
    }

    @Test func extractorFailureAndNonAdd() async {
        let (f, _, _) = make(good, fail: true)
        #expect(await f.handle("明日の予定を入れて")?.contains("うまく聞き取れませんでした") == true)   // 追加の動詞ありは、はっきり伝える
        #expect(await f.handle("明日の午後3時にゼミ") == nil)                                         // 弱い拾い方は、黙って通常の会話へ
        var other = RawEvent(); other.intent = "other"
        let (g, _, _) = make(other)
        #expect(await g.handle("明日の午後3時にゼミ") == nil)
        #expect(await g.handle("こんにちは") == nil)
    }
}

@Suite struct CalendarChoiceTests {
    private typealias C = CalendarChoice.Candidate
    private let all = [
        C(id: "1", title: "自宅", source: "iCloud", writable: true),
        C(id: "2", title: "職場", source: "iCloud", writable: true),
        C(id: "3", title: "予定表", source: "Exchange", writable: true),
        C(id: "4", title: "日本の祝日", source: "Google", writable: false),
        C(id: "5", title: "Daily", source: "Google", writable: true),
    ]
    @Test func prefersGoogleWritable() {
        #expect(CalendarChoice.pick(all, preferred: nil, defaultID: "1")?.title == "Daily")   // システムの既定（自宅）より、Google
    }
    @Test func nameWins() {
        #expect(CalendarChoice.pick(all, preferred: "職場", defaultID: "1")?.title == "職場")
        #expect(CalendarChoice.pick(all, preferred: " daily ", defaultID: "1")?.title == "Daily")   // 大文字小文字・空白は無視
    }
    @Test func unknownOrReadOnlyNameIsNotSilentlyReplaced() {
        #expect(CalendarChoice.pick(all, preferred: "ない名前", defaultID: "1") == nil)
        #expect(CalendarChoice.pick(all, preferred: "日本の祝日", defaultID: "1") == nil)   // 書き込めない
    }
    @Test func fallsBackToSystemDefault() {
        let noGoogle = all.filter { $0.source != "Google" }
        #expect(CalendarChoice.pick(noGoogle, preferred: nil, defaultID: "2")?.title == "職場")
        #expect(CalendarChoice.pick(noGoogle, preferred: nil, defaultID: nil) == nil)
        #expect(CalendarChoice.pick([], preferred: nil, defaultID: "1") == nil)
    }
}

@Suite struct HintTests {
    @Test func minuteFromWords() {
        #expect(MinuteHint.from("8時15分に朝会") == 15)
        #expect(MinuteHint.from("7時半に") == 30)
        #expect(MinuteHint.from("11時に健康診断") == 0)
    }
    @Test func weekdayOverridesModel() {
        var r = RawEvent(); r.dateKind = "weekday"; r.weekday = "月"; r.weekOffset = 0
        DateHint.apply(to: &r, text: "来週の水曜の3時に打ち合わせ")
        #expect(r.weekday == "水" && r.weekOffset == 1)
        var r2 = RawEvent(); r2.dateKind = "absolute"
        DateHint.apply(to: &r2, text: "12月20日の日曜に")
        #expect(r2.dateKind == "absolute" && r2.month == 12 && r2.day == 20)
        var r3 = RawEvent(); r3.dateKind = "offset"; r3.dayOffset = 1
        DateHint.apply(to: &r3, text: "今日の20時に電話会議")
        #expect(r3.dayOffset == 0)
    }
    @Test func numeralMixes() {
        #expect(ScheduleRouter.normalize("二十 5日の午前") == "25日の午前")
        #expect(AddTrigger.shouldTry("25日の午前11時に健康診断"))
    }
}

@Suite struct HintTests2 {
    @Test func hourFromWords() {
        #expect(HourHint.from(ScheduleRouter.normalize("明日の二十 3時に電話")) == 23)
        #expect(HourHint.from("昼1時に") == 1)
        #expect(HourHint.from("2時間後") == nil)
        #expect(MeridiemHint.from("昼1時に打ち合わせ") == "pm")
    }
    @Test func notAddWhenImpression() {
        #expect(!AddTrigger.shouldTry("今日の15時からのドラマ楽しみだな"))
        #expect(AddTrigger.shouldTry("明日の二十 2時に動作テスト"))
    }
}

@Suite struct AizuchiTests {
    @Test func pickByContent() {
        #expect(AizuchiPicker.pick("今日は本当に疲れた") == .init(phrase: "うん、", emotion: .worried))
        #expect(AizuchiPicker.pick("試験に受かったよ") == .init(phrase: "うん、", emotion: .happy))
        #expect(AizuchiPicker.pick("明日の予定を教えて") == .init(phrase: "はい、", emotion: .neutral))
        #expect(AizuchiPicker.pick("どうして空は青いの") == .init(phrase: "えっと、", emotion: .neutral))
        #expect(AizuchiPicker.pick("今日は暑いね") == .init(phrase: "うん、", emotion: .neutral))
        #expect(AizuchiPicker.pick("おはよう") == nil)
        #expect(AizuchiPicker.pick("") == nil)
    }
    @Test func personaMentionsAizuchi() {
        let p = Persona.systemPrompt(aizuchi: .init(phrase: "うん、", emotion: .worried))
        #expect(p.contains("相槌を繰り返さず") && p.contains("心配の声色"))
        #expect(!Persona.systemPrompt().contains("相槌を繰り返さず"))
    }
}
