import Testing
import Foundation
@testable import NotProtonApp

private final class Counters: @unchecked Sendable {
    private let lock = NSLock()
    private var _successes = 0
    private var _stale = 0
    var successes: Int { lock.lock(); defer { lock.unlock() }; return _successes }
    var stale: Int { lock.lock(); defer { lock.unlock() }; return _stale }
    func bumpSuccess() { lock.lock(); _successes += 1; lock.unlock() }
    func bumpStale() { lock.lock(); _stale += 1; lock.unlock() }
}

@Suite("Profile store persistence")
struct ProfileStoreTests {
    private static let empty = Data("{\"schema\": 1, \"games\": []}".utf8)
    private static let one = Data("{\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}".utf8)
    private static let two = Data("{\"schema\": 1, \"games\": [{\"appid\": 2, \"runner\": \"winehq-staging-11.18\"}]}".utf8)

    private func makeStore() throws -> (ProfileStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("profile-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Self.empty.write(to: dir.appendingPathComponent("games.json"))
        return (ProfileStore(directory: dir), dir)
    }

    private func approval(for store: ProfileStore, proposed: Data) throws -> ProfileEditApproval {
        let preview = try ProfileEditPreview.make(current: try store.current(), proposed: proposed)
        return try ProfileEditAuthorization.request(preview: preview) { _ in true }
    }

    @Test("Successful replacement writes proposed bytes and backs up original")
    func replacement() throws {
        let (store, dir) = try makeStore()
        let original = try store.current()
        let approval = try approval(for: store, proposed: Self.one)
        _ = try store.save(proposed: Self.one, approval: approval)
        #expect(try store.current() == Self.one)
        let backups = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("backups").path)
        #expect(backups.count == 1)
        let backupBytes = try Data(contentsOf: dir.appendingPathComponent("backups/\(backups[0])"))
        #expect(backupBytes == original)
    }

    @Test("Stale edits are rejected against re-read current bytes")
    func staleEdit() throws {
        let (store, _) = try makeStore()
        let approval = try approval(for: store, proposed: Self.one)
        try Self.two.write(to: store.directory.appendingPathComponent("games.json"))
        do {
            _ = try store.save(proposed: Self.one, approval: approval)
            Issue.record("stale edit accepted")
        } catch let error as ProfileEditAuthorizationError {
            #expect(error == .staleCurrent)
        }
    }

    @Test("Declined approval writes nothing")
    func declined() throws {
        let (store, _) = try makeStore()
        let preview = try ProfileEditPreview.make(current: try store.current(), proposed: Self.one)
        do {
            _ = try ProfileEditAuthorization.request(preview: preview) { _ in false }
            Issue.record("declined confirmation approved")
        } catch let error as ProfileEditAuthorizationError {
            #expect(error == .notApproved)
        }
        #expect(try store.current() == Self.empty)
    }

    @Test("Replayed approval is rejected and original preserved")
    func replayed() throws {
        let (store, _) = try makeStore()
        let approval = try approval(for: store, proposed: Self.one)
        _ = try store.save(proposed: Self.one, approval: approval)
        do {
            _ = try store.save(proposed: Self.one, approval: approval)
            Issue.record("replayed approval accepted")
        } catch let error as ProfileEditAuthorizationError {
            #expect(error == .replayedApproval)
        }
        #expect(try store.current() == Self.one)
    }

    @Test("Competing writes through two store instances: one wins, one staleCurrent")
    func competingWrites() throws {
        let (_, dir) = try makeStore()
        let storeA = ProfileStore(directory: dir)
        let storeB = ProfileStore(directory: dir)
        let approvalA = try approval(for: storeA, proposed: Self.one)
        let approvalB = try approval(for: storeB, proposed: Self.two)
        let group = DispatchGroup()
        let counter = Counters()
        for (proposed, approval) in [(Self.one, approvalA), (Self.two, approvalB)] {
            group.enter()
            DispatchQueue.global().async {
                do {
                    _ = try ProfileStore(directory: dir).save(proposed: proposed, approval: approval)
                    counter.bumpSuccess()
                } catch let error as ProfileEditAuthorizationError {
                    if error == .staleCurrent { counter.bumpStale() }
                } catch {}
                group.leave()
            }
        }
        group.wait()
        #expect(counter.successes == 1)
        #expect(counter.stale == 1)
        let final = try storeA.current()
        #expect(final == Self.one || final == Self.two)
    }

    @Test("Missing temporary file leaves the original byte-identical")
    func missingTemporary() throws {
        let (store, _) = try makeStore()
        let original = try store.current()
        let approval = try approval(for: store, proposed: Self.one)
        do {
            _ = try store.save(proposed: Self.one, approval: approval) { _, url in
                try Self.one.write(to: url)
                try FileManager.default.removeItem(at: url)
            }
            Issue.record("missing temporary accepted")
        } catch let error as ProfileStoreError {
            #expect(error == .writeFailed)
        }
        #expect(try store.current() == original)
    }

    @Test("Symlink destination is rejected")
    func symlink() throws {
        let (store, dir) = try makeStore()
        let approval = try approval(for: store, proposed: Self.one)
        let real = dir.appendingPathComponent("real.json")
        try Self.empty.write(to: real)
        try FileManager.default.removeItem(at: dir.appendingPathComponent("games.json"))
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("games.json"), withDestinationURL: real)
        #expect(throws: ProfileStoreError.symlinkDestination) { _ = try store.current() }
        do {
            _ = try store.save(proposed: Self.one, approval: approval)
            Issue.record("symlink accepted")
        } catch let error as ProfileStoreError {
            #expect(error == .symlinkDestination)
        }
    }

    @Test("Injected write failure preserves the original")
    func writeFailure() throws {
        let (store, _) = try makeStore()
        let original = try store.current()
        let approval = try approval(for: store, proposed: Self.one)
        do {
            _ = try store.save(proposed: Self.one, approval: approval) { _, _ in throw ProfileStoreError.writeFailed }
            Issue.record("write failure not propagated")
        } catch let error as ProfileStoreError {
            #expect(error == .writeFailed)
        }
        #expect(try store.current() == original)
    }

    @Test(arguments: ["dangling", "linked", "folder", "conflict", "reuse"])
    func backupSafety(_ mode: String) throws {
        let (store, dir) = try makeStore()
        let fm = FileManager.default
        let folder = dir.appendingPathComponent("backups")
        let other = dir.appendingPathComponent("other")
        let file = folder.appendingPathComponent("profiles-\(Digest.sha256(of: Self.empty)).json")
        let token = try approval(for: store, proposed: Self.one)
        if mode == "folder" {
            try fm.createDirectory(at: other, withIntermediateDirectories: false)
            try fm.createSymbolicLink(at: folder, withDestinationURL: other)
        } else {
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            if mode == "reuse" || mode == "conflict" {
                try (mode == "reuse" ? Self.empty : Self.two).write(to: file)
            } else {
                if mode == "linked" { try Self.two.write(to: other) }
                try fm.createSymbolicLink(at: file, withDestinationURL: other)
            }
        }
        if mode == "reuse" {
            try store.save(proposed: Self.one, approval: token)
            #expect(try store.current() == Self.one)
            #expect(try Data(contentsOf: file) == Self.empty)
            return
        }
        let expected: ProfileStoreError = mode == "conflict" ? .backupConflict : .symlinkDestination
        #expect(throws: expected) { _ = try store.save(proposed: Self.one, approval: token) }
        #expect(try store.current() == Self.empty)
        if mode == "dangling" { #expect(!fm.fileExists(atPath: other.path)) }
        if mode == "linked" { #expect(try Data(contentsOf: other) == Self.two) }
        if mode == "conflict" { #expect(try Data(contentsOf: file) == Self.two) }
        if mode == "folder" { #expect(try fm.contentsOfDirectory(atPath: other.path).isEmpty) }
    }

    @Test func wrongStagedBytes() throws {
        let (store, _) = try makeStore()
        let token = try approval(for: store, proposed: Self.one)
        #expect(throws: ProfileStoreError.writeFailed) {
            _ = try store.save(proposed: Self.one, approval: token) { _, url in try Self.two.write(to: url) }
        }
        #expect(try store.current() == Self.empty)
    }
}
