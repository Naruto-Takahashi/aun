import Foundation

/// 音声認識。実装は aun-bench で比べて決める（#4）。
public protocol SpeechRecognizer: Sendable {
    /// 16kHz モノラルの PCM を逐次受け取り、確定したテキストを返す。
    func recognize(pcm: AsyncStream<[Float]>) async throws -> String
}

/// LLM。実装は aun-bench で比べて決める（#5）。
public protocol LanguageModel: Sendable {
    /// プロンプトからのストリーミング生成。Task のキャンセルで中止できること。
    func generate(prompt: String) -> AsyncThrowingStream<String, Error>
}

/// 音声合成。実装は aun-bench で比べて決める（#6）。
public protocol SpeechSynthesizer: Sendable {
    func synthesize(text: String) async throws -> SynthesizedSpeech
}

/// 合成結果。口パク用に、モーラごとのタイミングを持つ。
public struct SynthesizedSpeech: Sendable {
    public struct Mora: Sendable {
        public let text: String
        public let vowel: String      // a i u e o N cl pau（無声化は大文字）
        public let start: Duration
        public let end: Duration
        public init(text: String, vowel: String = "", start: Duration, end: Duration) {
            self.text = text; self.vowel = vowel; self.start = start; self.end = end
        }
    }
    public let samples: [Float]
    public let sampleRate: Double
    public let moras: [Mora]
    public init(samples: [Float], sampleRate: Double, moras: [Mora]) {
        self.samples = samples; self.sampleRate = sampleRate; self.moras = moras
    }
}
