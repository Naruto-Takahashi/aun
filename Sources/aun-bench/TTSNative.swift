import AunCore
import Foundation

/// VOICEVOX Core を C API 直結で呼んだ場合と、localhost の TTS サーバー経由の場合を比べる。
/// サーバー側は scripts/tts_server.sh を先に起動しておく（なければ直結だけ測る）。
func benchTTSNative() async throws {
    let t0 = ContinuousClock.now
    guard let native = VoicevoxNative.discover() else { print("models/voicevox_core が見つかりません"); return }
    print("直結の初期化（dlopen、ONNX Runtime、辞書、声モデルの読み込み）: \(String(format: "%.0f", (ContinuousClock.now - t0).milliseconds)) ms")
    let http = VoicevoxClient()
    let httpUp = await http.isUp()
    let texts = ["はい。", "おかえりなさい、マスター。", "それはおつらかったですね。今は眠くありませんか？", "明日の天気は見られません。お手数ですが、お出かけ前には気象庁をご確認ください。"]
    _ = try await native.synthesize("あ")           // 初回の暖機
    if httpUp { _ = try await http.synthesize("あ") }
    print("文字数 | 直結 ms | HTTP ms | 音声長 s | モーラ終端の差 s（直結 − HTTP）")
    for text in texts {
        var tn = [Double](), th = [Double]()
        var rn: VoicevoxClient.Result?, rh: VoicevoxClient.Result?
        for _ in 0..<5 {
            let a = ContinuousClock.now; rn = try await native.synthesize(text); tn.append((ContinuousClock.now - a).milliseconds)
            if httpUp { let b = ContinuousClock.now; rh = try await http.synthesize(text); th.append((ContinuousClock.now - b).milliseconds) }
        }
        func med(_ v: [Double]) -> String { v.isEmpty ? "-" : String(format: "%.0f", v.sorted()[v.count / 2]) }
        var diff = "-"
        if let rn, let rh, let a = rn.moras.last, let b = rh.moras.last {
            diff = String(format: "%.3f（直結の最後のモーラ %.2f / HTTP %.2f / HTTP の音声長 %.2f）", a.end.seconds - b.end.seconds, a.end.seconds, b.end.seconds, Double(rh.samples.count) / rh.sampleRate)
        }
        let dur = String(format: "%.2f", Double(rn?.samples.count ?? 0) / (rn?.sampleRate ?? 24000))
        print("\(text.count) | \(med(tn)) | \(med(th)) | \(dur) | \(diff)")
    }
}

extension Duration {
    var milliseconds: Double { Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15 }
}
