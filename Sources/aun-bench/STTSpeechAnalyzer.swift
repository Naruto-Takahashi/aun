import AVFoundation
import AunCore
import Foundation
import Speech

/// SpeechAnalyzer で、ファイルを流してから最終結果が出るまでの時間を測る。
func benchSpeechAnalyzer(files: [String]) async throws {
    let locale = Locale(identifier: "ja-JP")
    func makeTranscriber() -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [],
                          reportingOptions: [], attributeOptions: [])
    }
    let transcriber0 = makeTranscriber()
    if !(await SpeechTranscriber.installedLocales).contains(where: { $0.identifier == "ja-JP" || $0.identifier == "ja_JP" }) {
        print("stt: ja-JP model not installed; requesting download")
        if let req = try await AssetInventory.assetInstallationRequest(supporting: [transcriber0]) {
            try await req.downloadAndInstall()
        }
    }
    let clock = ContinuousClock()
    for f in files {
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: f))
        let transcriber = makeTranscriber()
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let t0 = clock.now
        let collector = Task { () -> String in
            var text = ""
            for try await r in transcriber.results { text += String(r.text.characters) }
            return text
        }
        try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
        let text = try await collector.value
        let dur = Double(file.length) / file.fileFormat.sampleRate * 1000
        print("stt \((f as NSString).lastPathComponent) audio=\(String(format: "%.0f", dur))ms finalize=\(String(format: "%.0f", (clock.now - t0).milliseconds))ms text=\(text)")
    }
}
