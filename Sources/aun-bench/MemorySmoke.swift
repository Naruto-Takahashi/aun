import AunCore
import Foundation

/// 会話の記憶の、畳みと思い出しを 1 回ずつ確かめる（LLM は 2 回だけ呼ぶ）。
func benchMemorySmoke(model: String) async throws {
    let llm = OllamaChat(model: model)
    await llm.warmUp()
    let m = ConversationMemory(url: nil, keep: 2, limit: 6)
    let talk: [(String, String)] = [
        ("user", "うちで猫を飼っているんだ。名前はもち。"), ("assistant", "もちちゃんですね。かわいい名前です。"),
        ("user", "来週の金曜は、実家に帰るから予定を入れないでね。"), ("assistant", "分かりました。金曜は空けておきますね。"),
        ("user", "最近、朝がつらくて。"), ("assistant", "それは心配です。無理せず休んでくださいね。"),
        ("user", "コーヒーは苦手で、いつも紅茶なんだ。"), ("assistant", "紅茶がお好きなんですね。"),
    ]
    for (r, c) in talk { m.append(role: r, content: c) }
    let t0 = ContinuousClock.now
    await m.compactIfNeeded(using: llm)
    print("畳み（\(ContinuousClock.now - t0)）→ 要約:", m.summaryText)
    print("残った発言:", m.recent().count, "/ 覚えておくこと:", m.factList)
    for q in ["うちの猫の名前、覚えてる？", "来週の金曜って、何か予定あったっけ？", "犬の名前は何だったっけ？"] {
        let msgs = [ChatMessage(role: "system", content: Persona.systemPrompt(memory: m.summaryText, facts: m.factList))] + m.recent() + [ChatMessage(role: "user", content: q)]
        let a = try await llm.collect(messages: msgs, maxTokens: 120)
        print("Q「\(q)」→ \(a)")
    }
}
