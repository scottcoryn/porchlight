import Foundation

enum APIError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

final class APIClient {
    static let shared = APIClient()

    func signUp(email: String, password: String, displayName: String) async throws -> (token: String, userId: String) {
        try await auth(path: "signup", body: [
            "email": email,
            "password": password,
            "data": ["display_name": displayName]
        ])
    }

    func signIn(email: String, password: String) async throws -> (token: String, userId: String) {
        try await auth(path: "token?grant_type=password", body: [
            "email": email,
            "password": password
        ])
    }

    func signInWithApple(idToken: String, nonce: String) async throws -> (token: String, userId: String) {
        try await auth(path: "token?grant_type=id_token", body: [
            "provider": "apple",
            "id_token": idToken,
            "nonce": nonce
        ])
    }

    func invoke(_ name: String, body: [String: Any] = [:]) async throws -> [String: Any] {
        var request = URLRequest(url: AppConfig.supabaseURL.appending(path: "functions/v1/\(name)"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(AppConfig.supabaseAnonKey, forHTTPHeaderField: "apikey")
        if let token = SessionStore.accessToken {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw APIError.message(json["error"] as? String ?? "Request failed")
        }
        return json
    }

    func restGet(_ path: String) async throws -> Any {
        var request = URLRequest(url: AppConfig.supabaseURL.appending(path: "rest/v1/\(path)"))
        request.setValue(AppConfig.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(SessionStore.accessToken ?? AppConfig.supabaseAnonKey)", forHTTPHeaderField: "Authorization")
        let (data, _) = try await URLSession.shared.data(for: request)
        return try JSONSerialization.jsonObject(with: data)
    }

    func restPatch(_ path: String, body: [String: Any]) async throws {
        var request = URLRequest(url: AppConfig.supabaseURL.appending(path: "rest/v1/\(path)"))
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(AppConfig.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(SessionStore.accessToken ?? AppConfig.supabaseAnonKey)", forHTTPHeaderField: "Authorization")
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (_, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw APIError.message("Could not save curfew changes")
        }
    }

    func restDelete(_ path: String) async throws {
        var request = URLRequest(url: AppConfig.supabaseURL.appending(path: "rest/v1/\(path)"))
        request.httpMethod = "DELETE"
        request.setValue(AppConfig.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(SessionStore.accessToken ?? AppConfig.supabaseAnonKey)", forHTTPHeaderField: "Authorization")
        let (_, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw APIError.message("Could not clear tonight's override")
        }
    }

    func restUpsert(_ path: String, body: [String: Any]) async throws {
        var request = URLRequest(url: AppConfig.supabaseURL.appending(path: "rest/v1/\(path)"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(AppConfig.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(SessionStore.accessToken ?? AppConfig.supabaseAnonKey)", forHTTPHeaderField: "Authorization")
        request.setValue("resolution=merge-duplicates,return=minimal", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (_, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw APIError.message("Could not save tonight's override")
        }
    }

    private func auth(path: String, body: [String: Any]) async throws -> (token: String, userId: String) {
        var request = URLRequest(url: AppConfig.supabaseURL.appending(path: "auth/v1/\(path)"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(AppConfig.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw APIError.message((json["error_description"] as? String) ?? (json["msg"] as? String) ?? "Auth failed")
        }
        guard
            let token = json["access_token"] as? String,
            let user = json["user"] as? [String: Any],
            let userId = user["id"] as? String
        else {
            throw APIError.message("Unexpected auth response")
        }
        return (token, userId)
    }
}
