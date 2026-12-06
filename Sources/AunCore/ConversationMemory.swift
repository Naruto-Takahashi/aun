import Foundation

/// 会話の記憶。直近のやり取りはそのまま持ち、古い分は要約に畳む。ファイルに保存して、起動し直しても覚えている。
/// 保存先は `AppPaths.support/conversation.json`（この Mac の中だけ。外へは送らない）。
public final class ConversationMemory: @unchecked Sendable {
    struct Stored: Codable { var summary: String; var turns: [Turn]; var updated: Date; var facts: [String]? }
    struct Turn: Codable, Equatable { var role: String; var content: String }

    private let lock = NSLock()
    private let url: URL?
    private var summary = ""
    private var facts: [String] = []
    private var turns: [Turn] = []
    private var compacting = false
    /// 要約に畳んだあとも、そのまま残す、直近のやり取り（発言の数）。
    public let keep: Int
    /// これを超えたら、古い分を要約に畳む（発言の数）。
    public let limit: Int

    public init(url: URL? = AppPaths.support.appendingPathComponent("conversation.json"), keep: Int = 8, limit: Int = 16) {
        self.url = url; self.keep = keep; self.limit = limit
        if let url, let d = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(Stored.self, from: d) {
            summary = s.summary; turns = s.turns; facts = s.facts ?? []
        }
    }

    /// これまでの要約（なければ空）。
    public var summaryText: String { lock.withLock { summary } }
    /// ユーザーについて、長く覚えておくこと（ペットの名前、好み、事情など）。畳むたびに、見直して更新する。
    public var factList: [String] { lock.withLock { facts } }
    /// 直近のやり取り。
    public func recent() -> [ChatMessage] { lock.withLock { turns.map { ChatMessage(role: $0.role, content: $0.content) } } }
    public var isEmpty: Bool { lock.withLock { summary.isEmpty && turns.isEmpty && facts.isEmpty } }

    public func append(role: String, content: String) {
        lock.withLock { turns.append(Turn(role: role, content: content)); save() }
    }

    /// 全部忘れる（ファイルも消す）。
    public func forget() {
        lock.withLock { summary = ""; turns = []; facts = []; if let url { try? FileManager.default.removeItem(at: url) } }
    }

    /// 発言が多くなっていたら、古い分を要約に畳む。要約に失敗したら、何も捨てない。
    public func compactIfNeeded(using llm: any LanguageModel) async {
        let job: (old: [Turn], prior: String, facts: [String])? = lock.withLock {
            guard !compacting, turns.count > limit else { return nil }
            compacting = true
            return (Array(turns.prefix(turns.count - keep)), summary, facts)
        }
        guard let (old, prior, oldFacts) = job else { return }
        defer { lock.withLock { compacting = false } }
        let lines = old.map { ($0.role == "user" ? "ユーザー" : "WhiteCUL") + ": " + $0.content }.joined(separator: "\n")
        let prompt = """
        会話の記録を、あとで思い出すための覚え書きに畳む。
        \(prior.isEmpty ? "" : "これまでの覚え書き:\n\(prior)\n\n")新しい会話:
        \(lines)

        上を合わせて、日本語の覚え書きにする。ユーザーの事情・好み・約束・話題・決まったことを中心に、200 字以内。会話にないことは書かない。覚え書きの文だけを出す。
        """
        guard let out = try? await llm.collect(messages: [ChatMessage(role: "user", content: prompt)], maxTokens: 400) else { return }
        let text = out.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        // 長く覚えておくこと。失敗しても、要約は進める（今ある分を残す）。
        let newFacts = await Self.extractFacts(from: lines, existing: oldFacts, using: llm) ?? oldFacts
        lock.withLock {
            summary = String(text.prefix(400))
            facts = newFacts
            turns.removeFirst(min(old.count, turns.count))       // 畳んでいる間に増えた分は、残る
            save()
        }
    }

    /// 会話から、ユーザーについて長く覚えておくことを、今ある分と合わせて見直す。1 行に 1 つ。
    static func extractFacts(from lines: String, existing: [String], using llm: any LanguageModel) async -> [String]? {
        let prompt = """
        ユーザーについて、長く覚えておくべきことの一覧を更新する。
        今の一覧:
        \(existing.isEmpty ? "（なし）" : existing.map { "- " + $0 }.joined(separator: "\n"))

        新しい会話:
        \(lines)

        新しい会話で、ユーザー自身が自分について話した、変わりにくい事実だけを、一覧に足し、変わったことは直す。あいさつ・一時的な予定・その日の気分・雑談は入れない。ユーザーが言っていないことは、絶対に書かない。話していなければ、今の一覧をそのまま出す。各項目は 30 字以内で、1 行に 1 つ、「- 」で始める。全部で 20 項目以内。一覧だけを出す。
        """
        guard let out = try? await llm.collect(messages: [ChatMessage(role: "user", content: prompt)], maxTokens: 500) else { return nil }
        let said = lines.split(separator: "\n").filter { $0.hasPrefix("ユーザー:") }.joined(separator: "\n")
        let items = out.split(separator: "\n").compactMap { l -> String? in
            let t = l.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("-") else { return nil }
            let v = t.dropFirst().trimmingCharacters(in: .whitespaces)
            return v.isEmpty || v.contains("（なし）") ? nil : String(v.prefix(60))
        }
        // 今の一覧にあったもの、または、ユーザーの発言に根拠があるものだけを残す（小さなモデルは、ありもしない事実を作る）
        return Array(items.filter { existing.contains($0) || isGrounded($0, in: said) }.prefix(20))
    }

    /// 項目の中身（「見出し：中身」の中身）の 3 文字（短ければ 2 文字）の並びが、ユーザーの発言に出てくるか。
    static func isGrounded(_ fact: String, in said: String) -> Bool {
        let body = fact.split(whereSeparator: { "：:".contains($0) }).last.map(String.init) ?? fact
        let chars = Array(body.filter { !" 　、。".contains($0) })
        guard chars.count >= 2 else { return false }
        let n = min(3, chars.count)
        return (0...(chars.count - n)).contains { said.contains(String(chars[$0..<($0 + n)])) }
    }

    private func save() {
        guard let url else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let d = try? JSONEncoder().encode(Stored(summary: summary, turns: turns, updated: Date(), facts: facts)) else { return }
        try? d.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
