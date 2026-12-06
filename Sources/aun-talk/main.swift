import AunCore
import Foundation

// aun-talk: 声で話しかけて、声で返ってくる最小のパイプライン（端末版）。
// 操作: Enter で録音の開始/終了。応答中に Enter で割り込み。q で終了。
// 動作確認: aun-talk --file 音声ファイル（マイクの代わりにファイルを流す）

let args = CommandLine.arguments.dropFirst()
func opt(_ name: String) -> String? { args.drop(while: { $0 != name }).dropFirst().first }

let engine = TalkEngine(model: opt("--model") ?? "qwen3:4b-instruct-2507-q4_K_M", tts: await VoiceDiscovery.discover()?.backend ?? VoicevoxClient(), useAizuchi: !args.contains("--no-aizuchi"))
engine.onState = { if $0 == .listening { print("🎙  聞いています…（もう一度 Enter で送信）") } }
engine.onUserText = { print("あなた: \($0.isEmpty ? "（聞き取れませんでした）" : $0)") }
engine.onEmotion = { print("  （表情: \($0.rawValue)）") }
engine.onAssistantText = { text, interrupted in print("WhiteCUL: \(text.isEmpty ? "（応答なし）" : text)\(interrupted ? " …（割り込み）" : "")") }
engine.onTiming = { print("  ⏱ \($0)") }

print("準備中…（音声認識モデル、LLM、相槌）")
do { try await engine.setup() } catch { print(error.localizedDescription); exit(1) }

if let path = opt("--file") {
    try await engine.listenOnceFromFile(URL(fileURLWithPath: path))
    exit(0)
}

guard await engine.authorizeMic() else {
    print("マイクの許可がありません。システム設定 > プライバシーとセキュリティ > マイク で、このターミナルを許可してください。")
    exit(1)
}

func keyStream() -> AsyncStream<UInt8> {
    var old = termios()
    tcgetattr(0, &old)
    var raw = old
    raw.c_lflag &= ~tcflag_t(ICANON | ECHO)
    tcsetattr(0, TCSANOW, &raw)
    atexit_b { var o = old; tcsetattr(0, TCSANOW, &o) }
    return AsyncStream { cont in
        Thread.detachNewThread {
            var b: UInt8 = 0
            while read(0, &b, 1) == 1 { cont.yield(b) }
            cont.finish()
        }
    }
}

print("準備完了。Enter で話し始め、もう一度 Enter で送信。応答中の Enter は割り込み。q で終了。")
for await key in keyStream() {
    if key == UInt8(ascii: "q") { break }
    if key == 10 || key == 13 || key == 32 { await engine.toggle() }
}
