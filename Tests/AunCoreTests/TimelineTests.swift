import Testing
@testable import AunCore

@Test func intervalBetweenMarks() async throws {
    var t = Timeline()
    t.mark("a")
    try await Task.sleep(for: .milliseconds(20))
    t.mark("b")
    let d = try #require(t.interval(from: "a", to: "b"))
    #expect(d.milliseconds >= 15)
}

@Test func missingMarkReturnsNil() {
    var t = Timeline()
    t.mark("a")
    #expect(t.interval(from: "a", to: "zzz") == nil)
}
