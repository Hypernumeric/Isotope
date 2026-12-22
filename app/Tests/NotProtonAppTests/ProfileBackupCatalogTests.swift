import Testing
import Foundation
@testable import NotProtonApp

@Suite("Profile backup catalogue")
struct ProfileBackupCatalogTests {
    private static let empty = Data("{\"schema\": 1, \"games\": []}".utf8)
    private static let one = Data("{\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}".utf8)

    private func makeStore() throws -> (ProfileStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("profile-catalog-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Self.empty.write(to: dir.appendingPathComponent("games.json"))
        return (ProfileStore(directory: dir), dir)
    }

    @Test("Entries are deterministic with ID, date and profile count")
    func deterministic() throws {
        let (store, dir) = try makeStore()
        let backups = dir.appendingPathComponent("backups")
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        try Self.one.write(to: backups.appendingPathComponent("profiles-\(Digest.sha256(of: Self.one)).json"))
        try Self.empty.write(to: backups.appendingPathComponent("profiles-\(Digest.sha256(of: Self.empty)).json"))
        let entries = try ProfileBackupCatalog.entries(store: store)
        #expect(entries.map(\.backupID) == entries.map(\.backupID).sorted())
        #expect(entries.count == 2)
        #expect(entries.first?.profileCount == 1)
        #expect(entries.last?.profileCount == 0)
    }

    @Test("Malformed filenames, symlinks, nonregular files and digest mismatches reject")
    func rejections() throws {
        let (store, dir) = try makeStore()
        let backups = dir.appendingPathComponent("backups")
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        try Self.empty.write(to: backups.appendingPathComponent("profiles-zz.json"))
        do {
            _ = try ProfileBackupCatalog.entries(store: store)
            Issue.record("malformed filename accepted")
        } catch let error as ProfileBackupCatalogError {
            #expect(error == .malformedFilename("profiles-zz.json"))
        }
        try FileManager.default.removeItem(at: backups.appendingPathComponent("profiles-zz.json"))
        let id = Digest.sha256(of: Self.empty)
        let real = dir.appendingPathComponent("real.json")
        try Self.empty.write(to: real)
        try FileManager.default.createSymbolicLink(at: backups.appendingPathComponent("profiles-\(id).json"),
                                                  withDestinationURL: real)
        do {
            _ = try ProfileBackupCatalog.entries(store: store)
            Issue.record("symlink accepted")
        } catch let error as ProfileBackupCatalogError {
            #expect(error == .symlinkedBackup("profiles-\(id).json"))
        }
        try FileManager.default.removeItem(at: backups.appendingPathComponent("profiles-\(id).json"))
        try Self.one.write(to: backups.appendingPathComponent("profiles-\(id).json"))
        do {
            _ = try ProfileBackupCatalog.entries(store: store)
            Issue.record("digest mismatch accepted")
        } catch let error as ProfileBackupCatalogError {
            #expect(error == .digestMismatch("profiles-\(id).json"))
        }
    }

    @Test("Symlinked and dangling backup directories and regular-file destinations reject")
    func directoryRejections() throws {
        let (store, dir) = try makeStore()
        let real = dir.appendingPathComponent("real-backups")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("backups"),
                                                  withDestinationURL: real)
        do {
            _ = try ProfileBackupCatalog.entries(store: store)
            Issue.record("symlinked directory accepted")
        } catch let error as ProfileBackupCatalogError {
            #expect(error == .symlinkedBackupDirectory)
        }
        try FileManager.default.removeItem(at: dir.appendingPathComponent("backups"))
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("backups"),
                                                  withDestinationURL: dir.appendingPathComponent("nowhere"))
        do {
            _ = try ProfileBackupCatalog.entries(store: store)
            Issue.record("dangling directory symlink accepted")
        } catch let error as ProfileBackupCatalogError {
            #expect(error == .symlinkedBackupDirectory)
        }
        try FileManager.default.removeItem(at: dir.appendingPathComponent("backups"))
        try Self.empty.write(to: dir.appendingPathComponent("backups"))
        do {
            _ = try ProfileBackupCatalog.entries(store: store)
            Issue.record("regular-file destination accepted")
        } catch let error as ProfileBackupCatalogError {
            #expect(error == .nonregularBackupDestination)
        }
    }

    @Test("Malformed profile filenames reject instead of being ignored")
    func malformedFilenames() throws {
        let (store, dir) = try makeStore()
        let backups = dir.appendingPathComponent("backups")
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        try Self.empty.write(to: backups.appendingPathComponent("profiles-abcd.txt"))
        do {
            _ = try ProfileBackupCatalog.entries(store: store)
            Issue.record("malformed filename ignored")
        } catch let error as ProfileBackupCatalogError {
            #expect(error == .malformedFilename("profiles-abcd.txt"))
        }
    }

    @Test("Enumeration never modifies storage")
    func readOnly() throws {
        let (store, dir) = try makeStore()
        let backups = dir.appendingPathComponent("backups")
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        try Self.one.write(to: backups.appendingPathComponent("profiles-\(Digest.sha256(of: Self.one)).json"))
        let before = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        let currentBefore = try store.current()
        _ = try ProfileBackupCatalog.entries(store: store)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == before)
        #expect(try store.current() == currentBefore)
    }

    @Test func invalidStoreRootIsNotAnEmptyCatalogue() throws {
        let (_, dir) = try makeStore()
        let invalid = ProfileStore(directory: dir.appendingPathComponent("games.json"))
        #expect(throws: (any Error).self) { _ = try ProfileBackupCatalog.entries(store: invalid) }
        let alias = dir.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: dir)
        #expect(throws: ProfileBackupCatalogError.symlinkedBackupDirectory) {
            _ = try ProfileBackupCatalog.entries(store: ProfileStore(directory: alias))
        }
    }
}
