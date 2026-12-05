import Testing
@testable import AunCore

@Test func defaultCutsOnlyAtSentenceEnd() {
    var c = Chunker()
    #expect(c.push("おはよう、今日は") == [])
    #expect(c.push("いい天気だね。ただし") == ["おはよう、今日はいい天気だね。"])
    #expect(c.flush() == "ただし")
}

@Test func earlyCutAtCommaWhenEnabled() {
    var c = Chunker()
    c.cutFirstChunkEarly = true
    #expect(c.push("おはよう、今日は") == ["おはよう、"])
    #expect(c.flush() == "今日は")
}

@Test func earlyCutAtTenCharsWhenEnabled() {
    var c = Chunker()
    c.cutFirstChunkEarly = true
    #expect(c.push("あいうえおかきくけこさしすせそ") == ["あいうえおかきくけこ"])
}

@Test func laterChunksCutAtSentenceEnd() {
    var c = Chunker()
    _ = c.push("はい。")
    let out = c.push("明日は晴れです。ただし朝は寒いです。")
    #expect(out == ["明日は晴れです。", "ただし朝は寒いです。"])
}

@Test func flushReturnsRemainder() {
    var c = Chunker()
    _ = c.push("はい。")
    _ = c.push("続きです")
    #expect(c.flush() == "続きです")
    #expect(c.flush() == nil)
}

@Test func lipSyncMapsVowelsAndGaps() {
    typealias M = SynthesizedSpeech.Mora
    let moras = [
        M(text: "オ", vowel: "o", start: .seconds(0.1), end: .seconds(0.3)),
        M(text: "ン", vowel: "N", start: .seconds(0.3), end: .seconds(0.4)),
        M(text: "ア", vowel: "a", start: .seconds(0.4), end: .seconds(0.6)),
    ]
    #expect(LipSync.shape(at: 0.05, moras: moras) == .closed)   // 先頭の無音
    #expect(LipSync.shape(at: 0.2, moras: moras) == .o)
    #expect(LipSync.shape(at: 0.35, moras: moras) == .closed)   // ん
    #expect(LipSync.shape(at: 0.5, moras: moras) == .a)
    #expect(LipSync.shape(at: 0.7, moras: moras) == .closed)    // 終わった後
    #expect(abs(LipSync.duration(of: moras) - 0.6) < 1e-9)
}

@Test func emotionTagIsParsedAndStripped() {
    let r = Emotion.parseLeadingTag("[嬉しい] やりましたね。")
    #expect(r.emotion == .happy)
    #expect(r.rest == "やりましたね。")
    let none = Emotion.parseLeadingTag("こんにちは")
    #expect(none.emotion == nil)
    #expect(none.rest == "こんにちは")
    #expect(Emotion.parseLeadingTag("[未知] はい").emotion == nil)
}
