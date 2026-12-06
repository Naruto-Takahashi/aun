import Foundation
import Security

/// 秘密（API のトークンなど）の保管。macOS のキーチェーンに入れる（ファイルや Git には置かない）。
public enum SecretStore {
    public static let service = "dev.aun.app"

    public static func set(_ value: String, account: String) -> Bool {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        // どのアプリにも、確認なしで読ませる（アプリを入れ直すたびに、確認が出るのを避ける。値は、キーチェーンの中で暗号化されたまま）
        var access: SecAccess?
        if SecAccessCreate("aun" as CFString, nil, &access) == errSecSuccess, let access { add[kSecAttrAccess as String] = access }
        if SecItemAdd(add as CFDictionary, nil) == errSecSuccess { return true }
        add[kSecAttrAccess as String] = nil          // 失敗しても、値は失わない
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    public static func get(account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        guard let v = String(data: d, encoding: .utf8) else { return nil }
        // 前の作りで入れたものは、確認が毎回出る。読めたこの機会に、確認なしで読める形に入れ直す（1 度だけ）
        let flag = "secretOpen.\(account)"
        if !UserDefaults.standard.bool(forKey: flag), set(v, account: account) { UserDefaults.standard.set(true, forKey: flag) }
        return v
    }

    public static func remove(account: String) {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account] as CFDictionary)
    }
}
