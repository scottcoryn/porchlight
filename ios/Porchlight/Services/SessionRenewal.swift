import Foundation

enum SessionRenewalError: LocalizedError, Equatable {
    case missingSession
    case invalidSession
    case unexpectedResponse
    case superseded
    case transient(String)
    case persistenceFailed
    case missingAccessToken

    var errorDescription: String? {
        switch self {
        case .missingSession, .invalidSession:
            return "Your session expired. Sign in again."
        case .unexpectedResponse:
            return "Porchlight could not renew your session. Try again."
        case .superseded:
            return "Sign in to continue."
        case .transient(let message):
            return message
        case .persistenceFailed:
            return "Porchlight refreshed your session but could not save it securely. Try again."
        case .missingAccessToken:
            return "Sign in to continue."
        }
    }

    var isConfirmedInvalidSession: Bool {
        switch self {
        case .missingSession, .invalidSession:
            return true
        default:
            return false
        }
    }
}

enum AccessTokenExpiry {
    static let refreshLeeway: TimeInterval = 60

    static func expirationDate(from token: String) -> Date? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return nil }
        var payload = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = payload.count % 4
        if remainder > 0 {
            payload.append(String(repeating: "=", count: 4 - remainder))
        }
        guard let data = Data(base64Encoded: payload),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let exp = json["exp"] as? TimeInterval {
            return Date(timeIntervalSince1970: exp)
        }
        if let exp = json["exp"] as? Int {
            return Date(timeIntervalSince1970: TimeInterval(exp))
        }
        if let exp = json["exp"] as? Double {
            return Date(timeIntervalSince1970: exp)
        }
        return nil
    }

    static func needsRefresh(_ token: String?, now: Date, leeway: TimeInterval = refreshLeeway) -> Bool {
        guard let token, !token.isEmpty else { return true }
        guard let expiration = expirationDate(from: token) else { return false }
        return expiration.timeIntervalSince(now) <= leeway
    }
}

protocol HTTPPerforming: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

extension URLSession: HTTPPerforming {}

actor SessionCoordinator {
    static let shared = SessionCoordinator()

    private let store: SessionStore
    private let transport: HTTPPerforming
    private let now: @Sendable () -> Date
    private var inFlight: Task<AuthSession, Error>?

    init(
        store: SessionStore = .shared,
        transport: HTTPPerforming = URLSession.shared,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.transport = transport
        self.now = now
    }

    func ensureValidAccessToken() async throws -> String {
        if let token = store.accessToken, !AccessTokenExpiry.needsRefresh(token, now: now()) {
            return token
        }
        if store.refreshToken == nil || store.refreshToken?.isEmpty == true {
            if store.accessToken == nil || store.accessToken?.isEmpty == true {
                throw SessionRenewalError.missingSession
            }
            throw SessionRenewalError.invalidSession
        }
        return try await refresh().token
    }

    func refresh() async throws -> AuthSession {
        if let inFlight {
            return try await inFlight.value
        }
        let task = Task { try await self.performRefresh() }
        inFlight = task
        defer { inFlight = nil }
        return try await task.value
    }

    private func performRefresh() async throws -> AuthSession {
        let startedGeneration = store.currentGeneration
        guard let refreshToken = store.refreshToken, !refreshToken.isEmpty else {
            throw SessionRenewalError.invalidSession
        }

        var request = URLRequest(url: APIClient.authURL("token?grant_type=refresh_token"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(AppConfig.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["refresh_token": refreshToken])

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport.data(for: request)
        } catch let error as URLError {
            throw SessionRenewalError.transient(AuthErrorMapper.networkError(error).localizedDescription)
        } catch {
            throw SessionRenewalError.transient("Couldn't reach Porchlight right now. Check your internet connection and try again.")
        }

        try throwIfSuperseded(startedGeneration)

        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 408 || status == 429 || status >= 500 {
            throw SessionRenewalError.transient("Couldn't reach Porchlight right now. Check your internet connection and try again.")
        }
        if status >= 400 {
            if Self.isConfirmedInvalidRefresh(json: json, status: status) {
                throw SessionRenewalError.invalidSession
            }
            throw SessionRenewalError.transient(
                AuthErrorMapper.error(from: json, status: status).localizedDescription
            )
        }

        guard let access = json["access_token"] as? String, !access.isEmpty else {
            throw SessionRenewalError.unexpectedResponse
        }
        let userId = (json["user"] as? [String: Any])?["id"] as? String ?? store.userId
        guard let userId, !userId.isEmpty else {
            throw SessionRenewalError.unexpectedResponse
        }
        let rotatedRefresh = (json["refresh_token"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? refreshToken
        let session = AuthSession(token: access, refreshToken: rotatedRefresh, userId: userId)
        let stored = StoredSession(accessToken: access, refreshToken: rotatedRefresh, userId: userId)
        try throwIfSuperseded(startedGeneration)
        guard store.remember(stored, ifGeneration: startedGeneration) else {
            throw SessionRenewalError.superseded
        }
        _ = store.persist(stored, ifGeneration: startedGeneration)
        try throwIfSuperseded(startedGeneration)
        return session
    }

    private func throwIfSuperseded(_ startedGeneration: UInt64) throws {
        if store.currentGeneration != startedGeneration {
            throw SessionRenewalError.superseded
        }
    }

    static func isConfirmedInvalidRefresh(json: [String: Any], status: Int) -> Bool {
        let code = [
            json["error_code"] as? String,
            json["code"] as? String,
            json["error"] as? String
        ]
        .compactMap { $0?.lowercased() }
        .joined(separator: " ")
        let message = [
            json["error_description"] as? String,
            json["msg"] as? String,
            json["message"] as? String,
            json["error"] as? String
        ]
        .compactMap { $0?.lowercased() }
        .joined(separator: " ")
        let haystack = "\(code) \(message)"
        if haystack.contains("invalid_grant")
            || haystack.contains("refresh_token_not_found")
            || haystack.contains("invalid refresh token")
            || haystack.contains("refresh token not found")
            || haystack.contains("already used")
            || haystack.contains("session_not_found")
            || haystack.contains("session not found") {
            return true
        }
        return status == 400 || status == 401 || status == 403
    }

    static func isExpiredAccessFailure(status: Int, data: Data) -> Bool {
        guard status == 401 else { return false }
        let text = String(data: data, encoding: .utf8)?.lowercased() ?? ""
        if text.isEmpty { return true }
        return text.contains("jwt")
            || text.contains("expired")
            || text.contains("invalid claim")
            || text.contains("not authenticated")
            || text.contains("unauthorized")
    }
}
