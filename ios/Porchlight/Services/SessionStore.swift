import Foundation
import Security

enum SessionStore {
    private static let service = "com.scottcoryn.porchlight"

    static func save(token: String, userId: String, refreshToken: String? = nil) {
        set("access_token", token)
        set("user_id", userId)
        if let refreshToken, !refreshToken.isEmpty {
            set("refresh_token", refreshToken)
        }
    }

    static var accessToken: String? { read("access_token") }
    static var refreshToken: String? { read("refresh_token") }
    static var userId: String? { read("user_id") }

    static func clear() {
        delete("access_token")
        delete("refresh_token")
        delete("user_id")
    }

    private static func set(_ account: String, _ value: String) {
        delete(account)
        let payload = value.data(using: .utf8) ?? Data()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: payload
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    private static func read(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func delete(_ account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
