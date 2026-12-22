import Foundation
import Darwin
import Synchronization

// Issue #3C: atomic profile persistence. Injected disposable storage paths
// only; re-reads current bytes before authorization; backs up exact original
// bytes; single atomic POSIX rename replacement; serialized competing writes;
// symlink destinations and backups rejected; original preserved on failure.
enum ProfileStoreError: Error, Equatable {
    case symlinkDestination
    case backupConflict
    case writeFailed
}

final class ProfileStore: Sendable {
    // Serialize cooperating in-process writers, including aliases of a directory.
    private static let writer = Mutex(())
    let directory: URL

    init(directory: URL) { self.directory = directory }

    private var target: URL { directory.appendingPathComponent("games.json") }

    // Unlike fileExists, lstat sees a dangling symlink as an occupied path.
    private func exists(_ url: URL, kind: mode_t = S_IFREG) throws -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            if errno == ENOENT { return false }
            throw ProfileStoreError.writeFailed
        }
        let type = info.st_mode & S_IFMT
        if type == S_IFLNK { throw ProfileStoreError.symlinkDestination }
        guard type == kind else { throw ProfileStoreError.writeFailed }
        return true
    }

    func current() throws -> Data {
        guard try exists(directory, kind: S_IFDIR), try exists(target) else { throw ProfileStoreError.writeFailed }
        return try Data(contentsOf: target)
    }

    func activeRouting() throws -> Data? {
        let active = directory.appendingPathComponent("active.tsv")
        guard try exists(directory, kind: S_IFDIR), try exists(active) else { return nil }
        return try Data(contentsOf: active)
    }

    func activate(approval: ProfileActivationAuthorization?) throws {
        guard let approval else { throw ProfileActivationAuthorization.Error.missingApproval }
        try Self.writer.withLock { _ in
            let saved = try current()
            let rows = Data(try GameProfileRouting.compile(saved).utf8)
            try approval.consume(saved: saved, routing: rows)
            let active = directory.appendingPathComponent("active.tsv")
            _ = try exists(active)
            let temp = directory.appendingPathComponent(".active.\(UUID().uuidString).tmp")
            try rows.write(to: temp, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: temp) }
            guard try exists(temp), try Data(contentsOf: temp) == rows else { throw ProfileStoreError.writeFailed }
            guard try current() == saved else { throw ProfileActivationAuthorization.Error.staleSaved }
            _ = try exists(active)
            guard rename(temp.path, active.path) == 0 else { throw ProfileStoreError.writeFailed }
        }
    }

    private func backUp(_ original: Data) throws {
        let folder = directory.appendingPathComponent("backups")
        if try !exists(folder, kind: S_IFDIR) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        }
        let backup = folder.appendingPathComponent("profiles-\(Digest.sha256(of: original)).json")
        if try exists(backup) {
            guard try Data(contentsOf: backup) == original else { throw ProfileStoreError.backupConflict }
            return
        }
        let temp = folder.appendingPathComponent(".\(UUID().uuidString).tmp")
        try original.write(to: temp, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: temp) }
        // Publish complete bytes without replacing an existing backup.
        guard link(temp.path, backup.path) == 0 else { throw ProfileStoreError.writeFailed }
    }

    @discardableResult
    func save(proposed: Data, approval: ProfileEditApproval,
              write: (Data, URL) throws -> Void = { try $0.write(to: $1, options: .withoutOverwriting) }) throws -> Data {
        try Self.writer.withLock { _ in
            let original = try current()
            try ProfileEditAuthorization.commit(current: original, proposed: proposed, approval: approval)
            try backUp(original)
            let temp = directory.appendingPathComponent(".games.json.\(UUID().uuidString).tmp")
            defer { try? FileManager.default.removeItem(at: temp) }
            do {
                try write(proposed, temp)
                guard try exists(temp), try Data(contentsOf: temp) == proposed else { throw ProfileStoreError.writeFailed }
            } catch { throw ProfileStoreError.writeFailed }
            guard try current() == original else { throw ProfileEditAuthorizationError.staleCurrent }
            guard rename(temp.path, target.path) == 0 else { throw ProfileStoreError.writeFailed }
            return original
        }
    }
}
