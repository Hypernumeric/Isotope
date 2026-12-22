import Foundation
import Darwin

// Issue #3J: isolated profile-store bootstrap. Injected storage and bundled
// defaults; defaults validated with the shared schema; missing storage
// directories created; missing profiles published atomically with
// no-overwrite semantics; symlinked destinations, dangling links and
// symlinked storage directories rejected; corrupted existing profiles
// rejected without reset; concurrent first-time initialization safe.
enum ProfileBootstrapError: Error, Equatable {
    case symlinkDestination
    case corruptedExisting
    case invalidBundledDefaults
}

struct ProfileBootstrap {
    let store: ProfileStore
    let bundledDefault: URL

    private func exists(_ url: URL, kind: mode_t) throws -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            if errno == ENOENT { return false }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let type = info.st_mode & S_IFMT
        if type == S_IFLNK { throw ProfileBootstrapError.symlinkDestination }
        guard type == kind else { throw ProfileBootstrapError.corruptedExisting }
        return true
    }

    private func validateExisting() throws {
        let existing = try store.current()
        do { _ = try GameProfiles.parse(existing) }
        catch { throw ProfileBootstrapError.corruptedExisting }
    }

    func initialize() throws {
        let defaults = try Data(contentsOf: bundledDefault)
        do { _ = try GameProfiles.parse(defaults) }
        catch { throw ProfileBootstrapError.invalidBundledDefaults }
        let folder = store.directory
        if try !exists(folder, kind: S_IFDIR) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard try exists(folder, kind: S_IFDIR) else { throw POSIXError(.ENOENT) }
        }
        let target = folder.appendingPathComponent("games.json")
        if try exists(target, kind: S_IFREG) { return try validateExisting() }
        let temp = folder.appendingPathComponent(".games.json.\(UUID().uuidString).tmp")
        try defaults.write(to: temp, options: .withoutOverwriting)
        // Another initializer or a user edit can win between inspection and publish.
        if renamex_np(temp.path, target.path, UInt32(RENAME_EXCL)) != 0 {
            let code = errno
            try? FileManager.default.removeItem(at: temp)
            guard code == EEXIST, try exists(target, kind: S_IFREG) else {
                throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
            }
            try validateExisting()
        }
    }
}
