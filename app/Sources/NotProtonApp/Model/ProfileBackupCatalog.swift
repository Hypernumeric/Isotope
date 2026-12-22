import Foundation

// Issue #3K: read-only backup catalogue. Enumerates backups from an injected
// store, verifies identifiers, integrity and schema with the shared
// validation, rejects symlinked or dangling backup directories, regular-file
// destinations, malformed profile filenames and nonregular files, and
// returns deterministic entries. Enumeration never modifies storage.
struct ProfileBackupEntry: Equatable {
    let backupID: String
    let modified: Date
    let profileCount: Int
}

enum ProfileBackupCatalogError: Error, Equatable {
    case malformedFilename(String)
    case symlinkedBackup(String)
    case nonregularBackup(String)
    case digestMismatch(String)
    case symlinkedBackupDirectory
    case nonregularBackupDestination
}

enum ProfileBackupCatalog {
    /// Read-only enumeration; sorted by backup ID for determinism.
    static func entries(store: ProfileStore) throws -> [ProfileBackupEntry] {
        let backups = store.directory.appendingPathComponent("backups")
        for directory in [store.directory, backups] {
            var info = stat()
            guard lstat(directory.path, &info) == 0 else {
                let code = errno
                if code == ENOENT { return [] }
                throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
            }
            let mode = info.st_mode & S_IFMT
            if mode == S_IFLNK { throw ProfileBackupCatalogError.symlinkedBackupDirectory }
            guard mode == S_IFDIR else { throw ProfileBackupCatalogError.nonregularBackupDestination }
        }
        var entries: [ProfileBackupEntry] = []
        for name in try FileManager.default.contentsOfDirectory(atPath: backups.path) {
            guard name.hasPrefix("profiles-"), name.hasSuffix(".json") else {
                throw ProfileBackupCatalogError.malformedFilename(name)
            }
            let id = String(name.dropFirst("profiles-".count).dropLast(".json".count))
            guard id.count == 64, id.allSatisfy({ $0.isHexDigit }) else {
                throw ProfileBackupCatalogError.malformedFilename(name)
            }
            let url = backups.appendingPathComponent(name)
            var entryInfo = stat()
            guard lstat(url.path, &entryInfo) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            if (entryInfo.st_mode & S_IFMT) == S_IFLNK {
                throw ProfileBackupCatalogError.symlinkedBackup(name)
            }
            guard (entryInfo.st_mode & S_IFMT) == S_IFREG else {
                throw ProfileBackupCatalogError.nonregularBackup(name)
            }
            let bytes = try Data(contentsOf: url)
            guard Digest.sha256(of: bytes) == id else {
                throw ProfileBackupCatalogError.digestMismatch(name)
            }
            let profiles = try GameProfiles.parse(bytes)
            let modified = (try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date ?? Date(timeIntervalSince1970: 0)
            entries.append(ProfileBackupEntry(backupID: id, modified: modified,
                                              profileCount: profiles.count))
        }
        return entries.sorted { $0.backupID < $1.backupID }
    }
}