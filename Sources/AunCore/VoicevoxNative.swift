import CVoicevox
import Foundation

/// VOICEVOX Core の C API を直接呼ぶ音声合成（WhiteCUL）。ライブラリは実行時に dlopen で読む。
/// `scripts/tts_server.py` + `VoicevoxClient` の置き換え。
public final class VoicevoxNative: @unchecked Sendable, SpeechBackend {
    public enum Failure: LocalizedError {
        case notFound(String), load(String), api(String, Int32)
        public var errorDescription: String? {
            switch self {
            case .notFound(let s): return "VOICEVOX Core が見つかりません: \(s)"
            case .load(let s): return "VOICEVOX Core を読み込めません: \(s)"
            case .api(let f, let c): return "VOICEVOX Core の \(f) が失敗しました（コード \(c)）"
            }
        }
    }

    // C API の関数の型
    private typealias LoadOrt = @convention(c) (VoicevoxLoadOnnxruntimeOptions, UnsafeMutablePointer<OpaquePointer?>?) -> Int32
    private typealias NewJtalk = @convention(c) (UnsafePointer<CChar>?, UnsafeMutablePointer<OpaquePointer?>?) -> Int32
    private typealias NewSynth = @convention(c) (OpaquePointer?, OpaquePointer?, VoicevoxInitializeOptions, UnsafeMutablePointer<OpaquePointer?>?) -> Int32
    private typealias OpenModel = @convention(c) (UnsafePointer<CChar>?, UnsafeMutablePointer<OpaquePointer?>?) -> Int32
    private typealias ModelMetas = @convention(c) (OpaquePointer?) -> UnsafeMutablePointer<CChar>?
    private typealias LoadModel = @convention(c) (OpaquePointer?, OpaquePointer?, VoicevoxLoadVoiceModelOptions) -> Int32
    private typealias MakeQuery = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UInt32, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32
    private typealias Synthesis = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UInt32, VoicevoxSynthesisOptions, UnsafeMutablePointer<UInt>?, UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?) -> Int32
    private typealias FreeJSON = @convention(c) (UnsafeMutablePointer<CChar>?) -> Void
    private typealias FreeWAV = @convention(c) (UnsafeMutablePointer<UInt8>?) -> Void
    private typealias MakeInit = @convention(c) () -> VoicevoxInitializeOptions
    private typealias MakeLoad = @convention(c) () -> VoicevoxLoadVoiceModelOptions
    private typealias MakeSynth = @convention(c) () -> VoicevoxSynthesisOptions

    private let synthesizer: OpaquePointer?
    private let makeQuery: MakeQuery, synthesis: Synthesis, freeJSON: FreeJSON, freeWAV: FreeWAV, makeSynthOpts: MakeSynth
    private let lock = NSLock()      // 合成は 1 つずつ

    /// `root` は models/voicevox_core（c_api/lib、onnxruntime/lib、dict、models/vvms を含む）。
    public init(root: URL) throws {
        let fm = FileManager.default
        func first(_ dir: String, _ pred: (String) -> Bool) -> String? {
            let d = root.appendingPathComponent(dir)
            return ((try? fm.contentsOfDirectory(atPath: d.path)) ?? []).sorted().first(where: pred).map { d.appendingPathComponent($0).path }
        }
        let corePath = root.appendingPathComponent("c_api/lib/libvoicevox_core.dylib").path
        guard fm.fileExists(atPath: corePath) else { throw Failure.notFound(corePath) }
        guard let ortPath = first("onnxruntime/lib", { $0.hasPrefix("libvoicevox_onnxruntime") && $0.hasSuffix(".dylib") }) else { throw Failure.notFound("onnxruntime/lib") }
        guard let dictPath = first("dict", { $0.hasPrefix("open_jtalk") }) else { throw Failure.notFound("dict/open_jtalk*") }
        guard let h = dlopen(corePath, RTLD_NOW) else { throw Failure.load(String(cString: dlerror())) }
        func sym<T>(_ name: String, as: T.Type) throws -> T {
            guard let p = dlsym(h, name) else { throw Failure.load("\(name) がありません") }
            return unsafeBitCast(p, to: T.self)
        }
        let loadOrt = try sym("voicevox_onnxruntime_load_once", as: LoadOrt.self)
        let newJtalk = try sym("voicevox_open_jtalk_rc_new", as: NewJtalk.self)
        let newSynth = try sym("voicevox_synthesizer_new", as: NewSynth.self)
        let openModel = try sym("voicevox_voice_model_file_open", as: OpenModel.self)
        let metas = try sym("voicevox_voice_model_file_create_metas_json", as: ModelMetas.self)
        let loadModel = try sym("voicevox_synthesizer_load_voice_model", as: LoadModel.self)
        let makeInit = try sym("voicevox_make_default_initialize_options", as: MakeInit.self)
        let makeLoad = try sym("voicevox_make_default_load_voice_model_options", as: MakeLoad.self)
        makeSynthOpts = try sym("voicevox_make_default_synthesis_options", as: MakeSynth.self)
        makeQuery = try sym("voicevox_synthesizer_create_audio_query", as: MakeQuery.self)
        synthesis = try sym("voicevox_synthesizer_synthesis", as: Synthesis.self)
        freeJSON = try sym("voicevox_string_free", as: FreeJSON.self)
        freeWAV = try sym("voicevox_bytes_free", as: FreeWAV.self)

        func check(_ name: String, _ code: Int32) throws { if code != 0 { throw Failure.api(name, code) } }
        var ort: OpaquePointer?
        try ortPath.withCString { f in try check("onnxruntime_load_once", loadOrt(VoicevoxLoadOnnxruntimeOptions(filename: f), &ort)) }
        var jtalk: OpaquePointer?
        try check("open_jtalk_rc_new", newJtalk(dictPath, &jtalk))
        var syn: OpaquePointer?
        try check("synthesizer_new", newSynth(ort, jtalk, makeInit(), &syn))
        synthesizer = syn

        // WhiteCUL を含む声のモデルを読み込む
        var loaded = false
        let vvms = ((try? fm.contentsOfDirectory(atPath: root.appendingPathComponent("models/vvms").path)) ?? []).sorted().filter { $0.hasSuffix(".vvm") }
        for f in vvms {
            var model: OpaquePointer?
            guard openModel(root.appendingPathComponent("models/vvms/\(f)").path, &model) == 0 else { continue }
            if let j = metas(model) {
                let isWhite = String(cString: j).contains("WhiteCUL")
                freeJSON(j)
                if isWhite { try check("load_voice_model", loadModel(syn, model, makeLoad())); loaded = true; break }
            }
        }
        guard loaded else { throw Failure.notFound("WhiteCUL の声モデル（models/vvms）") }
    }

    /// 既定の置き場（環境変数 AUN_VOICEVOX、aun が取得した Application Support、アプリの Resources、カレントから親へたどった models/voicevox_core）から作る。
    /// 声の置き場の候補のうち、C API が置いてあるもの（読み込みはしない）。
    public static func findRoot() -> URL? {
        let fm = FileManager.default
        var cands: [URL] = []
        if let e = ProcessInfo.processInfo.environment["AUN_VOICEVOX"] { cands.append(URL(fileURLWithPath: e)) }
        cands.append(AppPaths.voicevox)                       // aun が取得した声
        if let r = Bundle.main.resourceURL { cands.append(r.appendingPathComponent("voicevox_core")) }
        var dir = URL(fileURLWithPath: fm.currentDirectoryPath)
        for _ in 0..<6 { cands.append(dir.appendingPathComponent("models/voicevox_core")); dir.deleteLastPathComponent() }
        return cands.first { fm.fileExists(atPath: $0.appendingPathComponent("c_api/lib/libvoicevox_core.dylib").path) }
    }

    public static func discover() -> VoicevoxNative? {
        guard let root = findRoot() else { return nil }
        return try? VoicevoxNative(root: root)
    }

    public func isUp() async -> Bool { true }

    public func synthesize(_ text: String, style: Int = VoicevoxClient.styleNormal, speed: Double = 1.1) async throws -> VoicevoxClient.Result {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                do { cont.resume(returning: try self.synthesizeSync(text, style: style, speed: speed)) } catch { cont.resume(throwing: error) }
            }
        }
    }

    private func synthesizeSync(_ text: String, style: Int, speed: Double) throws -> VoicevoxClient.Result {
        lock.lock(); defer { lock.unlock() }
        var qjson: UnsafeMutablePointer<CChar>?
        var code = makeQuery(synthesizer, text, UInt32(style), &qjson)
        guard code == 0, let qjson else { throw Failure.api("create_audio_query", code) }
        defer { freeJSON(qjson) }
        guard var q = try JSONSerialization.jsonObject(with: Data(bytes: qjson, count: strlen(qjson))) as? [String: Any] else { throw Failure.api("audio_query の解釈", -1) }
        q["speedScale"] = speed
        let moras = Self.moras(from: q, speed: speed)
        let body = try JSONSerialization.data(withJSONObject: q)
        var len: UInt = 0
        var wav: UnsafeMutablePointer<UInt8>?
        code = String(decoding: body, as: UTF8.self).withCString { synthesis(synthesizer, $0, UInt32(style), makeSynthOpts(), &len, &wav) }
        guard code == 0, let wav else { throw Failure.api("synthesis", code) }
        defer { freeWAV(wav) }
        let (samples, rate) = try VoicevoxClient.parseWAV(Data(bytes: wav, count: Int(len)))
        return VoicevoxClient.Result(samples: samples, sampleRate: rate, moras: moras)
    }

    /// audio query から、モーラごとの開始・終了時刻（口パク用）を求める。
    static func moras(from q: [String: Any], speed: Double) -> [SynthesizedSpeech.Mora] {
        let sp = speed > 0 ? speed : 1
        func num(_ v: Any?) -> Double { (v as? Double) ?? Double(v as? Int ?? 0) }
        var t = num(q["prePhonemeLength"]) / sp
        var out: [SynthesizedSpeech.Mora] = []
        for p in (q["accent_phrases"] as? [[String: Any]]) ?? [] {
            for m in (p["moras"] as? [[String: Any]]) ?? [] {
                let d = (num(m["consonant_length"]) + num(m["vowel_length"])) / sp
                out.append(.init(text: m["text"] as? String ?? "", vowel: m["vowel"] as? String ?? "", start: .seconds(t), end: .seconds(t + d)))
                t += d
            }
            if let pm = p["pause_mora"] as? [String: Any] { t += num(pm["vowel_length"]) / sp }
        }
        return out
    }
}

/// 声の合成を 1 つにまとめる口。HTTP のサーバー（VoicevoxClient）と、C API 直結（VoicevoxNative）のどちらでも使える。
public protocol SpeechBackend: Sendable {
    func isUp() async -> Bool
    func synthesize(_ text: String, style: Int, speed: Double) async throws -> VoicevoxClient.Result
}

extension SpeechBackend {
    public func synthesize(_ text: String, style: Int = VoicevoxClient.styleNormal) async throws -> VoicevoxClient.Result {
        try await synthesize(text, style: style, speed: 1.1)
    }
}

extension VoicevoxClient: SpeechBackend {}


/// 使える声の探し方: 取得済み・同梱の VOICEVOX Core → 入っている VOICEVOX アプリのエンジン。
public enum VoiceDiscovery {
    public enum Kind: Sendable { case core, engine }
    /// 声が使えるかだけを、軽く調べる（Core は読み込まない）。状態の表示用。
    public static func probe() async -> Kind? {
        if VoicevoxNative.findRoot() != nil { return .core }
        return await VoicevoxEngine().isUp() ? .engine : nil
    }

    public static func discover() async -> (backend: SpeechBackend, kind: Kind)? {
        if let n = VoicevoxNative.discover() { return (n, .core) }
        let e = VoicevoxEngine()
        if await e.isUp() { return (e, .engine) }
        return nil
    }
}
