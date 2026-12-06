import Foundation

/// 「デスクランプつけて」のような、家電の入り切りの依頼を、LLM を通さずに実行する（設計書の Router と同じ考え方）。
/// 対象は、プラグと照明だけ（エアコン・ヒーターなど、つけっぱなしが危ないものは、まだ声では動かさない）。
public enum HomeRouter {
    public struct Action: Equatable, Sendable {
        public let command: String            // turnOn / turnOff
        public let targets: [SwitchBotClient.Device]
    }

    private static let onWords = ["つけて", "つけと", "つけろ", "点けて", "点けと", "付けて", "付けと", "オンに", "オンにして", "点灯"]
    private static let offWords = ["けして", "けすの", "けしと", "消して", "消し", "消灯", "オフに", "オフにして", "きって", "切って"]
    private static let genericNouns = ["ランプ", "ライト", "スタンド", "電球"]
    /// 「電気」「照明」と言われたら、この名前の機器を探す。
    private static let lightAliases = ["でんき", "電気", "照明", "しょうめい", "あかり", "明かり"]

    static func fold(_ s: String) -> String {
        let h = s.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? s
        return (h.applyingTransform(.hiraganaToKatakana, reverse: true) ?? h).lowercased().replacingOccurrences(of: " ", with: "")
    }

    /// 声で動かしてよい機器か（プラグ・照明）。
    public static func isControllable(_ d: SwitchBotClient.Device) -> Bool {
        let t = d.type.lowercased()
        return t.contains("plug") || t.contains("light") || t.contains("bulb")
    }

    /// 「つけて」「消して」のような、入り切りの言葉があるか。
    public static func hasVerb(_ text: String) -> Bool {
        let t = fold(text)
        return (onWords + offWords).contains { t.contains(fold($0)) }
    }

    public static func match(_ text: String, devices: [SwitchBotClient.Device]) -> Action? {
        let t = fold(text)
        let on = onWords.contains { t.contains(fold($0)) }, off = offWords.contains { t.contains(fold($0)) }
        guard on != off else { return nil }                      // どちらでもない、または両方
        let usable = devices.filter(isControllable)
        // 機器の名前（「デスクランプ」）または、名前の末尾の語（「ランプ」）が、発話に入っているもの
        var hits = usable.filter { t.contains(fold($0.name)) }
        if hits.isEmpty {                                       // 「ランプ消して」: 名前に「ランプ」を含む機器すべて
            for g in genericNouns where t.contains(fold(g)) { hits += usable.filter { fold($0.name).contains(fold(g)) } }
        }
        if hits.isEmpty, lightAliases.contains(where: { t.contains(fold($0)) }) {
            hits = usable.filter { $0.type.lowercased().contains("light") }
        }
        var seen = Set<String>()
        hits = hits.filter { seen.insert($0.id).inserted }
        return hits.isEmpty ? nil : Action(command: on ? "turnOn" : "turnOff", targets: hits)
    }
}

/// 家電の操作（SwitchBot）。機器の一覧は、最初に 1 度取って、ファイルに覚える（名前と ID だけ。秘密ではない）。
/// 認証情報（キーチェーン）は、実際に操作や一覧の取得をするときまで読まない（起動を止めず、ふつうの会話で許可を求めないため）。
public actor HomeControl {
    private var client: SwitchBotClient?
    private var clientLoaded: Bool
    private let useKeychain: Bool
    private let cacheURL: URL?
    private var devices: [SwitchBotClient.Device] = []
    private var loaded = false

    /// `client` を渡すと、それを使う（試験用）。なければ、必要になったときに、キーチェーンから読む。
    public init(client: SwitchBotClient? = nil, useKeychain: Bool = true, cacheURL: URL? = AppPaths.support.appendingPathComponent("switchbot-devices.json")) {
        self.client = client; self.clientLoaded = client != nil || !useKeychain; self.useKeychain = useKeychain; self.cacheURL = cacheURL
    }

    private func ensureClient() -> SwitchBotClient? {
        if !clientLoaded { clientLoaded = true; client = useKeychain ? SwitchBotClient.fromKeychain() : nil }
        return client
    }

    private struct Cached: Codable { var id: String, name: String, type: String, infrared: Bool }

    /// 機器の一覧。ファイルにあればそれを使い、なければ SwitchBot から取る。
    private func load(force: Bool = false) async -> Bool {
        if loaded && !force { return true }
        if !force, let cacheURL, let d = try? Data(contentsOf: cacheURL), let c = try? JSONDecoder().decode([Cached].self, from: d), !c.isEmpty {
            devices = c.map { .init(id: $0.id, name: $0.name, type: $0.type, infrared: $0.infrared) }; loaded = true; return true
        }
        guard let client = ensureClient(), let d = try? await client.devices() else { return false }
        devices = d; loaded = true
        if let cacheURL {
            try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(d.map { Cached(id: $0.id, name: $0.name, type: $0.type, infrared: $0.infrared) }).write(to: cacheURL, options: .atomic)
        }
        return true
    }

    /// 機器の一覧を、SwitchBot から取り直す（機器を足したとき）。
    public func refreshDevices() async -> Int? { await load(force: true) ? devices.count : nil }

    /// 家電の依頼なら、実行はせずに、何をするかを（「デスクランプを消す」のように）返す。そうでなければ nil。
    public func preview(_ text: String) async -> String? {
        guard HomeRouter.hasVerb(text), await load() else { return nil }
        guard let a = HomeRouter.match(text, devices: devices) else { return nil }
        return "\(a.targets.map(\.name).joined(separator: "と"))を\(a.command == "turnOn" ? "つける" : "消す")"
    }

    /// 家電の依頼なら、実行して、返事（感情タグ付き）を返す。そうでなければ nil。
    public func handle(_ text: String) async -> String? {
        guard HomeRouter.hasVerb(text), await load() else { return nil }      // 「つけて」「消して」がない発話では、何も読まない
        guard let action = HomeRouter.match(text, devices: devices), let client = ensureClient() else { return nil }
        var done: [String] = [], failed: [String] = []
        for d in action.targets {
            do { try await client.command(action.command, to: d.id); done.append(d.name) } catch { failed.append(d.name) }
        }
        let verb = action.command == "turnOn" ? "つけました" : "消しました"
        if failed.isEmpty { return "[通常]\(done.joined(separator: "と"))を\(verb)。" }
        return "[困り]\(failed.joined(separator: "と"))を操作できませんでした。SwitchBot につながっているか、見てください。"
    }
}
