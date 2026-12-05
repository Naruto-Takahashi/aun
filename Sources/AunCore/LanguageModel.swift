import Foundation

public struct ChatMessage: Sendable {
    public let role: String
    public let content: String
    public init(role: String, content: String) { self.role = role; self.content = content }
}

/// 会話と予定の抜き出しに使う LLM。Ollama、同梱の llama-server など、実装を差し替えられる。
public protocol LanguageModel: Sendable {
    /// 表示用のモデル名。
    var model: String { get }
    /// モデルを読み込んでおく（初回のロードを、最初の返事の遅れから外す）。
    func warmUp() async
    /// 返事を、できた分から順に返す。Task のキャンセルで中止される。
    func stream(messages: [ChatMessage], maxTokens: Int) -> AsyncThrowingStream<String, Error>
    /// JSON スキーマに沿った答えを、1 回で返す（予定の抜き出し用）。返すのは JSON の文字列。
    func completeJSON(messages: [ChatMessage], schema: [String: Any], timeout: TimeInterval) async throws -> String
}

public extension LanguageModel {
    func collect(messages: [ChatMessage], maxTokens: Int = 200) async throws -> String {
        var out = ""
        for try await d in stream(messages: messages, maxTokens: maxTokens) { out += d }
        return out
    }
}
