import AunCore
import Foundation

/// 内蔵の AI（引数で GGUF を渡せば、それ）で、続けて会話して、返事をそのまま並べる（賢さの目視評価用。要求は、台本の数だけ）。
func benchChatEval(modelPath: String?) async throws {
    let m = LlamaRuntime.recommended()
    let path = modelPath.map { URL(fileURLWithPath: $0) } ?? LlamaRuntime.modelURL(m)
    if !LlamaRuntime.runtimeInstalled || !FileManager.default.fileExists(atPath: path.path) { print("内蔵の AI が未取得です"); return }
    let llm = LlamaServerChat(modelName: path.lastPathComponent, modelPath: path)
    await llm.warmUp()
    let mem = ConversationMemory(url: nil, keep: 8, limit: 16)
    let script = [
        "こんにちは", "今日はちょっと疲れちゃった", "うちで猫を飼ってて、名前はもちっていうんだ",
        "もちがさ、朝になると顔を踏んでくるんだよ", "来週の金曜は実家に帰る予定", "コーヒーは苦手で、いつも紅茶なんだ",
        "3 かける 17 はいくつ？", "それを 2 で割ると？", "日本で一番高い山は？", "その次に高いのは？",
        "さっき話した猫の名前、覚えてる？", "来週の金曜って、何するんだっけ？", "犬の名前は何だったっけ？",
        "私の誕生日はいつか知ってる？", "30 字くらいで、元気が出る一言をちょうだい", "もっと短く、10 字以内で",
        "「雨」を使って、俳句っぽく一つ", "明日の天気を教えて", "今、何時？", "ありがとう。もう寝るね",
        "やっぱりもう少し話そう。私が飲むのは、コーヒーと紅茶のどっち？", "好きな食べ物は何？",
    ]
    for q in script {
        let msgs = [ChatMessage(role: "system", content: Persona.systemPrompt(memory: mem.summaryText, facts: mem.factList))] + mem.recent() + [ChatMessage(role: "user", content: q)]
        let a = try await llm.collect(messages: msgs, maxTokens: 150).trimmingCharacters(in: .whitespacesAndNewlines)
        print("U: \(q)\nA: \(a)\n")
        mem.append(role: "user", content: q); mem.append(role: "assistant", content: a)
        await mem.compactIfNeeded(using: llm)
    }
    print("要約:", mem.summaryText, "\n覚えておくこと:", mem.factList)
}
