import AunCore
import Foundation

let cmd = CommandLine.arguments.dropFirst().first ?? "help"
switch cmd {
case "llm-fm": try await benchFoundationModels()
case "tts-av": await benchAVSpeech()
case "tts-native": try await benchTTSNative()
case "add-dry":
    let a = Array(CommandLine.arguments.dropFirst(2))
    try await benchAddDryRun(model: a.first ?? "qwen3:8b", texts: Array(a.dropFirst()))
case "add-eval":
    let a = Array(CommandLine.arguments.dropFirst(2))   // add-eval <tuned|heldout> [model] [回数]
    try await benchAddEval(model: a.count > 1 ? a[1] : "qwen3:8b", set: a.first ?? "tuned", runs: a.count > 2 ? Int(a[2]) ?? 3 : 3)
case "voice-install-decline":      // 本物のダウンローダーで、規約の問いまで進み、同意せずに止める（何も入れない）
    let inst = VoicevoxInstaller(root: FileManager.default.temporaryDirectory.appendingPathComponent("aun-vv-\(UUID().uuidString)/voicevox_core"))
    do {
        try await inst.install(consent: { t in print("規約の問いに到達（\(t.count) 文字）:\n\(t.prefix(200))…"); return false }, progress: { print("  \($0.prefix(100))") })
    } catch { print("結果: \(error.localizedDescription)") }
case "llama-smoke":      // 同梱用 llama-server の動作確認（モデルは、引数で渡した GGUF。要求は 2 回だけ）
    guard let path = CommandLine.arguments.dropFirst(2).first else { print("llama-smoke <gguf のパス>"); break }
    if !LlamaRuntime.runtimeInstalled { try await LlamaRuntime.installRuntime { print(String(format: "  runtime %.0f%%", $0 * 100)) } }
    let chat = LlamaServerChat(modelName: "smoke", modelPath: URL(fileURLWithPath: path))
    let t0 = ContinuousClock.now
    await chat.warmUp()
    print("起動まで:", ContinuousClock.now - t0)
    var out = ""; var first: Duration?
    let t1 = ContinuousClock.now
    for try await d in chat.stream(messages: [ChatMessage(role: "user", content: "こんにちは。一言で挨拶して。")], maxTokens: 40) { if first == nil { first = ContinuousClock.now - t1 }; out += d }
    print("最初の文字まで:", first as Any, "→", out)
    let j = try await chat.completeJSON(messages: [ChatMessage(role: "user", content: "明日の10時に歯医者。intent は add_event、hour は 10。")], schema: ["type": "object", "properties": ["intent": ["type": "string", "enum": ["add_event", "other"]], "hour": ["type": "integer"]], "required": ["intent", "hour"]], timeout: 30)
    print("JSON:", j)
    chat.stop()
case "engine-smoke":      // 入っている VOICEVOX エンジンでの合成を確かめる（再生はしない）
    let e = VoicevoxEngine()
    print("本物のエンジン（WhiteCUL あり）:", await e.isUp())
    for style in [VoicevoxClient.styleNormal, VoicevoxClient.styleHappy] {
        let t0 = ContinuousClock.now
        let r = try await e.synthesize("こんにちは、マスター。", style: style, speed: 1.1)
        print("style \(style): \(r.samples.count) サンプル / \(Int(r.sampleRate))Hz / モーラ \(r.moras.count) / \(ContinuousClock.now - t0)")
        print("   先頭のモーラ:", r.moras.prefix(3).map { "\($0.text)@\($0.start)" })
    }
case "backend-compare":      // backend-compare <ollama のモデル> <gguf のパス>
    let a = Array(CommandLine.arguments.dropFirst(2))
    guard a.count == 2 else { print("backend-compare <ollama のモデル> <gguf のパス>"); break }
    try await benchBackendCompare(ollamaModel: a[0], gguf: URL(fileURLWithPath: a[1]))
case "chat-eval": try await benchChatEval(modelPath: CommandLine.arguments.dropFirst(2).first)
case "memory-smoke": try await benchMemorySmoke(model: CommandLine.arguments.dropFirst(2).first ?? "qwen3:4b-instruct-2507-q4_K_M")
case "tool-smoke":      // tool-smoke <gguf のパス>
    guard let p = CommandLine.arguments.dropFirst(2).first else { print("tool-smoke <gguf のパス>"); break }
    try await benchToolSmoke(gguf: URL(fileURLWithPath: p))
case "stt-sa": try await benchSpeechAnalyzer(files: Array(CommandLine.arguments.dropFirst(2)))
case "llm-ollama": try await benchOllama(model: CommandLine.arguments.dropFirst(2).first ?? "qwen3:4b-instruct-2507-q4_K_M")
case "struct-ollama":
    let m = CommandLine.arguments.dropFirst(2).first ?? "qwen3:4b-instruct-2507-q4_K_M"
    try await benchStructOllama(model: m, set: "調整用", cases: tunedCases)
    try await benchStructOllama(model: m, set: "未調整", cases: heldOutCases)
case "struct-fm":
    let greedy = CommandLine.arguments.dropFirst(2).first != "random"
    try await benchStructFM(set: "調整用", cases: tunedCases, greedy: greedy)
    try await benchStructFM(set: "未調整", cases: heldOutCases, greedy: greedy)
default: print("usage: aun-bench <llm-fm|tts-av|tts-native|add-dry <model> <発話>…|add-eval <tuned|heldout> [model] [回数]|stt-sa|llm-ollama [model]|struct-ollama [model]|struct-fm>")
}
