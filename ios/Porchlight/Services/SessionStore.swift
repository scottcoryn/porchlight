import Foundation
import Security

protocol SessionKeychain: AnyObject {
    func write(account: String, value: String) -> Bool
    func read(account: String) -> String?
    func delete(account: String)
}

final class SystemSessionKeychain: SessionKeychain {
    static let accessibility = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

    private let service: String

    init(service: String = "com.scottcoryn.porchlight") {
        self.service = service
    }

    func write(account: String, value: String) -> Bool {
        let payload = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: payload,
            kSecAttrAccessible as String: Self.accessibility
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        if updateStatus == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = payload
            add[kSecAttrAccessible as String] = Self.accessibility
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            lastStatus = addStatus
            return addStatus == errSecSuccess
        }
        lastStatus = updateStatus
        return false
    }

    private(set) var lastStatus: OSStatus = errSecSuccess

    func read(account: String) -> String? {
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

    func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

struct StoredSession: Equatable {
    var accessToken: String
    var refreshToken: String?
    var userId: String
}

final class SessionStore: @unchecked Sendable {
    static let shared = SessionStore()

    private let keychain: SessionKeychain
    private let lock = NSLock()
    private var overlay: StoredSession?
    private(set) var lastPersistSucceeded = true

    init(keychain: SessionKeychain = SystemSessionKeychain()) {
        self.keychain = keychain
    }

    static func save(token: String, userId: String, refreshToken: String? = nil) -> Bool {
        shared.save(token: token, userId: userId, refreshToken: refreshToken)
    }

    static var accessToken: String? { shared.accessToken }
    static var refreshToken: String? { shared.refreshToken }
    static var userId: String? { shared.userId }
    static var hasSession: Bool { shared.hasSession }

    static func clear() {
        shared.clear()
    }

    var accessToken: String? {
        lock.lock()
        defer { lock.unlock() }
        return overlay?.accessToken ?? keychain.read(account: "access_token")
    }

    var refreshToken: String? {
        lock.lock()
        defer { lock.unlock() }
        return overlay?.refreshToken ?? keychain.read(account: "refresh_token")
    }

    var userId: String? {
        lock.lock()
        defer { lock.unlock() }
        return overlay?.userId ?? keychain.read(account: "user_id")
    }

    var hasSession: Bool {
        let access = accessToken
        let refresh = refreshToken
        return !(access ?? "").isEmpty || !(refresh ?? "").isEmpty
    }

    var currentSession: StoredSession? {
        guard let accessToken, !accessToken.isEmpty, let userId, !userId.isEmpty else { return nil }
        return StoredSession(accessToken: accessToken, refreshToken: refreshToken, userId: userId)
    }

    /// Persist a newly issued session. Memory is updated only after Keychain writes succeed.
    @discardableResult
    func save(token: String, userId: String, refreshToken: String? = nil) -> Bool {
        let session = StoredSession(
            accessToken: token,
            refreshToken: refreshToken?.isEmpty == false ? refreshToken : self.refreshToken,
            userId: userId
        )
        let persisted = persist(session)
        lock.lock()
        lastPersistSucceeded = persisted
        if persisted {
            overlay = session
        }
        lock.unlock()
        return persisted
    }

    /// Keep a rotated session usable in this process even if Keychain persistence failed.
    func remember(_ session: StoredSession) {
        lock.lock()
        overlay = session
        lock.unlock()
    }

    @discardableResult
    func persist(_ session: StoredSession) -> Bool {
        lock.lock()
        let previous = snapshotLocked()
        lock.unlock()

        var wrote = keychain.write(account: "access_token", value: session.accessToken)
        wrote = keychain.write(account: "user_id", value: session.userId) && wrote
        if let refreshToken = session.refreshToken, !refreshToken.isEmpty {
            wrote = keychain.write(account: "refresh_token", value: refreshToken) && wrote
        }

        if !wrote, let previous {
            _ = restore(previous)
        }

        lock.lock()
        lastPersistSucceeded = wrote
        if wrote {
            overlay = session
        }
        lock.unlock()
        return wrote
    }

    func clear() {
        lock.lock()
        overlay = nil
        lastPersistSucceeded = true
        lock.unlock()
        keychain.delete(account: "access_token")
        keychain.delete(account: "refresh_token")
        keychain.delete(account: "user_id")
    }

    private func snapshotLocked() -> StoredSession? {
        guard let access = keychain.read(account: "access_token"), !access.isEmpty,
              let userId = keychain.read(account: "user_id"), !userId.isEmpty else {
            return nil
        }
        return StoredSession(
            accessToken: access,
            refreshToken: keychain.read(account: "refresh_token"),
            userId: userId
        )
    }

    private func restore(_ session: StoredSession) -> Bool {
        var restored = keychain.write(account: "access_token", value: session.accessToken)
        restored = keychain.write(account: "user_id", value: session.userId) && restored
        if let refreshToken = session.refreshToken, !refreshToken.isEmpty {
            restored = keychain.write(account: "refresh_token", value: refreshToken) && restored
        }
        return restored
    }
}

enum SessionLaunchPolicy {
    /// Keychain items can survive uninstall, but an upgrade from an older build also has no install marker.
    /// Never wipe a stored session solely because that marker is absent.
    static func shouldClearStoredSession(installMarkerPresent: Bool) -> Bool {
        _ = installMarkerPresent
        return false
    }
}
