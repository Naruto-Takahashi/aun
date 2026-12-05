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
