import Foundation

/// 返事の感情。声のスタイルと、立ち絵の表情に対応づける。
public enum Emotion: String, CaseIterable, Sendable {
    case neutral = "通常", happy = "嬉しい", worried = "心配", surprised = "驚き", troubled = "困り", shy = "照れ"

    /// VOICEVOX（WhiteCUL）のスタイル ID。
    public var voiceStyle: Int {
        switch self {
        case .happy: return VoicevoxClient.styleHappy
        case .worried, .troubled: return VoicevoxClient.styleSad
        default: return VoicevoxClient.styleNormal
        }
    }

    /// 先頭の `[嬉しい]` のような感情タグを取り出す。タグがなければ (nil, 元の文字列)。
    public static func parseLeadingTag(_ text: String) -> (emotion: Emotion?, rest: String) {
        guard text.hasPrefix("["), let close = text.firstIndex(of: "]") else { return (nil, text) }
        let name = String(text[text.index(after: text.startIndex)..<close])
        let rest = String(text[text.index(after: close)...]).trimmingCharacters(in: .whitespaces)
        return (Emotion(rawValue: name), rest)
    }
}
