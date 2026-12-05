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
