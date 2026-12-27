import XCTest
@testable import Porchlight

final class SessionStoreStorageTests: XCTestCase {
    private let userId = "11111111-1111-1111-1111-111111111111"
    private let startTimeout: TimeInterval = 2.0
    private let interleavingTimeout: TimeInterval = 1.0

    func testPausedPersistAndSignOutClearsMemoryAndKeychain() async throws {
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
        let enteredWrite = await writeGate.waitUntilEntered(timeout: startTimeout)
        XCTAssertTrue(enteredWrite, "Stale persist never reached the paused Keychain write")

        let clearStarted = CompletionFlag()
        let clearFinished = CompletionFlag()
        let clearTask = Task.detached {
            clearStarted.mark()
            store.clear()
            clearFinished.mark()
        }
        let didStartClear = await clearStarted.wait(timeout: startTimeout)
        XCTAssertTrue(didStartClear, "Sign-out task never started")

        let clearCompletedDuringPausedWrite = await clearFinished.wait(timeout: interleavingTimeout)
        writeGate.release()
        _ = await persistTask.value
        await clearTask.value

        assertSignedOut(store, keychain: keychain)
        XCTAssertTrue(
            clearCompletedDuringPausedWrite || clearFinished.isMarked,
            "Sign-out started but did not finish after the paused persist was released"
        )
    }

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
        let enteredWrite = await writeGate.waitUntilEntered(timeout: startTimeout)
        XCTAssertTrue(enteredWrite, "Stale persist never reached the paused Keychain write")

        let clearStarted = CompletionFlag()
        let clearFinished = CompletionFlag()
        let clearTask = Task.detached {
            clearStarted.mark()
            store.clear()
            clearFinished.mark()
        }
        let didStartClear = await clearStarted.wait(timeout: startTimeout)
        XCTAssertTrue(didStartClear, "Sign-out task never started")
        let clearCompletedDuringPausedWrite = await clearFinished.wait(timeout: interleavingTimeout)

        if clearCompletedDuringPausedWrite {
            let deleteGate = StorageGate()
            keychain.pauseDeletes(with: deleteGate)
            writeGate.release()
            let enteredRepairDelete = await deleteGate.waitUntilEntered(timeout: startTimeout)
            XCTAssertTrue(enteredRepairDelete, "Stale persist never reached repair delete after sign-out")

            XCTAssertTrue(store.save(token: "access-new", userId: userId, refreshToken: "refresh-new"))
            deleteGate.release()
        } else {
            writeGate.release()
        }

        _ = await persistTask.value
        await clearTask.value
        if !clearCompletedDuringPausedWrite {
            assertSignedOut(store, keychain: keychain)
            XCTAssertTrue(store.save(token: "access-new", userId: userId, refreshToken: "refresh-new"))
        }
        assertSignedIn(store, keychain: keychain, access: "access-new", refresh: "refresh-new")
        XCTAssertNotEqual(store.accessToken, "access-stale")
        XCTAssertNotEqual(keychain.read(account: "access_token"), "access-stale")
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
        let enteredDelete = await deleteGate.waitUntilEntered(timeout: startTimeout)
        XCTAssertTrue(enteredDelete, "Sign-out never reached the paused Keychain delete")

        let writeGate = StorageGate()
        keychain.pauseWrites(with: writeGate)
        let saveStarted = CompletionFlag()
        let saveFinished = CompletionFlag()
        let saveTask = Task.detached {
            saveStarted.mark()
            let saved = store.save(token: "access-new", userId: self.userId, refreshToken: "refresh-new")
            saveFinished.mark()
            return saved
        }
        let didStartSave = await saveStarted.wait(timeout: startTimeout)
        XCTAssertTrue(didStartSave, "Competing save task never started")
        let saveBeganDuringPausedDelete = await writeGate.waitUntilEntered(timeout: interleavingTimeout)

        if saveBeganDuringPausedDelete {
            writeGate.release()
            let saveCompletedDuringPausedDelete = await saveFinished.wait(timeout: startTimeout)
            XCTAssertTrue(saveCompletedDuringPausedDelete, "Competing save began but did not finish before the delayed clear delete")
            deleteGate.release()
        } else {
            deleteGate.release()
            writeGate.release()
        }

        await clearTask.value
        let saved = await saveTask.value
        XCTAssertTrue(saved)
        assertSignedIn(store, keychain: keychain, access: "access-new", refresh: "refresh-new")
    }

    private func assertSignedOut(_ store: SessionStore, keychain: PausableSessionKeychain) {
        XCTAssertFalse(store.hasSession)
        XCTAssertNil(store.accessToken)
        XCTAssertNil(store.refreshToken)
        XCTAssertNil(store.userId)
        XCTAssertNil(keychain.read(account: "access_token"))
        XCTAssertNil(keychain.read(account: "refresh_token"))
        XCTAssertNil(keychain.read(account: "user_id"))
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

private final class CompletionFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var completed = false

    var isMarked: Bool {
        lock.lock()
        defer { lock.unlock() }
        return completed
    }

    func mark() {
        lock.lock()
        completed = true
        lock.unlock()
    }

    func wait(timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if isMarked { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return isMarked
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
    private var pauseContinuation: CheckedContinuation<Void, Never>?

    func waitUntilEntered(timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if hasEntered { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return hasEntered
    }

    private var hasEntered: Bool {
        lock.lock()
        defer { lock.unlock() }
        return entered
    }

    func enterAndWait() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            entered = true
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
