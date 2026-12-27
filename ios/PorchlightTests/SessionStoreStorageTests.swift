import XCTest
@testable import Porchlight

final class SessionStoreStorageTests: XCTestCase {
    private let userId = "11111111-1111-1111-1111-111111111111"

    func testStaleRepairDoesNotDeleteCredentialsFromLaterSignIn() async throws {
        let keychain = PausableSessionKeychain()
        let store = SessionStore(keychain: keychain)
        XCTAssertTrue(store.save(token: "access-old", userId: userId, refreshToken: "refresh-old"))
        let started = store.currentGeneration

        let writeGate = StorageGate()
        keychain.pauseWrites(with: writeGate)
        let persistTask = Task.detached {
            store.persist(
                StoredSession(accessToken: "access-stale", refreshToken: "refresh-stale", userId: self.userId),
                ifGeneration: started
            )
        }
        await writeGate.waitUntilEntered()

        let clearTask = Task.detached {
            store.clear()
        }
        writeGate.release()
        _ = await persistTask.value
        await clearTask.value

        XCTAssertTrue(store.save(token: "access-new", userId: userId, refreshToken: "refresh-new"))
        assertSignedIn(store, keychain: keychain, access: "access-new", refresh: "refresh-new")
        XCTAssertNotEqual(keychain.read(account: "access_token"), "access-stale")
        XCTAssertNotEqual(store.accessToken, "access-stale")
    }

    func testClearDeleteDoesNotEraseCredentialsFromLaterSignIn() async throws {
        let keychain = PausableSessionKeychain()
        let store = SessionStore(keychain: keychain)
        XCTAssertTrue(store.save(token: "access-old", userId: userId, refreshToken: "refresh-old"))

        let deleteGate = StorageGate()
        keychain.pauseDeletes(with: deleteGate)
        let clearTask = Task.detached {
            store.clear()
        }
        await deleteGate.waitUntilEntered()

        let saveTask = Task.detached {
            store.save(token: "access-new", userId: self.userId, refreshToken: "refresh-new")
        }
        deleteGate.release()
        await clearTask.value
        let saved = await saveTask.value
        XCTAssertTrue(saved)

        assertSignedIn(store, keychain: keychain, access: "access-new", refresh: "refresh-new")
    }

    func testPausedStaleRepairThenSignOutAndSignInKeepsNewCredentials() async throws {
        let keychain = PausableSessionKeychain()
        let store = SessionStore(keychain: keychain)
        XCTAssertTrue(store.save(token: "access-old", userId: userId, refreshToken: "refresh-old"))
        let started = store.currentGeneration

        let writeGate = StorageGate()
        keychain.pauseWrites(with: writeGate)
        let persistTask = Task.detached {
            store.persist(
                StoredSession(accessToken: "access-stale", refreshToken: "refresh-stale", userId: self.userId),
                ifGeneration: started
            )
        }
        await writeGate.waitUntilEntered()

        let clearTask = Task.detached { store.clear() }
        writeGate.release()
        _ = await persistTask.value
        await clearTask.value

        XCTAssertFalse(store.hasSession)
        XCTAssertNil(store.accessToken)
        XCTAssertNil(store.refreshToken)
        XCTAssertNil(store.userId)
        XCTAssertNil(keychain.read(account: "access_token"))
        XCTAssertNil(keychain.read(account: "refresh_token"))
        XCTAssertNil(keychain.read(account: "user_id"))

        XCTAssertTrue(store.save(token: "access-new", userId: userId, refreshToken: "refresh-new"))
        assertSignedIn(store, keychain: keychain, access: "access-new", refresh: "refresh-new")
        XCTAssertNotEqual(store.accessToken, "access-stale")
        XCTAssertNotEqual(keychain.read(account: "access_token"), "access-stale")
    }

    private func assertSignedIn(
        _ store: SessionStore,
        keychain: PausableSessionKeychain,
        access: String,
        refresh: String
    ) {
        XCTAssertEqual(store.accessToken, access)
        XCTAssertEqual(store.refreshToken, refresh)
        XCTAssertEqual(store.userId, userId)
        XCTAssertTrue(store.hasSession)
        XCTAssertEqual(keychain.read(account: "access_token"), access)
        XCTAssertEqual(keychain.read(account: "refresh_token"), refresh)
        XCTAssertEqual(keychain.read(account: "user_id"), userId)
    }
}

private final class PausableSessionKeychain: SessionKeychain, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]
    private var writeGate: StorageGate?
    private var deleteGate: StorageGate?

    func pauseWrites(with gate: StorageGate) {
        lock.lock()
        writeGate = gate
        lock.unlock()
    }

    func pauseDeletes(with gate: StorageGate) {
        lock.lock()
        deleteGate = gate
        lock.unlock()
    }

    func write(account: String, value: String) -> Bool {
        waitIfNeeded(writeGate)
        lock.lock()
        storage[account] = value
        lock.unlock()
        return true
    }

    func read(account: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storage[account]
    }

    func delete(account: String) {
        waitIfNeeded(deleteGate)
        lock.lock()
        storage.removeValue(forKey: account)
        lock.unlock()
    }

    private func waitIfNeeded(_ gate: StorageGate?) {
        guard let gate else { return }
        let semaphore = DispatchSemaphore(value: 0)
        Task {
            await gate.enterAndWait()
            semaphore.signal()
        }
        semaphore.wait()
    }
}

private final class StorageGate: @unchecked Sendable {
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
