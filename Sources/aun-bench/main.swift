import Foundation

let cmd = CommandLine.arguments.dropFirst().first ?? "help"
switch cmd {
case "llm-fm": try await benchFoundationModels()
case "tts-av": await benchAVSpeech()
case "stt-sa": try await benchSpeechAnalyzer(files: Array(CommandLine.arguments.dropFirst(2)))
case "llm-ollama": try await benchOllama(model: CommandLine.arguments.dropFirst(2).first ?? "qwen3:4b-instruct-2507-q4_K_M")
case "struct-ollama": try await benchStructOllama(model: CommandLine.arguments.dropFirst(2).first ?? "qwen3:4b-instruct-2507-q4_K_M")
case "struct-fm": try await benchStructFM()
default: print("usage: aun-bench <llm-fm|tts-av|stt-sa|llm-ollama [model]|struct-ollama [model]|struct-fm>")
}
