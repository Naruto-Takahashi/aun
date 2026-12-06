import Foundation
import Testing
@testable import AunCore

/// 決まった答えを返す、試験用の LLM。
private struct StubLLM: LanguageModel {
    let model = "stub"
    let reply: String?
    func warmUp() async {}
    func stream(messages: [ChatMessage], maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { c in
            if let reply { c.yield(reply); c.finish() } else { c.finish(throwing: URLError(.cannotConnectToHost)) }
        }
    }
    func completeJSON(messages: [ChatMessage], schema: [String: Any], timeout: TimeInterval) async throws -> String { "{}" }
}

private func tempURL() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("aun-mem-\(UUID().uuidString)/conversation.json") }

@Suite struct ConversationMemoryTests {
    @Test("保存して、起動し直しても覚えている") func t1() {
        let url = tempURL()
        let a = ConversationMemory(url: url)
        a.append(role: "user", content: "猫を飼っています")
        a.append(role: "assistant", content: "いいですね")
        let b = ConversationMemory(url: url)
        #expect(b.recent().map(\.content) == ["猫を飼っています", "いいですね"])
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    @Test("多くなったら古い分を要約に畳み、直近だけ残す") func t2() async {
        let m = ConversationMemory(url: nil, keep: 2, limit: 4)
        for i in 0..<6 { m.append(role: i % 2 == 0 ? "user" : "assistant", content: "発言\(i)") }
        await m.compactIfNeeded(using: StubLLM(reply: "猫を飼っている。"))
        #expect(m.summaryText == "猫を飼っている。")
        #expect(m.recent().map(\.content) == ["発言4", "発言5"])
    }

    @Test("要約に失敗したら、何も捨てない") func t3() async {
        let m = ConversationMemory(url: nil, keep: 2, limit: 4)
        for i in 0..<6 { m.append(role: "user", content: "発言\(i)") }
        await m.compactIfNeeded(using: StubLLM(reply: nil))
        #expect(m.summaryText.isEmpty)
        #expect(m.recent().count == 6)
    }

    @Test("上限までは畳まない") func t4() async {
        let m = ConversationMemory(url: nil, keep: 2, limit: 4)
        for i in 0..<4 { m.append(role: "user", content: "発言\(i)") }
        await m.compactIfNeeded(using: StubLLM(reply: "要約"))
        #expect(m.summaryText.isEmpty && m.recent().count == 4)
    }

    @Test("忘れる") func t5() {
        let url = tempURL()
        let m = ConversationMemory(url: url)
        m.append(role: "user", content: "秘密")
        m.forget()
        #expect(m.isEmpty && ConversationMemory(url: url).isEmpty)
    }

    @Test("覚え書きは、システムの文に入る") func t6() {
        #expect(Persona.systemPrompt(memory: "猫を飼っている。").contains("猫を飼っている。"))
        #expect(!Persona.systemPrompt(memory: "").contains("以前の会話の覚え書き"))
    }
}
