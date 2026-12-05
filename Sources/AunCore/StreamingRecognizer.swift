import AVFoundation
import Foundation
import Speech

/// SpeechAnalyzer（ja-JP）に、押している間の音声を流し続け、離したら確定する。
public final class StreamingRecognizer: @unchecked Sendable {
    public let inputFormat: AVAudioFormat
    private let analyzer: SpeechAnalyzer
    private let continuation: AsyncStream<AnalyzerInput>.Continuation
    private let resultsTask: Task<String, Error>
    private let partial: PartialText

    private init(inputFormat: AVAudioFormat, analyzer: SpeechAnalyzer, continuation: AsyncStream<AnalyzerInput>.Continuation, resultsTask: Task<String, Error>, partial: PartialText) {
        self.inputFormat = inputFormat; self.analyzer = analyzer
        self.continuation = continuation; self.resultsTask = resultsTask; self.partial = partial
    }

    /// ja-JP のモデルが無ければ入れる。
    public static func prepareModel() async throws {
        let t = SpeechTranscriber(locale: Locale(identifier: "ja-JP"), transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
        if let req = try await AssetInventory.assetInstallationRequest(supporting: [t]) {
            try await req.downloadAndInstall()
        }
    }

    public static func begin() async throws -> StreamingRecognizer {
        let transcriber = SpeechTranscriber(locale: Locale(identifier: "ja-JP"), transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
        guard let fmt = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw NSError(domain: "stt", code: 1, userInfo: [NSLocalizedDescriptionKey: "no audio format"])
        }
        let (stream, cont) = AsyncStream<AnalyzerInput>.makeStream()
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let partial = PartialText()
        let results = Task { () -> String in
            var text = ""
            for try await r in transcriber.results {
                let t = String(r.text.characters)
                if r.isFinal { text += t; partial.set(text) } else { partial.set(text + t) }     // 暫定の結果は、確定の結果で置き換わる
            }
            return text
        }
        try await analyzer.start(inputSequence: stream)
        return StreamingRecognizer(inputFormat: fmt, analyzer: analyzer, continuation: cont, resultsTask: results, partial: partial)
    }

    /// いままでの認識結果（確定していない暫定の分も含む）。相槌を選ぶのに使う。
    public var partialText: String { partial.get() }

    /// `inputFormat` に変換済みのバッファを渡す。
    public func feed(_ buffer: AVAudioPCMBuffer) {
        continuation.yield(AnalyzerInput(buffer: buffer))
    }

    /// 入力を閉じて、確定したテキストを返す。
    public func finish() async throws -> String {
        continuation.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        return try await resultsTask.value
    }

    public func cancel() async {
        continuation.finish()
        await analyzer.cancelAndFinishNow()
        resultsTask.cancel()
    }
}

final class PartialText: @unchecked Sendable {
    private let lock = NSLock(); private var text = ""
    func set(_ t: String) { lock.withLock { text = t } }
    func get() -> String { lock.withLock { text } }
}
