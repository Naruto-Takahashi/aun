import Foundation

/// LLM のストリームを TTS 向けに区切る（設計書 第 6 節）。
/// 既定は文末（。！？）でだけ切る。文の途中で切ると、VOICEVOX が断片を 1 文として読んで、
/// 音の高さが不自然に落ちる（VoxMate も文末でしか切っていなかった）。
/// 最初の一文を短くするのは、プロンプト側で行う（Persona）。
public struct Chunker {
    /// true にすると、1 つ目だけ読点・約 10 文字で切る（速いが、不自然になりやすい）。
    public var cutFirstChunkEarly = false
    public var firstChunkChars = 10
    public var maxChunkChars = 60
    private var buffer = ""
    private var emitted = 0
    private static let firstBreaks: Set<Character> = ["、", "，", ",", "。", "！", "？", "!", "?", "\n"]
    private static let sentenceEnds: Set<Character> = ["。", "！", "？", "!", "?", "\n"]

    public init() {}

    /// 新しい文字列を渡し、確定した区切りを返す。
    public mutating func push(_ text: String) -> [String] {
        buffer += text
        var out: [String] = []
        while let cut = nextCut() {
            let chunk = String(buffer[..<cut]).trimmingCharacters(in: .whitespacesAndNewlines)
            buffer = String(buffer[cut...])
            if !chunk.isEmpty { out.append(chunk); emitted += 1 }
        }
        return out
    }

    /// 残りを返す。
    public mutating func flush() -> String? {
        let rest = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        if rest.isEmpty { return nil }
        emitted += 1
        return rest
    }

    private func nextCut() -> String.Index? {
        if emitted == 0 && cutFirstChunkEarly {
            // 1 つ目: 読点などがあればそこで、なければ firstChunkChars 文字で切る
            for (i, ch) in zip(buffer.indices, buffer) where Self.firstBreaks.contains(ch) && buffer.distance(from: buffer.startIndex, to: i) >= 2 {
                return buffer.index(after: i)
            }
            if buffer.count >= firstChunkChars { return buffer.index(buffer.startIndex, offsetBy: firstChunkChars) }
            return nil
        }
        for (i, ch) in zip(buffer.indices, buffer) where Self.sentenceEnds.contains(ch) {
            return buffer.index(after: i)
        }
        if buffer.count >= maxChunkChars {
            return buffer.index(buffer.startIndex, offsetBy: maxChunkChars)
        }
        return nil
    }
}
