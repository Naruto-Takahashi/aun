import Foundation

/// 話し終えた直後に、待たずに返す相槌。話した内容（認識の暫定結果）から選び、声色と表情を揃える。
public struct AizuchiChoice: Sendable, Equatable {
    public let phrase: String
    public let emotion: Emotion
    public var key: String { "\(phrase)|\(emotion.rawValue)" }
}

public enum AizuchiPicker {
    /// 用意しておく相槌（起動時に声を作っておく）。
    public static let all: [AizuchiChoice] = [
        .init(phrase: "はい、", emotion: .neutral), .init(phrase: "うん、", emotion: .neutral),
        .init(phrase: "うん、", emotion: .worried), .init(phrase: "うん、", emotion: .happy),
        .init(phrase: "えっと、", emotion: .neutral),
    ]

    /// 相槌を選ぶ。付けないほうがよいとき（挨拶など、返事そのものが短い一言のとき、聞き取れていないとき）は nil。
    public static func pick(_ raw: String) -> AizuchiChoice? {
        let t = raw.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "　", with: "")
        guard t.count >= 2 else { return nil }
        func has(_ words: [String]) -> Bool { words.contains(where: t.contains) }
        func make(_ p: String, _ e: Emotion) -> AizuchiChoice { .init(phrase: p, emotion: e) }

        if has(["おはよう", "こんにちは", "こんばんは", "ただいま", "おやすみ", "ありがとう", "助かった", "よろしく", "ごめん", "すみません"]) { return nil }
        if has(["疲れ", "つかれ", "つらい", "辛い", "しんどい", "眠れ", "眠い", "ねむい", "だるい", "落ち込", "悲しい", "失敗", "最悪", "やばい", "不安", "心配"]) { return make("うん、", .worried) }
        if has(["嬉しい", "うれしい", "やった", "楽しかった", "楽しい", "楽しみ", "最高", "できた", "受かった", "合格", "成功", "決まった"]) { return make("うん、", .happy) }
        // 予定や、お願いは、短く受ける
        if has(["予定", "スケジュール", "何時", "何分", "して", "お願い", "頼む", "入れて", "追加", "教えて"]) && !has(["なんで", "どうして", "とは", "って何"]) { return make("はい、", .neutral) }
        // 調べたり、考えたりする質問は、考える間の「えっと」
        if t.hasSuffix("か") || t.hasSuffix("？") || t.hasSuffix("?") || has(["なんで", "どうして", "とは", "って何", "どう思う", "どうすれば", "どっち"]) { return make("えっと、", .neutral) }
        return make("うん、", .neutral)                     // ふつうの話しかけ
    }
}
