import Testing
import Foundation
@testable import AunCore

@Suite struct VoicevoxEngineTests {
    @Test func finds_whitecul_styles_by_name_not_by_id() throws {
        let json = """
        [{"name":"四国めたん","styles":[{"name":"ノーマル","id":2}]},
         {"name":"WhiteCUL","styles":[{"name":"ノーマル","id":91},{"name":"たのしい","id":92},{"name":"かなしい","id":93},{"name":"びえーん","id":94}]}]
        """
        let j = try JSONSerialization.jsonObject(with: Data(json.utf8))
        let m = try #require(VoicevoxEngine.whiteCULIDs(from: j))
        #expect(m[VoicevoxClient.styleNormal] == 91)
        #expect(m[VoicevoxClient.styleHappy] == 92)
        #expect(m[VoicevoxClient.styleSad] == 93)
        #expect(m[VoicevoxClient.styleCry] == 94)
    }

    @Test func rejects_when_whitecul_is_missing_or_shape_differs() throws {
        let other = try JSONSerialization.jsonObject(with: Data(#"[{"name":"四国めたん","styles":[{"name":"ノーマル","id":2}]}]"#.utf8))
        #expect(VoicevoxEngine.whiteCULIDs(from: other) == nil)
        #expect(VoicevoxEngine.whiteCULIDs(from: ["error": "not found"]) == nil)       // 別のサーバー
    }

    @Test func moras_from_engine_audio_query() {
        // エンジンの audio_query と同じ形（accent_phrases → moras、長さは秒）
        let q: [String: Any] = [
            "prePhonemeLength": 0.1,
            "accent_phrases": [["moras": [
                ["text": "コ", "consonant": "k", "consonant_length": 0.05, "vowel": "o", "vowel_length": 0.10, "pitch": 5.0],
                ["text": "ン", "consonant": NSNull(), "consonant_length": NSNull(), "vowel": "N", "vowel_length": 0.08, "pitch": 5.0],
            ], "accent": 1, "pause_mora": NSNull(), "is_interrogative": false]],
        ]
        let m = VoicevoxNative.moras(from: q, speed: 1.0)
        #expect(m.count == 2)
        #expect(m[0].text == "コ")
        #expect(abs(m[0].start.seconds - 0.1) < 0.001)
        #expect(m[1].start.seconds > m[0].start.seconds)
    }
}
