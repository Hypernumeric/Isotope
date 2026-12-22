import Testing
import Foundation
@testable import NotProtonApp

@Suite("Profile bootstrap")
struct ProfileBootstrapTests {
    private static let defaults = Data("{\"schema\": 1, \"games\": []}".utf8)
    private static let withGame = Data("{\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}".utf8)

    private func makeDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("profile-bootstrap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func defaultsURL(_ dir: URL) throws -> URL {
        let url = dir.appendingPathComponent("bundled-defaults.json")
        try Self.defaults.write(to: url)
        return url
    }

    @Test("Missing profile in missing storage directory is initialized")
    func initializesMissing() throws {
        let dir = try makeDir()
        let store = ProfileStore(directory: dir.appendingPathComponent("storage"))
        let bootstrap = ProfileBootstrap(store: store, bundledDefault: try defaultsURL(dir))
        try bootstrap.initialize()
        #expect(try store.current() == Self.defaults)
    }

    @Test("Existing user profile is never overwritten")
    func preservesExisting() throws {
        let dir = try makeDir()
        try Self.withGame.write(to: dir.appendingPathComponent("games.json"))
        let store = ProfileStore(directory: dir)
        try ProfileBootstrap(store: store, bundledDefault: try defaultsURL(dir)).initialize()
        #expect(try store.current() == Self.withGame)
    }

    @Test("Corrupted existing profile is rejected without reset")
    func corruptedExisting() throws {
        let dir = try makeDir()
        try Data("not json".utf8).write(to: dir.appendingPathComponent("games.json"))
        let store = ProfileStore(directory: dir)
        do {
            try ProfileBootstrap(store: store, bundledDefault: try defaultsURL(dir)).initialize()
            Issue.record("corrupted existing accepted")
        } catch let error as ProfileBootstrapError {
            #expect(error == .corruptedExisting)
        }
        #expect(try store.current() == Data("not json".utf8))
    }

    @Test("Symlinked destination, dangling link and symlinked directory are rejected")
    func symlinks() throws {
        let dir = try makeDir()
        let real = dir.appendingPathComponent("real.json")
        try Self.defaults.write(to: real)
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("games.json"),
                                                  withDestinationURL: real)
        let store = ProfileStore(directory: dir)
        do {
            try ProfileBootstrap(store: store, bundledDefault: try defaultsURL(dir)).initialize()
            Issue.record("symlink accepted")
        } catch let error as ProfileBootstrapError {
            #expect(error == .symlinkDestination)
        }
        try FileManager.default.removeItem(at: dir.appendingPathComponent("games.json"))
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("games.json"),
                                                  withDestinationURL: dir.appendingPathComponent("nowhere.json"))
        do {
            try ProfileBootstrap(store: store, bundledDefault: try defaultsURL(dir)).initialize()
            Issue.record("dangling link accepted")
        } catch let error as ProfileBootstrapError {
            #expect(error == .symlinkDestination)
        }
        try FileManager.default.removeItem(at: dir.appendingPathComponent("games.json"))
        let linkDir = dir.appendingPathComponent("linkdir")
        try FileManager.default.createSymbolicLink(at: linkDir, withDestinationURL: dir)
        do {
            try ProfileBootstrap(store: ProfileStore(directory: linkDir),
                                 bundledDefault: try defaultsURL(dir)).initialize()
            Issue.record("symlinked directory accepted")
        } catch let error as ProfileBootstrapError {
            #expect(error == .symlinkDestination)
        }
    }

    @Test("Simultaneous first-time initialization publishes exactly one profile")
    func simultaneous() throws {
        let dir = try makeDir()
        let store = ProfileStore(directory: dir.appendingPathComponent("fresh"))
        let defaults = try defaultsURL(dir)
        let alternate = dir.appendingPathComponent("alternate.json")
        try Self.withGame.write(to: alternate)
        DispatchQueue.concurrentPerform(iterations: 4) { index in
            do {
                try ProfileBootstrap(store: store, bundledDefault: index.isMultiple(of: 2) ? defaults : alternate).initialize()
            } catch { Issue.record("initializer \(index): \(error)") }
        }
        let winner = try store.current()
        #expect(winner == Self.defaults || winner == Self.withGame)
        try ProfileBootstrap(store: store, bundledDefault: winner == Self.defaults ? alternate : defaults).initialize()
        #expect(try store.current() == winner)
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.directory.path) == ["games.json"])
    }

    @Test("Malformed bundled defaults create no profile")
    func malformedDefaults() throws {
        let dir = try makeDir()
        let bad = dir.appendingPathComponent("bad-defaults.json")
        try Data("{\"schema\": 2, \"games\": []}".utf8).write(to: bad)
        let store = ProfileStore(directory: dir)
        do {
            try ProfileBootstrap(store: store, bundledDefault: bad).initialize()
            Issue.record("malformed defaults accepted")
        } catch let error as ProfileBootstrapError {
            #expect(error == .invalidBundledDefaults)
        }
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("games.json").path))
    }
}