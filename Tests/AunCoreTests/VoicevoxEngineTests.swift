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

@Suite struct LlamaTests {
    @Test func reads_streamed_text_from_sse() {
        let line = #"{"choices":[{"finish_reason":null,"index":0,"delta":{"content":"こんにちは"}}]}"#
        #expect(LlamaServerChat.delta(fromSSE: line) == "こんにちは")
        #expect(LlamaServerChat.delta(fromSSE: #"{"choices":[{"delta":{"role":"assistant","content":null}}]}"#) == nil)
        #expect(LlamaServerChat.delta(fromSSE: "not json") == nil)
    }
    @Test func recommends_a_smaller_model_for_small_ram() {
        #expect(LlamaRuntime.recommended(ramBytes: 8 << 30).id == "qwen3-4b-instruct-2507")
        #expect(LlamaRuntime.recommended(ramBytes: 32 << 30).id == "qwen3-8b")
        #expect(OllamaSetup.recommendedModel(ramBytes: 8 << 30).name.hasPrefix("qwen3:4b"))
    }
    @Test func sha256_of_a_file() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("aun-sha-\(UUID().uuidString)")
        try Data("abc".utf8).write(to: u); defer { try? FileManager.default.removeItem(at: u) }
        #expect(try LlamaRuntime.sha256(of: u) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}
