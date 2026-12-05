import Foundation

/// 口パクの口の形。立ち絵の口の差分に、母音で対応づける。
public enum MouthShape: String, CaseIterable, Sendable {
    case closed, a, i, u, e, o
}

public enum LipSync {
    /// VOICEVOX の母音（a i u e o、N、cl、pau。無声化は大文字）から口の形を決める。
    public static func shape(vowel: String) -> MouthShape {
        switch vowel {
        case "a": return .a
        case "i": return .i
        case "u": return .u
        case "e": return .e
        case "o": return .o
        default: return .closed   // N（ん）、cl（っ）、pau、無声化した母音は閉じる
        }
    }

    /// 発話の先頭からの経過時間（秒）に対する口の形。モーラの範囲の外は閉じる。
    public static func shape(at seconds: Double, moras: [SynthesizedSpeech.Mora]) -> MouthShape {
        for m in moras {
            let s = m.start.seconds, e = m.end.seconds
            if seconds >= s && seconds < e { return shape(vowel: m.vowel) }
            if s > seconds { break }
        }
        return .closed
    }

    /// 発話の長さ（最後のモーラの終わり）。
    public static func duration(of moras: [SynthesizedSpeech.Mora]) -> Double {
        moras.last?.end.seconds ?? 0
    }
}

extension Duration {
    public var seconds: Double {
        let c = components
        return Double(c.seconds) + Double(c.attoseconds) / 1e18
    }
}
