import Security
import XCTest
@testable import Porchlight

final class SessionRenewalTests: XCTestCase {
    private let userId = "11111111-1111-1111-1111-111111111111"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testExpiredAccessTokenRefreshesBeforeAuthenticatedRequest() async throws {
        let env = makeEnvironment(
            accessToken: jwt(exp: now.addingTimeInterval(-30)),
            refreshToken: "refresh-old"
        )
        env.transport.refreshResult = .success(refreshPayload(access: jwt(exp: now.addingTimeInterval(3600)), refresh: "refresh-new"))
        env.transport.restResult = .success((200, [["id": "family"]]))

        let payload = try await env.client.restGet("family_members?select=*") as? [[String: Any]]
        XCTAssertEqual(payload?.count, 1)
        XCTAssertEqual(env.transport.refreshCount, 1)
        XCTAssertEqual(env.store.accessToken, jwt(exp: now.addingTimeInterval(3600)))
        XCTAssertEqual(env.store.refreshToken, "refresh-new")
        XCTAssertEqual(env.transport.restAuthorizationHeaders, ["Bearer \(jwt(exp: now.addingTimeInterval(3600)))"])
        XCTAssertFalse(env.transport.authorizationHeaders.contains("Bearer \(AppConfig.supabaseAnonKey)"))
    }

    func testValidAccessTokenIsReusedWithoutRefresh() async throws {
        let token = jwt(exp: now.addingTimeInterval(3600))
        let env = makeEnvironment(accessToken: token, refreshToken: "refresh-old")
        env.transport.restResult = .success((200, [["ok": true]]))

        _ = try await env.client.restGet("families?select=*")
        XCTAssertEqual(env.transport.refreshCount, 0)
        XCTAssertEqual(env.transport.restAuthorizationHeaders, ["Bearer \(token)"])
    }

    func testUnauthorizedResponseRefreshesOnceAndRetries() async throws {
        let current = jwt(exp: now.addingTimeInterval(3600))
        let rotated = jwt(exp: now.addingTimeInterval(7200))
        let env = makeEnvironment(accessToken: current, refreshToken: "refresh-old")
        env.transport.refreshResult = .success(refreshPayload(access: rotated, refresh: "refresh-new"))
        env.transport.restQueue = [
            .success((401, ["message": "JWT expired"])),
            .success((200, [["id": "ok"]]))
        ]

        let payload = try await env.client.restGet("families?select=*") as? [[String: Any]]
        XCTAssertEqual(payload?.first?["id"] as? String, "ok")
        XCTAssertEqual(env.transport.refreshCount, 1)
        XCTAssertEqual(env.transport.restCount, 2)
        XCTAssertEqual(env.transport.restAuthorizationHeaders, ["Bearer \(current)", "Bearer \(rotated)"])
    }

    func testUnauthorizedRetryIsBoundedToASingleRefresh() async throws {
        let current = jwt(exp: now.addingTimeInterval(3600))
        let rotated = jwt(exp: now.addingTimeInterval(7200))
        let env = makeEnvironment(accessToken: current, refreshToken: "refresh-old")
        env.transport.refreshResult = .success(refreshPayload(access: rotated, refresh: "refresh-new"))
        env.transport.restResult = .success((401, ["message": "JWT expired"]))

        do {
            _ = try await env.client.restGet("families?select=*")
            XCTFail("Expected the second unauthorized response to surface")
        } catch {
            XCTAssertEqual(env.transport.refreshCount, 1)
            XCTAssertEqual(env.transport.restCount, 2)
        }
    }

    func testConcurrentCallersShareOneRefreshAndPersistRotation() async throws {
        let env = makeEnvironment(
            accessToken: jwt(exp: now.addingTimeInterval(-10)),
            refreshToken: "refresh-old"
        )
        let rotated = jwt(exp: now.addingTimeInterval(3600))
        env.transport.refreshDelayNanoseconds = 80_000_000
        env.transport.refreshResult = .success(refreshPayload(access: rotated, refresh: "refresh-rotated"))
        env.transport.restResult = .success((200, [["id": "family"]]))

        async let first = env.client.restGet("family_members?select=*")
        async let second = env.client.restGet("families?select=*")
        async let third = env.coordinator.ensureValidAccessToken()
        _ = try await (first, second, third)

        XCTAssertEqual(env.transport.refreshCount, 1)
        XCTAssertEqual(env.store.accessToken, rotated)
        XCTAssertEqual(env.store.refreshToken, "refresh-rotated")
        XCTAssertTrue(env.store.lastPersistSucceeded)
        XCTAssertEqual(Set(env.transport.restAuthorizationHeaders), ["Bearer \(rotated)"])
    }

    func testRevokedRefreshTokenReturnsInvalidSessionWithoutRetryLoop() async throws {
        let env = makeEnvironment(
            accessToken: jwt(exp: now.addingTimeInterval(-10)),
            refreshToken: "refresh-revoked"
        )
        env.transport.refreshResult = .success((400, [
            "error": "invalid_grant",
            "error_description": "Invalid Refresh Token: Refresh Token Not Found"
        ]))

        do {
            _ = try await env.client.restGet("family_members?select=*")
            XCTFail("Expected a confirmed invalid session")
        } catch let error as SessionRenewalError {
            XCTAssertEqual(error, .invalidSession)
        }
        XCTAssertEqual(env.transport.refreshCount, 1)
        XCTAssertEqual(env.transport.restCount, 0)
        XCTAssertEqual(env.store.refreshToken, "refresh-revoked")
    }

    func testTransientRefreshFailurePreservesStoredSession() async throws {
        let expired = jwt(exp: now.addingTimeInterval(-10))
        let env = makeEnvironment(accessToken: expired, refreshToken: "refresh-old")
        env.transport.refreshResult = .failure(URLError(.notConnectedToInternet))

        do {
            _ = try await env.coordinator.ensureValidAccessToken()
            XCTFail("Expected a transient refresh failure")
        } catch let error as SessionRenewalError {
            guard case .transient = error else {
                return XCTFail("Expected transient error, got \(error)")
            }
        }
        XCTAssertEqual(env.store.accessToken, expired)
        XCTAssertEqual(env.store.refreshToken, "refresh-old")
        XCTAssertEqual(env.store.userId, userId)
        XCTAssertTrue(env.store.hasSession)
    }

    func testUpgradeKeepsStoredSessionWhenInstallMarkerIsAbsent() {
        let defaults = UserDefaults(suiteName: "porchlight.session.upgrade.tests")!
        defaults.removePersistentDomain(forName: "porchlight.session.upgrade.tests")
        XCTAssertFalse(defaults.bool(forKey: "porchlight.installMarker"))
        XCTAssertFalse(SessionLaunchPolicy.shouldClearStoredSession(installMarkerPresent: false))
        XCTAssertFalse(SessionLaunchPolicy.shouldClearStoredSession(installMarkerPresent: true))

        let keychain = MemorySessionKeychain()
        let store = SessionStore(keychain: keychain)
        let token = jwt(exp: now.addingTimeInterval(3600))
        XCTAssertTrue(store.save(token: token, userId: userId, refreshToken: "refresh-upgrade"))
        XCTAssertEqual(store.accessToken, token)
        XCTAssertEqual(store.refreshToken, "refresh-upgrade")
        XCTAssertTrue(store.hasSession)
    }

    func testFailedSignInPersistenceDoesNotKeepUnsavedSession() {
        let keychain = MemorySessionKeychain()
        keychain.failWrites = true
        let store = SessionStore(keychain: keychain)
        XCTAssertFalse(store.save(token: "access", userId: userId, refreshToken: "refresh"))
        XCTAssertNil(store.accessToken)
        XCTAssertNil(store.refreshToken)
        XCTAssertFalse(store.hasSession)
        XCTAssertFalse(store.lastPersistSucceeded)
    }

    func testFailedRefreshPersistenceKeepsRotatedTokensInMemoryAndPreviousKeychainSession() async throws {
        let keychain = MemorySessionKeychain()
        let store = SessionStore(keychain: keychain)
        let original = jwt(exp: now.addingTimeInterval(-5))
        XCTAssertTrue(store.save(token: original, userId: userId, refreshToken: "refresh-old"))
        keychain.failWrites = true

        let transport = StubAuthTransport()
        let rotated = jwt(exp: now.addingTimeInterval(3600))
        transport.refreshResult = .success(refreshPayload(access: rotated, refresh: "refresh-new"))
        let coordinator = SessionCoordinator(store: store, transport: transport, now: { self.now })

        let session = try await coordinator.refresh()
        XCTAssertEqual(session.token, rotated)
        XCTAssertEqual(store.accessToken, rotated)
        XCTAssertEqual(store.refreshToken, "refresh-new")
        XCTAssertFalse(store.lastPersistSucceeded)
        XCTAssertEqual(keychain.read(account: "access_token"), original)
        XCTAssertEqual(keychain.read(account: "refresh_token"), "refresh-old")
    }

    func testAuthenticatedRequestDoesNotSendAnonKeyWhenUserTokenIsMissing() async {
        let env = makeEnvironment(accessToken: nil, refreshToken: nil)
        do {
            _ = try await env.client.restGet("family_members?select=*")
            XCTFail("Expected a missing session error")
        } catch let error as SessionRenewalError {
            XCTAssertEqual(error, .missingSession)
        } catch {
            XCTFail("Unexpected error \(error)")
        }
        XCTAssertTrue(env.transport.requests.isEmpty)
        XCTAssertFalse(env.transport.authorizationHeaders.contains("Bearer \(AppConfig.supabaseAnonKey)"))
    }

    func testPausedRefreshDoesNotRestoreSessionAfterSignOut() async throws {
        let env = makeEnvironment(
            accessToken: jwt(exp: now.addingTimeInterval(-10)),
            refreshToken: "refresh-old"
        )
        let gate = RefreshGate()
        env.transport.refreshGate = gate
        env.transport.refreshResult = .success(
            refreshPayload(access: jwt(exp: now.addingTimeInterval(3600)), refresh: "refresh-new")
        )

        let refreshTask = Task { try await env.coordinator.refresh() }
        await gate.waitUntilEntered()
        env.store.clear()
        gate.release()

        do {
            _ = try await refreshTask.value
            XCTFail("Expected the stale refresh to be discarded after sign-out")
        } catch let error as SessionRenewalError {
            XCTAssertEqual(error, .superseded)
        }
        XCTAssertFalse(env.store.hasSession)
        XCTAssertNil(env.store.accessToken)
        XCTAssertNil(env.store.refreshToken)
        XCTAssertNil(env.store.userId)
        XCTAssertEqual(env.transport.refreshCount, 1)
    }

    func testPausedRefreshDoesNotOverwriteSubsequentSignIn() async throws {
        let env = makeEnvironment(
            accessToken: jwt(exp: now.addingTimeInterval(-10)),
            refreshToken: "refresh-old"
        )
        let gate = RefreshGate()
        env.transport.refreshGate = gate
        let staleAccess = jwt(exp: now.addingTimeInterval(3600))
        env.transport.refreshResult = .success(refreshPayload(access: staleAccess, refresh: "refresh-stale"))

        let refreshTask = Task { try await env.coordinator.refresh() }
        await gate.waitUntilEntered()
        env.store.clear()
        let signedInAccess = jwt(exp: now.addingTimeInterval(7200))
        XCTAssertTrue(env.store.save(token: signedInAccess, userId: userId, refreshToken: "refresh-signed-in"))
        gate.release()

        do {
            _ = try await refreshTask.value
            XCTFail("Expected the stale refresh to be discarded after a later sign-in")
        } catch let error as SessionRenewalError {
            XCTAssertEqual(error, .superseded)
        }
        XCTAssertEqual(env.store.accessToken, signedInAccess)
        XCTAssertEqual(env.store.refreshToken, "refresh-signed-in")
        XCTAssertEqual(env.store.userId, userId)
        XCTAssertNotEqual(env.store.accessToken, staleAccess)
    }

    func testSuccessfulRefreshMissingAccessTokenIsUnexpectedAndPreservesSession() async throws {
        let expired = jwt(exp: now.addingTimeInterval(-10))
        let env = makeEnvironment(accessToken: expired, refreshToken: "refresh-old")
        env.transport.refreshResult = .success((200, [
            "token_type": "bearer",
            "refresh_token": "refresh-new"
        ]))

        do {
            _ = try await env.coordinator.refresh()
            XCTFail("Expected a malformed refresh response to fail")
        } catch let error as SessionRenewalError {
            XCTAssertEqual(error, .unexpectedResponse)
            XCTAssertFalse(error.isConfirmedInvalidSession)
        }
        XCTAssertEqual(env.store.accessToken, expired)
        XCTAssertEqual(env.store.refreshToken, "refresh-old")
        XCTAssertEqual(env.store.userId, userId)
        XCTAssertTrue(env.store.hasSession)
    }

    func testSystemKeychainRoundTripUsesAfterFirstUnlockAccessibility() {
        let service = "com.scottcoryn.porchlight.tests.\(UUID().uuidString)"
        let keychain = SystemSessionKeychain(service: service)
        XCTAssertTrue(keychain.write(account: "access_token", value: "token-1"), "Keychain write failed with status \(keychain.lastStatus)")
        XCTAssertEqual(keychain.read(account: "access_token"), "token-1")
        XCTAssertTrue(keychain.write(account: "access_token", value: "token-2"), "Keychain update failed with status \(keychain.lastStatus)")
        XCTAssertEqual(keychain.read(account: "access_token"), "token-2")
        keychain.delete(account: "access_token")
        XCTAssertNil(keychain.read(account: "access_token"))
        XCTAssertEqual(SystemSessionKeychain.accessibility, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
    }

    private func makeEnvironment(accessToken: String?, refreshToken: String?) -> TestEnvironment {
        let keychain = MemorySessionKeychain()
        let store = SessionStore(keychain: keychain)
        if let accessToken {
            XCTAssertTrue(store.save(token: accessToken, userId: userId, refreshToken: refreshToken))
        }
        let transport = StubAuthTransport()
        let coordinator = SessionCoordinator(store: store, transport: transport, now: { self.now })
        let client = APIClient(transport: transport, coordinator: coordinator)
        return TestEnvironment(store: store, transport: transport, coordinator: coordinator, client: client)
    }

    private func jwt(exp: Date) -> String {
        let header = base64URL(#"{"alg":"none","typ":"JWT"}"#)
        let payload = base64URL(#"{"sub":"\#(userId)","exp":\#(Int(exp.timeIntervalSince1970))}"#)
        return "\(header).\(payload).sig"
    }

    private func refreshPayload(access: String, refresh: String) -> (Int, Any) {
        (200, [
            "access_token": access,
            "refresh_token": refresh,
            "user": ["id": userId]
        ])
    }

    private func base64URL(_ raw: String) -> String {
        Data(raw.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

private struct TestEnvironment {
    let store: SessionStore
    let transport: StubAuthTransport
    let coordinator: SessionCoordinator
    let client: APIClient
}

private final class MemorySessionKeychain: SessionKeychain {
    var storage: [String: String] = [:]
    var failWrites = false

    func write(account: String, value: String) -> Bool {
        if failWrites { return false }
        storage[account] = value
        return true
    }

    func read(account: String) -> String? {
        storage[account]
    }

    func delete(account: String) {
        storage.removeValue(forKey: account)
    }
}

private final class RefreshGate: @unchecked Sendable {
    private let lock = NSLock()
    private var entered = false
    private var released = false
    private var enteredContinuation: CheckedContinuation<Void, Never>?
    private var pauseContinuation: CheckedContinuation<Void, Never>?

    func waitUntilEntered() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if entered {
                lock.unlock()
                continuation.resume()
            } else {
                enteredContinuation = continuation
                lock.unlock()
            }
        }
    }

    func enterAndWait() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            entered = true
            enteredContinuation?.resume()
            enteredContinuation = nil
            if released {
                lock.unlock()
                continuation.resume()
            } else {
                pauseContinuation = continuation
                lock.unlock()
            }
        }
    }

    func release() {
        lock.lock()
        released = true
        pauseContinuation?.resume()
        pauseContinuation = nil
        lock.unlock()
    }
}

private final class StubAuthTransport: HTTPPerforming, @unchecked Sendable {
    var refreshResult: Result<(Int, Any), Error> = .failure(URLError(.badServerResponse))
    var restResult: Result<(Int, Any), Error> = .success((200, []))
    var restQueue: [Result<(Int, Any), Error>] = []
    var refreshDelayNanoseconds: UInt64 = 0
    var refreshGate: RefreshGate?

    private let lock = NSLock()
    private(set) var requests: [URLRequest] = []

    var refreshCount: Int {
        requests.filter { $0.url?.absoluteString.contains("grant_type=refresh_token") == true }.count
    }

    var restCount: Int {
        requests.filter { $0.url?.absoluteString.contains("/rest/v1/") == true }.count
    }

    var authorizationHeaders: [String] {
        requests.compactMap { $0.value(forHTTPHeaderField: "Authorization") }
    }

    var restAuthorizationHeaders: [String] {
        requests
            .filter { $0.url?.absoluteString.contains("/rest/v1/") == true }
            .compactMap { $0.value(forHTTPHeaderField: "Authorization") }
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        lock.lock()
        requests.append(request)
        lock.unlock()

        let url = request.url?.absoluteString ?? ""
        let result: Result<(Int, Any), Error>
        if url.contains("grant_type=refresh_token") {
            if let refreshGate {
                await refreshGate.enterAndWait()
            }
            if refreshDelayNanoseconds > 0 {
                try await Task.sleep(nanoseconds: refreshDelayNanoseconds)
            }
            result = refreshResult
        } else if !restQueue.isEmpty {
            lock.lock()
            result = restQueue.isEmpty ? restResult : restQueue.removeFirst()
            lock.unlock()
        } else {
            result = restResult
        }

        switch result {
        case .failure(let error):
            throw error
        case .success(let payload):
            let data = try JSONSerialization.data(withJSONObject: payload.1)
            let response = HTTPURLResponse(
                url: request.url ?? URL(string: "https://example.invalid")!,
                statusCode: payload.0,
                httpVersion: nil,
                headerFields: nil
            )!
            return (data, response)
        }
    }
}
