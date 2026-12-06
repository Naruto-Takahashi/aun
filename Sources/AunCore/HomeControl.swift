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

/// 家電の操作（SwitchBot）。機器の一覧は、最初に 1 度取って覚える（見つからなければ取り直す）。
public actor HomeControl {
    private let client: SwitchBotClient?
    private var devices: [SwitchBotClient.Device] = []
    private var loaded = false

    public init(client: SwitchBotClient? = SwitchBotClient.fromKeychain()) { self.client = client }

    private func load(force: Bool = false) async -> Bool {
        guard let client else { return false }
        if loaded && !force { return true }
        guard let d = try? await client.devices() else { return false }
        devices = d; loaded = true
        return true
    }

    /// 家電の依頼なら、実行して、返事（感情タグ付き）を返す。そうでなければ nil。
    public func handle(_ text: String) async -> String? {
        guard client != nil else {
            // 認証情報がないとき、家電の依頼かどうかは、機器の名前なしでは分からない。何もしない
            return nil
        }
        guard await load() else { return nil }
        var action = HomeRouter.match(text, devices: devices)
        if action == nil, await load(force: true) { action = HomeRouter.match(text, devices: devices) }
        guard let action, let client else { return nil }
        var done: [String] = [], failed: [String] = []
        for d in action.targets {
            do { try await client.command(action.command, to: d.id); done.append(d.name) } catch { failed.append(d.name) }
        }
        let verb = action.command == "turnOn" ? "つけました" : "消しました"
        if failed.isEmpty { return "[通常]\(done.joined(separator: "と"))を\(verb)。" }
        return "[困り]\(failed.joined(separator: "と"))を操作できませんでした。SwitchBot につながっているか、見てください。"
    }
}
