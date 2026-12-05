import Testing
@testable import AunCore

@Test func firstChunkCutsAtComma() {
    var c = Chunker()
    #expect(c.push("おはよう、今日は") == ["おはよう、"])
    #expect(c.flush() == "今日は")
}

@Test func firstChunkCutsAtTenCharsWithoutBreak() {
    var c = Chunker()
    let out = c.push("あいうえおかきくけこさしすせそ")
    #expect(out == ["あいうえおかきくけこ"])
}

@Test func laterChunksCutAtSentenceEnd() {
    var c = Chunker()
    _ = c.push("はい、")
    let out = c.push("明日は晴れです。ただし朝は寒いです。")
    #expect(out == ["明日は晴れです。", "ただし朝は寒いです。"])
}

@Test func flushReturnsRemainder() {
    var c = Chunker()
    _ = c.push("はい、")
    _ = c.push("続きです")
    #expect(c.flush() == "続きです")
    #expect(c.flush() == nil)
}
