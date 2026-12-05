import Foundation

let cmd = CommandLine.arguments.dropFirst().first ?? "help"
switch cmd {
case "llm-fm": try await benchFoundationModels()
case "tts-av": await benchAVSpeech()
case "stt-sa": try await benchSpeechAnalyzer(files: Array(CommandLine.arguments.dropFirst(2)))
default: print("usage: aun-bench <llm-fm|tts-av|stt-sa>")
}
