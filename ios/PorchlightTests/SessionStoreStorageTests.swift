import XCTest
@testable import Porchlight

final class SessionStoreStorageTests: XCTestCase {
    private let userId = "11111111-1111-1111-1111-111111111111"
    private let interleavingTimeout: TimeInterval = 1.0

    func testStaleRepairDoesNotDeleteCredentialsFromLaterSignIn() async throws {
        let keychain = PausableSessionKeychain()
        let store = SessionStore(keychain: keychain)
        XCTAssertTrue(store.save(token: "access-old", userId: userId, refreshToken: "refresh-old"))
        let started = store.currentGeneration

        let writeGate = StorageGate()
        keychain.pauseWrites(with: writeGate)
        let persistFinished = CompletionFlag()
        let persistTask = Task.detached {
            let persisted = store.persist(
                StoredSession(accessToken: "access-stale", refreshToken: "refresh-stale", userId: self.userId),
                ifGeneration: started
            )
            persistFinished.mark()
            return persisted
        }
        let enteredWrite = await writeGate.waitUntilEntered(timeout: interleavingTimeout)
        XCTAssertTrue(enteredWrite, "Stale persist never reached the paused Keychain write")

        let clearFinished = CompletionFlag()
        let clearTask = Task.detached {
            store.clear()
            clearFinished.mark()
        }
        let clearCompletedDuringPausedWrite = await clearFinished.wait(timeout: interleavingTimeout)

        if clearCompletedDuringPausedWrite {
            // Pre-fix persist releases the store lock before Keychain writes, so
            // sign-out can finish while the stale write is paused. Force the
            // later repair to run after a new sign-in.
            let deleteGate = StorageGate()
            keychain.pauseDeletes(with: deleteGate)
            writeGate.release()
            let enteredRepairDelete = await deleteGate.waitUntilEntered(timeout: interleavingTimeout)
            XCTAssertTrue(enteredRepairDelete, "Stale persist never reached repair delete after sign-out")

            XCTAssertTrue(store.save(token: "access-new", userId: userId, refreshToken: "refresh-new"))
            deleteGate.release()
        } else {
            // Fixed persist holds the store lock across writes and repair, so
            // sign-out cannot complete until the paused write is released.
            writeGate.release()
        }

        _ = await persistTask.value
        await clearTask.value
        if !clearCompletedDuringPausedWrite {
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
        let enteredDelete = await deleteGate.waitUntilEntered(timeout: interleavingTimeout)
        XCTAssertTrue(enteredDelete, "Sign-out never reached the paused Keychain delete")

        let writeGate = StorageGate()
        keychain.pauseWrites(with: writeGate)
        let saveFinished = CompletionFlag()
        let saveTask = Task.detached {
            let saved = store.save(token: "access-new", userId: self.userId, refreshToken: "refresh-new")
            saveFinished.mark()
            return saved
        }
        let saveBeganDuringPausedDelete = await writeGate.waitUntilEntered(timeout: interleavingTimeout)

        if saveBeganDuringPausedDelete {
            // Pre-fix clear deletes after unlocking, so the competing save can
            // start and finish before the delayed delete runs.
            writeGate.release()
            let saveCompletedDuringPausedDelete = await saveFinished.wait(timeout: interleavingTimeout)
            XCTAssertTrue(saveCompletedDuringPausedDelete, "Competing save began but did not finish before the delayed clear delete")
            deleteGate.release()
        } else {
            // Fixed clear holds the store lock across deletes, so the competing
            // save cannot begin until the paused delete is released.
            deleteGate.release()
            writeGate.release()
        }

        await clearTask.value
        let saved = await saveTask.value
        XCTAssertTrue(saved)
        assertSignedIn(store, keychain: keychain, access: "access-new", refresh: "refresh-new")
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

    func mark() {
        lock.lock()
        completed = true
        lock.unlock()
    }

    func wait(timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            lock.lock()
            let done = completed
            lock.unlock()
            if done { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        lock.lock()
        let done = completed
        lock.unlock()
        return done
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
