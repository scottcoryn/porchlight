import Foundation

enum APIError: LocalizedError {
    case message(String)
    case emailNotConfirmed(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        case .emailNotConfirmed(let text): return text
        }
    }

    var needsConfirmationResend: Bool {
        if case .emailNotConfirmed = self { return true }
        return false
    }
}

enum SignUpResult {
    case session(AuthSession)
    case confirmationRequired(email: String)
}

struct AuthSession {
    var token: String
    var refreshToken: String?
    var userId: String
}

enum AuthRedirect {
    static let callback = "porchlight://auth/callback"
}

final class APIClient {
    static let shared = APIClient()

    private let transport: HTTPPerforming
    private let coordinator: SessionCoordinator

    init(
        transport: HTTPPerforming = URLSession.shared,
        coordinator: SessionCoordinator = .shared
    ) {
        self.transport = transport
        self.coordinator = coordinator
    }

    func signUp(email: String, password: String, displayName: String) async throws -> SignUpResult {
        let json = try await authJSON(path: "signup", body: [
            "email": email,
            "password": password,
            "data": ["display_name": displayName]
        ], redirect: true)
        if let session = Self.session(from: json) {
            return .session(session)
        }
        if Self.userPayload(from: json) != nil {
            return .confirmationRequired(email: email)
        }
        throw APIError.message("Porchlight could not finish creating that account. Try again.")
    }

    func signIn(email: String, password: String) async throws -> AuthSession {
        let json = try await authJSON(path: "token?grant_type=password", body: [
            "email": email,
            "password": password
        ])
        guard let session = Self.session(from: json) else {
            throw APIError.message("Porchlight could not finish signing in. Try again.")
        }
        return session
    }

    func signInWithApple(idToken: String, nonce: String) async throws -> AuthSession {
        let json = try await authJSON(path: "token?grant_type=id_token", body: [
            "provider": "apple",
            "id_token": idToken,
            "nonce": nonce
        ])
        guard let session = Self.session(from: json) else {
            throw APIError.message("Porchlight could not finish signing in. Try again.")
        }
        return session
    }

    func resendSignupConfirmation(email: String) async throws {
        _ = try await authJSON(path: "resend", body: [
            "type": "signup",
            "email": email
        ], redirect: true)
    }

    func fetchUser(accessToken: String) async throws -> String {
        var request = URLRequest(url: Self.authURL("user"))
        request.httpMethod = "GET"
        request.setValue(AppConfig.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await transport.data(for: request)
            let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                throw AuthErrorMapper.error(from: json, status: http.statusCode)
            }
            guard let userId = json["id"] as? String else {
                throw APIError.message("Porchlight could not read the confirmed account. Sign in to continue.")
            }
            return userId
        } catch let error as APIError {
            throw error
        } catch let error as URLError {
            throw AuthErrorMapper.networkError(error)
        }
    }

    func exchangeAuthCode(_ code: String) async throws -> AuthSession {
        let json = try await authJSON(path: "token?grant_type=pkce", body: [
            "auth_code": code
        ])
        guard let session = Self.session(from: json) else {
            throw APIError.message("Porchlight could not finish signing in. Try again.")
        }
        return session
    }

    func invoke(_ name: String, body: [String: Any] = [:]) async throws -> [String: Any] {
        var request = URLRequest(url: Self.supabaseURL("functions/v1/\(name)"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(AppConfig.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        do {
            let (data, response) = try await authorizedData(for: request)
            let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                throw APIError.message(json["error"] as? String ?? "Request failed")
            }
            return json
        } catch let error as SessionRenewalError {
            throw error
        } catch let error as APIError {
            throw error
        } catch let error as URLError {
            throw AuthErrorMapper.networkError(error)
        }
    }

    func restGet(_ path: String) async throws -> Any {
        var request = URLRequest(url: Self.supabaseURL("rest/v1/\(path)"))
        request.setValue(AppConfig.supabaseAnonKey, forHTTPHeaderField: "apikey")
        do {
            let (data, response) = try await authorizedData(for: request)
            let json = try JSONSerialization.jsonObject(with: data)
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                let message = (json as? [String: Any])?["message"] as? String
                    ?? (json as? [String: Any])?["error"] as? String
                    ?? "Could not load family data"
                throw APIError.message(message)
            }
            return json
        } catch let error as SessionRenewalError {
            throw error
        } catch let error as APIError {
            throw error
        } catch let error as URLError {
            throw AuthErrorMapper.networkError(error)
        }
    }

    func restRpc(_ name: String, body: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: Self.supabaseURL("rest/v1/rpc/\(name)"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(AppConfig.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await authorizedData(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw APIError.message(Self.restErrorMessage(from: data, fallback: "Could not save wake-up phone"))
        }
        return json
    }

    func restPatch(_ path: String, body: [String: Any]) async throws {
        var request = URLRequest(url: Self.supabaseURL("rest/v1/\(path)"))
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(AppConfig.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await authorizedData(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw APIError.message(Self.restErrorMessage(from: data, fallback: "Could not save curfew changes"))
        }
    }

    func restDelete(_ path: String) async throws {
        var request = URLRequest(url: Self.supabaseURL("rest/v1/\(path)"))
        request.httpMethod = "DELETE"
        request.setValue(AppConfig.supabaseAnonKey, forHTTPHeaderField: "apikey")
        let (data, response) = try await authorizedData(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw APIError.message(Self.restErrorMessage(from: data, fallback: "Could not clear tonight's override"))
        }
    }

    func restUpsert(_ path: String, body: [String: Any]) async throws {
        var request = URLRequest(url: Self.supabaseURL("rest/v1/\(path)"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(AppConfig.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("resolution=merge-duplicates,return=minimal", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await authorizedData(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw APIError.message(Self.restErrorMessage(from: data, fallback: "Could not save tonight's override"))
        }
    }

    func authorizedData(for request: URLRequest) async throws -> (Data, URLResponse) {
        var authorized = request
        let token = try await coordinator.ensureValidAccessToken()
        authorized.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let first = try await perform(authorized)
        let status = (first.1 as? HTTPURLResponse)?.statusCode ?? 0
        guard SessionCoordinator.isExpiredAccessFailure(status: status, data: first.0) else {
            return first
        }
        let refreshed = try await coordinator.refresh()
        var retry = request
        retry.setValue("Bearer \(refreshed.token)", forHTTPHeaderField: "Authorization")
        return try await perform(retry)
    }

    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await transport.data(for: request)
        } catch let error as URLError {
            throw AuthErrorMapper.networkError(error)
        }
    }

    private static func restErrorMessage(from data: Data, fallback: String) -> String {
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        return (json["message"] as? String) ?? (json["error"] as? String) ?? fallback
    }

    static func supabaseURL(_ pathAndQuery: String) -> URL {
        let base = AppConfig.supabaseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return URL(string: "\(base)/\(pathAndQuery)") ?? AppConfig.supabaseURL
    }

    private func authJSON(path: String, body: [String: Any], redirect: Bool = false) async throws -> [String: Any] {
        var request = URLRequest(url: Self.authURL(path, redirect: redirect))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(AppConfig.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        do {
            let (data, response) = try await transport.data(for: request)
            let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                throw AuthErrorMapper.error(from: json, status: http.statusCode)
            }
            return json
        } catch let error as APIError {
            throw error
        } catch let error as URLError {
            throw AuthErrorMapper.networkError(error)
        }
    }

    static func authURL(_ path: String, redirect: Bool = false) -> URL {
        let base = AppConfig.supabaseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var urlString = "\(base)/auth/v1/\(path)"
        if redirect {
            var allowed = CharacterSet.urlQueryAllowed
            allowed.remove(charactersIn: ":/")
            let encoded = AuthRedirect.callback.addingPercentEncoding(withAllowedCharacters: allowed) ?? "porchlight%3A%2F%2Fauth%2Fcallback"
            urlString += path.contains("?") ? "&redirect_to=\(encoded)" : "?redirect_to=\(encoded)"
        }
        return URL(string: urlString) ?? AppConfig.supabaseURL
    }

    private static func session(from json: [String: Any]) -> AuthSession? {
        guard let token = json["access_token"] as? String, !token.isEmpty else { return nil }
        let user = userPayload(from: json)
        guard let userId = user?["id"] as? String else { return nil }
        return AuthSession(
            token: token,
            refreshToken: json["refresh_token"] as? String,
            userId: userId
        )
    }

    private static func userPayload(from json: [String: Any]) -> [String: Any]? {
        if let user = json["user"] as? [String: Any] { return user }
        if json["id"] as? String != nil, json["email"] != nil || json["confirmation_sent_at"] != nil {
            return json
        }
        return nil
    }
}

enum AuthErrorMapper {
    static func error(from json: [String: Any], status: Int) -> APIError {
        let code = (string(json["error_code"]) ?? string(json["code"]) ?? string(json["error"]))?.lowercased()
        let raw = firstMessage(in: json)
        let lowered = [code, raw].compactMap { $0?.lowercased() }.joined(separator: " ")

        if status == 429
            || code == "over_email_send_rate_limit"
            || code == "over_request_rate_limit"
            || lowered.contains("rate limit") {
            return .message("Too many attempts. Wait a minute and try again.")
        }
        if code == "email_not_confirmed" || lowered.contains("email not confirmed") {
            return .emailNotConfirmed("Your email isn't confirmed yet. Check your inbox for the confirmation link, or tap Resend below.")
        }
        if code == "invalid_credentials"
            || code == "invalid_grant"
            || lowered.contains("invalid login credentials")
            || lowered.contains("invalid_grant") {
            return .message("Incorrect email or password. Double-check your credentials and try again.")
        }
        if code == "user_already_exists"
            || code == "email_exists"
            || lowered.contains("already registered")
            || lowered.contains("already exists") {
            return .message("An account with that email already exists. Switch to Sign in instead.")
        }
        if let raw, !raw.isEmpty {
            return .message(humanize(raw))
        }
        return .message("Porchlight could not complete that sign-in. Try again.")
    }

    static func networkError(_ error: URLError) -> APIError {
        switch error.code {
        case .notConnectedToInternet, .timedOut, .cannotConnectToHost, .networkConnectionLost, .cannotFindHost, .dnsLookupFailed:
            return .message("Couldn't reach Porchlight right now. Check your internet connection and try again.")
        default:
            return .message("Couldn't reach Porchlight right now. Check your internet connection and try again.")
        }
    }

    static func friendlyCallbackError(_ raw: String) -> String {
        let decoded = raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? raw
        let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmed.lowercased()
        if lowered.contains("expired") {
            return "That confirmation link has expired. Request a new one from Sign in."
        }
        if trimmed.isEmpty {
            return "That confirmation link could not be used. Request a new one and try again."
        }
        return trimmed
    }

    static func humanize(_ raw: String) -> String {
        let trimmed = raw
            .replacingOccurrences(of: "+", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let decoded = trimmed.removingPercentEncoding ?? trimmed
        let collapsed = decoded.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        guard !collapsed.isEmpty else { return collapsed }
        if collapsed.contains("_"), !collapsed.contains(" ") {
            let words = collapsed.replacingOccurrences(of: "_", with: " ")
            return words.prefix(1).uppercased() + words.dropFirst()
        }
        return collapsed.prefix(1).uppercased() + collapsed.dropFirst()
    }

    private static func firstMessage(in json: [String: Any]) -> String? {
        for key in ["error_description", "msg", "message"] {
            if let value = string(json[key]), !value.isEmpty {
                return value.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if let value = string(json["error"]), value.contains(" ") {
            return value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    private static func string(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let number = value as? Int { return String(number) }
        return nil
    }
}
