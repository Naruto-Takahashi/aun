import CryptoKit
import Foundation

/// SwitchBot の公開 API（v1.1）。トークンとシークレットで署名して、クラウド経由で機器を操作する。
/// 外へ出るのは、操作の命令と、機器の一覧・状態の問い合わせだけ。
public struct SwitchBotClient: Sendable {
    public struct Device: Sendable, Equatable {
        public let id: String, name: String, type: String
        /// 赤外線リモコン（エアコン・照明など）か。
        public let infrared: Bool
    }
    public enum Failure: Error, LocalizedError {
        case noCredentials, http(Int), api(Int, String), badResponse
        public var errorDescription: String? {
            switch self {
            case .noCredentials: "SwitchBot のトークンとシークレットが、まだありません"
            case .http(let c): "SwitchBot が \(c) を返しました"
            case .api(let c, let m): "SwitchBot がエラー（\(c) \(m)）を返しました"
            case .badResponse: "SwitchBot の返事を読めませんでした"
            }
        }
    }
    public static let tokenAccount = "switchbot-token", secretAccount = "switchbot-secret"
    static let base = URL(string: "https://api.switch-bot.com/v1.1")!

    private let token: String, secret: String
    public init(token: String, secret: String) { self.token = token; self.secret = secret }
    /// キーチェーンから作る。なければ nil。
    public static func fromKeychain() -> SwitchBotClient? {
        guard let t = SecretStore.get(account: tokenAccount), let s = SecretStore.get(account: secretAccount) else { return nil }
        return SwitchBotClient(token: t, secret: s)
    }
    public static var hasCredentials: Bool { SecretStore.get(account: tokenAccount) != nil && SecretStore.get(account: secretAccount) != nil }

    /// 署名: base64(HMAC-SHA256(キー: シークレット, 内容: トークン + 時刻(ms) + nonce))
    static func sign(token: String, secret: String, t: String, nonce: String) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data((token + t + nonce).utf8), using: SymmetricKey(data: Data(secret.utf8)))
        return Data(mac).base64EncodedString()
    }

    private func request(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> [String: Any] {
        let t = String(Int(Date().timeIntervalSince1970 * 1000)), nonce = UUID().uuidString
        var req = URLRequest(url: Self.base.appendingPathComponent(path), timeoutInterval: 10)
        req.httpMethod = method
        req.setValue(token, forHTTPHeaderField: "Authorization")
        req.setValue(Self.sign(token: token, secret: secret, t: t, nonce: nonce), forHTTPHeaderField: "sign")
        req.setValue(t, forHTTPHeaderField: "t"); req.setValue(nonce, forHTTPHeaderField: "nonce")
        if let body { req.setValue("application/json; charset=utf8", forHTTPHeaderField: "Content-Type"); req.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let h = resp as? HTTPURLResponse, h.statusCode != 200 { throw Failure.http(h.statusCode) }
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.badResponse }
        let code = j["statusCode"] as? Int ?? -1
        guard code == 100 else { throw Failure.api(code, j["message"] as? String ?? "") }
        return j
    }

    /// 機器の一覧（ハブなど本体と、赤外線リモコン）。
    public func devices() async throws -> [Device] {
        let b = try await request("GET", "devices")["body"] as? [String: Any] ?? [:]
        func name(_ s: String?) -> String { (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let real = (b["deviceList"] as? [[String: Any]] ?? []).compactMap { d -> Device? in
            guard let id = d["deviceId"] as? String else { return nil }
            return Device(id: id, name: name(d["deviceName"] as? String), type: d["deviceType"] as? String ?? "", infrared: false)
        }
        let ir = (b["infraredRemoteList"] as? [[String: Any]] ?? []).compactMap { d -> Device? in
            guard let id = d["deviceId"] as? String else { return nil }
            return Device(id: id, name: name(d["deviceName"] as? String), type: d["remoteType"] as? String ?? "", infrared: true)
        }
        return real + ir
    }

    /// 命令を送る（turnOn / turnOff など）。
    public func command(_ cmd: String, to id: String, parameter: String = "default") async throws {
        _ = try await request("POST", "devices/\(id)/commands", body: ["command": cmd, "parameter": parameter, "commandType": "command"])
    }
}
