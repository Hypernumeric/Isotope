import Foundation
import Darwin

// Issue #3D: consent-bound rollback. Backups are selected by validated
// SHA-256 identifier only; the backup bytes' digest must equal the requested
// id; symlinked directories, dangling links and nonregular files are
// rejected; rollback requires a fresh approval for the exact rollback
// preview and restores through ProfileStore.save.
enum ProfileRollbackError: Error, Equatable {
    case invalidBackupID
    case missingBackup
    case symlinkedBackup
    case symlinkedBackupDirectory
    case nonregularBackup
    case digestMismatch
    case corruptedBackup
}

enum ProfileRollback {
    private static func isSymlink(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & 0o170000) == 0o120000
    }

    /// Validated 64-hex SHA-256 identifier; never an arbitrary path.
    static func backupURL(in directory: URL, id: String) throws -> URL {
        guard id.count == 64, id.allSatisfy({ $0.isHexDigit }) else {
            throw ProfileRollbackError.invalidBackupID
        }
        let backups = directory.appendingPathComponent("backups")
        if isSymlink(backups.path) { throw ProfileRollbackError.symlinkedBackupDirectory }
        let url = backups.appendingPathComponent("profiles-\(id).json")
        if isSymlink(url.path) { throw ProfileRollbackError.symlinkedBackup }
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw ProfileRollbackError.missingBackup }
        guard (info.st_mode & 0o170000) == 0o100000 else { throw ProfileRollbackError.nonregularBackup }
        return url
    }

    /// Reads, digest- and schema-verifies the backup, then previews current -> backup.
    static func preview(store: ProfileStore, backupID: String) throws -> ProfileEditPreview {
        let url = try backupURL(in: store.directory, id: backupID)
        let bytes = try Data(contentsOf: url)
        guard Digest.sha256(of: bytes) == backupID else { throw ProfileRollbackError.digestMismatch }
        _ = try GameProfiles.parse(bytes)
        return try ProfileEditPreview.make(current: try store.current(), proposed: bytes)
    }

    /// Restores the backup through the store's authorized save path.
    static func rollback(store: ProfileStore, backupID: String,
                         approval: ProfileEditApproval) throws -> Data {
        let url = try backupURL(in: store.directory, id: backupID)
        let bytes = try Data(contentsOf: url)
        guard Digest.sha256(of: bytes) == backupID else { throw ProfileRollbackError.digestMismatch }
        _ = try GameProfiles.parse(bytes)
        // Fresh approval must bind exactly this rollback preview; the store's
        // authorized save performs the single consumption.
        _ = try ProfileEditPreview.make(current: try store.current(), proposed: bytes)
        return try store.save(proposed: bytes, approval: approval)
    }
}