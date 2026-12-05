import AunCore
import Foundation
import FoundationModels

let instructions = "あなたは親しみやすい日本語の秘書です。返事は1〜2文で短く。"
let prompts = [
    "今日の予定は会議が2件です。一言で伝えて。",
    "来週火曜15時に歯医者、を予定として復唱して。",
    "明日の天気が不安です。励ますひとことをお願い。長めに3文で。",
]
let clock = ContinuousClock()

func benchFoundationModels(rounds: Int = 2) async throws {
    guard case .available = SystemLanguageModel.default.availability else { print("unavailable"); return }
    try await run(label: "fm", prewarm: false, rounds: rounds)
}

func run(label: String, prewarm: Bool, rounds: Int) async throws {
    let session = LanguageModelSession(instructions: instructions)
    if prewarm {
        let t = clock.now
        session.prewarm()
        print("\(label) prewarm call: \((clock.now - t).milliseconds)ms")
    }
    for r in 0..<rounds {
        for p in prompts {
            let s = LanguageModelSession(instructions: instructions)
            let t0 = clock.now
            var first: Duration?
            var updates = 0
            var last = ""
            for try await partial in s.streamResponse(to: p) {
                updates += 1
                if first == nil { first = clock.now - t0 }
                last = partial.content
            }
            let total = clock.now - t0
            print("\(label) r\(r) TTFT=\(String(format: "%.0f", first!.milliseconds))ms total=\(String(format: "%.0f", total.milliseconds))ms updates=\(updates) chars=\(last.count)")
        }
    }
}
