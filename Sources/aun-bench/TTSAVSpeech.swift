import AVFoundation
import AunCore
import Foundation

/// AVSpeechSynthesizer.write で、最初の音声バッファが出るまでの時間を測る。
@MainActor
func benchAVSpeech(rounds: Int = 3) async {
    let texts = ["おはよう、", "今日は会議が2件あるよ。", "来週の火曜日、15時に歯医者を入れておくね。"]
    let voice = AVSpeechSynthesisVoice(language: "ja-JP")
    print("av voice:", voice?.name ?? "nil", voice?.identifier ?? "")
    let clock = ContinuousClock()
    for r in 0..<rounds {
        for t in texts {
            let synth = AVSpeechSynthesizer()
            let u = AVSpeechUtterance(string: t)
            u.voice = voice
            let t0 = clock.now
            let (first, total, frames): (Duration?, Duration, Int) = await withCheckedContinuation { cont in
                var first: Duration?
                var frames = 0
                synth.write(u) { buf in
                    guard let pcm = buf as? AVAudioPCMBuffer else { return }
                    if pcm.frameLength == 0 {
                        cont.resume(returning: (first, clock.now - t0, frames)); return
                    }
                    if first == nil { first = clock.now - t0 }
                    frames += Int(pcm.frameLength)
                }
            }
            print("av r\(r) chars=\(t.count) first=\(String(format: "%.0f", first?.milliseconds ?? -1))ms total=\(String(format: "%.0f", total.milliseconds))ms frames=\(frames)")
        }
    }
}
