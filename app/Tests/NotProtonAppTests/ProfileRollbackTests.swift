import Testing
import Foundation
@testable import NotProtonApp

@Suite("Profile rollback")
struct ProfileRollbackTests {
    private static let empty = Data("{\"schema\": 1, \"games\": []}".utf8)
    private static let one = Data("{\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}".utf8)
    private static let two = Data("{\"schema\": 1, \"games\": [{\"appid\": 2, \"runner\": \"winehq-staging-11.18\"}]}".utf8)

    private func makeStore() throws -> (ProfileStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("profile-rollback-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Self.empty.write(to: dir.appendingPathComponent("games.json"))
        return (ProfileStore(directory: dir), dir)
    }

    private func backupID(of data: Data) -> String { Digest.sha256(of: data) }

    @Test("Successful rollback restores the backup and backs up the current doc")
    func success() throws {
        let (store, dir) = try makeStore()
        let approval = try ProfileEditAuthorization.request(
            preview: try ProfileEditPreview.make(current: Self.empty, proposed: Self.one)) { _ in true }
        _ = try store.save(proposed: Self.one, approval: approval)
        let id = backupID(of: Self.empty)
        let rollbackApproval = try ProfileEditAuthorization.request(
            preview: try ProfileRollback.preview(store: store, backupID: id)) { _ in true }
        _ = try ProfileRollback.rollback(store: store, backupID: id, approval: rollbackApproval)
        #expect(try store.current() == Self.empty)
        // pre-rollback state preserved as a backup
        let backups = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("backups").path)
        #expect(backups.contains("profiles-\(backupID(of: Self.one)).json"))
    }

    @Test("Invalid, missing, symlinked and corrupted backups are rejected")
    func rejections() throws {
        let (store, dir) = try makeStore()
        do {
            _ = try ProfileRollback.backupURL(in: dir, id: "../escape")
            Issue.record("arbitrary id accepted")
        } catch let error as ProfileRollbackError {
            #expect(error == .invalidBackupID)
        }
        do {
            _ = try ProfileRollback.backupURL(in: dir, id: String(repeating: "a", count: 64))
            Issue.record("missing backup accepted")
        } catch let error as ProfileRollbackError {
            #expect(error == .missingBackup)
        }
        let id = backupID(of: Self.empty)
        let backups = dir.appendingPathComponent("backups")
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        let real = backups.appendingPathComponent("real.json")
        try Self.empty.write(to: real)
        try FileManager.default.createSymbolicLink(at: backups.appendingPathComponent("profiles-\(id).json"),
                                                  withDestinationURL: real)
        do {
            _ = try ProfileRollback.preview(store: store, backupID: id)
            Issue.record("symlinked backup accepted")
        } catch let error as ProfileRollbackError {
            #expect(error == .symlinkedBackup)
        }
        try FileManager.default.removeItem(at: backups.appendingPathComponent("profiles-\(id).json"))
        try Data("not json".utf8).write(to: backups.appendingPathComponent("profiles-\(id).json"))
        do {
            _ = try ProfileRollback.preview(store: store, backupID: id)
            Issue.record("corrupted backup accepted")
        } catch let error as ProfileRollbackError {
            #expect(error == .digestMismatch)
        } catch { Issue.record("wrong error \(error)") }
    }

    @Test("Valid-but-substituted JSON under the wrong id is rejected")
    func substitutedBackup() throws {
        let (store, dir) = try makeStore()
        let id = backupID(of: Self.empty)
        let backups = dir.appendingPathComponent("backups")
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        try Self.one.write(to: backups.appendingPathComponent("profiles-\(id).json"))
        do {
            _ = try ProfileRollback.preview(store: store, backupID: id)
            Issue.record("substituted backup accepted")
        } catch let error as ProfileRollbackError {
            #expect(error == .digestMismatch)
        }
    }

    @Test("Backup modified after preview is rejected and current preserved")
    func modifiedAfterPreview() throws {
        let (store, dir) = try makeStore()
        let approval = try ProfileEditAuthorization.request(
            preview: try ProfileEditPreview.make(current: Self.empty, proposed: Self.one)) { _ in true }
        _ = try store.save(proposed: Self.one, approval: approval)
        let id = backupID(of: Self.empty)
        let preview = try ProfileRollback.preview(store: store, backupID: id)
        #expect(!preview.changes.isEmpty)
        let backups = dir.appendingPathComponent("backups")
        try Self.two.write(to: backups.appendingPathComponent("profiles-\(id).json"))
        let before = try store.current()
        let fresh = try ProfileEditAuthorization.request(preview: preview) { _ in true }
        do {
            _ = try ProfileRollback.rollback(store: store, backupID: id, approval: fresh)
            Issue.record("modified backup accepted")
        } catch let error as ProfileRollbackError {
            #expect(error == .digestMismatch)
        }
        #expect(try store.current() == before)
    }

    @Test("Symlinked backup directory and nonregular backup are rejected")
    func directoryAndRegular() throws {
        let (store, dir) = try makeStore()
        let id = backupID(of: Self.empty)
        let real = dir.appendingPathComponent("real-backups")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try Self.empty.write(to: real.appendingPathComponent("profiles-\(id).json"))
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("backups"),
                                                  withDestinationURL: real)
        do {
            _ = try ProfileRollback.preview(store: store, backupID: id)
            Issue.record("symlinked backup directory accepted")
        } catch let error as ProfileRollbackError {
            #expect(error == .symlinkedBackupDirectory)
        }
        try FileManager.default.removeItem(at: dir.appendingPathComponent("backups"))
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("backups"),
                                                withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: dir.appendingPathComponent("backups/profiles-\(id).json"),
            withDestinationURL: dir.appendingPathComponent("nowhere.json"))
        do {
            _ = try ProfileRollback.preview(store: store, backupID: id)
            Issue.record("dangling backup accepted")
        } catch let error as ProfileRollbackError {
            #expect(error == .symlinkedBackup)
        }
    }

    @Test("Full round-trip restores the pre-rollback document bytes")
    func roundTrip() throws {
        let (store, dir) = try makeStore()
        let approval = try ProfileEditAuthorization.request(
            preview: try ProfileEditPreview.make(current: Self.empty, proposed: Self.one)) { _ in true }
        _ = try store.save(proposed: Self.one, approval: approval)
        let id = backupID(of: Self.empty)
        let fresh = try ProfileEditAuthorization.request(
            preview: try ProfileRollback.preview(store: store, backupID: id)) { _ in true }
        _ = try ProfileRollback.rollback(store: store, backupID: id, approval: fresh)
        #expect(try store.current() == Self.empty)
        let backups = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("backups").path)
        #expect(backups.contains("profiles-\(backupID(of: Self.one)).json"))
        let preRollback = try Data(contentsOf: dir.appendingPathComponent("backups/profiles-\(backupID(of: Self.one)).json"))
        #expect(preRollback == Self.one)
        let reverseID = backupID(of: Self.one)
        let reverse = try ProfileRollback.preview(store: store, backupID: reverseID)
        let consent = try ProfileEditAuthorization.request(preview: reverse) { _ in true }
        let replaced = try ProfileRollback.rollback(store: store, backupID: reverseID, approval: consent)
        #expect(replaced == Self.empty)
        #expect(try store.current() == Self.one)
    }

    @Test func nonregularAndInvalidSchema() throws {
        let (store, dir) = try makeStore()
        let bad = Data(#"{"schema":2,"games":[]}"#.utf8)
        let id = backupID(of: bad)
        let file = dir.appendingPathComponent("backups/profiles-\(id).json")
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        #expect(throws: ProfileRollbackError.nonregularBackup) {
            _ = try ProfileRollback.preview(store: store, backupID: id)
        }
        try FileManager.default.removeItem(at: file)
        try bad.write(to: file)
        #expect(throws: GameProfilesError.self) {
            _ = try ProfileRollback.preview(store: store, backupID: id)
        }
        #expect(try store.current() == Self.empty)
    }

    @Test("Stale and replayed approvals are rejected")
    func staleAndReplayed() throws {
        let (store, _) = try makeStore()
        let approval = try ProfileEditAuthorization.request(
            preview: try ProfileEditPreview.make(current: Self.empty, proposed: Self.one)) { _ in true }
        _ = try store.save(proposed: Self.one, approval: approval)
        let id = backupID(of: Self.empty)
        let preview = try ProfileRollback.preview(store: store, backupID: id)
        let stale = try ProfileEditAuthorization.request(
            preview: try ProfileEditPreview.make(current: Self.empty, proposed: Self.one)) { _ in true }
        do {
            _ = try ProfileRollback.rollback(store: store, backupID: id, approval: stale)
            Issue.record("stale approval accepted")
        } catch let error as ProfileEditAuthorizationError {
            #expect(error == .staleCurrent)
        }
        let fresh = try ProfileEditAuthorization.request(preview: preview) { _ in true }
        _ = try ProfileRollback.rollback(store: store, backupID: id, approval: fresh)
        do {
            _ = try ProfileRollback.rollback(store: store, backupID: id, approval: fresh)
            Issue.record("replayed approval accepted")
        } catch let error as ProfileEditAuthorizationError {
            #expect(error == .replayedApproval)
        }
    }
}