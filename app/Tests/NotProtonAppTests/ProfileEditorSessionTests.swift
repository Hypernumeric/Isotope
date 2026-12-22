import Testing
import Foundation
@testable import NotProtonApp

@Suite("Profile editor session")
@MainActor
struct ProfileEditorSessionTests {
    private static let empty = Data("{\"schema\": 1, \"games\": []}".utf8)
    private static let one = Data("{\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}".utf8)

    @Test func activationRequiresSeparateConsent() throws {
        let dir = try makeDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ProfileStore(directory: dir)
        let launcher = try makeLauncher(in: dir)
        let session = ProfileEditorSession(store: store, bundledDefault: dir.appendingPathComponent("bundled-defaults.json"),
                                           launcherFiles: { [launcher] })
        session.start()
        #expect(try store.activeRouting() == nil)
        session.activate(displayed: Self.empty, approved: false)
        #expect(try store.activeRouting() == nil)
        try Self.one.write(to: dir.appendingPathComponent("games.json"))
        session.activate(displayed: Self.empty, approved: true)
        #expect(try store.activeRouting() == nil)
        #expect(session.activationError != nil)
        session.refresh()
        session.activate(displayed: Self.one, approved: true)
        #expect(try store.activeRouting() == Data("1\twinehq-staging-11.18\t-\t-\t-".utf8))
        #expect(session.routingMatchesSaved)
        try Self.empty.write(to: dir.appendingPathComponent("games.json"))
        session.refresh()
        #expect(!session.routingMatchesSaved)
        session.activate(displayed: Self.one, approved: true)
        #expect(session.activationError != nil)
        #expect(try store.activeRouting()?.isEmpty == false)
        session.activate(displayed: Self.empty, approved: true)
        #expect(try store.activeRouting() == Data())
    }

    @Test func activationRechecksRemovedLauncher() throws {
        let dir = try makeDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let launcher = try makeLauncher(in: dir)
        let session = ProfileEditorSession(store: ProfileStore(directory: dir),
                                           bundledDefault: dir.appendingPathComponent("bundled-defaults.json"),
                                           launcherFiles: { [launcher] })
        session.start()
        try Self.one.write(to: dir.appendingPathComponent("games.json"))
        session.refresh()
        try #require(session.launcherReady)
        try #require(session.document == Self.one)
        try FileManager.default.removeItem(at: launcher.destination)
        session.activate(displayed: Self.one, approved: true)
        #expect(try session.store.activeRouting() == nil)
        #expect(!session.launcherReady)
        #expect(session.activationError != nil)
    }

    @Test func activationRechecksReplacedLauncher() throws {
        let dir = try makeDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let launcher = try makeLauncher(in: dir)
        let session = ProfileEditorSession(store: ProfileStore(directory: dir),
                                           bundledDefault: dir.appendingPathComponent("bundled-defaults.json"),
                                           launcherFiles: { [launcher] })
        session.start()
        try Self.one.write(to: dir.appendingPathComponent("games.json"))
        session.refresh()
        try #require(session.launcherReady)
        try #require(session.document == Self.one)
        try Data("#!/bin/sh\nstale\n".utf8).write(to: launcher.destination)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launcher.destination.path)
        session.activate(displayed: Self.one, approved: true)
        #expect(try session.store.activeRouting() == nil)
        #expect(!session.launcherReady)
        #expect(session.activationError != nil)
    }

    private func makeLauncher(in dir: URL) throws -> DeploymentContent.File {
        let source = dir.appending(path: "payload-run")
        let destination = dir.appending(path: "compatibilitytools.d/notproton-winehq-staging-11.18/run")
        try Data("#!/bin/sh\ncurrent\n".utf8).write(to: source)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data("#!/bin/sh\ncurrent\n".utf8).write(to: destination)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
        return DeploymentContent.File(source: source, destination: destination,
                                      name: "notproton-winehq-staging-11.18/run", executable: true)
    }

    private func makeDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("profile-session-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let defaults = dir.appendingPathComponent("bundled-defaults.json")
        try Self.empty.write(to: defaults)
        return dir
    }

    @Test("Start bootstraps and loads document and catalogue")
    func startLoads() throws {
        let dir = try makeDir()
        let store = ProfileStore(directory: dir)
        let session = ProfileEditorSession(store: store, bundledDefault: dir.appendingPathComponent("bundled-defaults.json"))
        session.start()
        #expect(session.lastError == nil)
        #expect(session.document == Self.empty)
        #expect(session.entries.isEmpty)
    }

    @Test("Initialization failure surfaces without resetting user data")
    func initFailure() throws {
        let dir = try makeDir()
        try Data("corrupt".utf8).write(to: dir.appendingPathComponent("games.json"))
        let store = ProfileStore(directory: dir)
        let session = ProfileEditorSession(store: store, bundledDefault: dir.appendingPathComponent("bundled-defaults.json"))
        session.start()
        #expect(session.lastError?.hasPrefix("initialization:") == true)
        #expect(try store.current() == Data("corrupt".utf8))
    }

    @Test("Successful save refreshes document and catalogue")
    func saveRefreshes() throws {
        let dir = try makeDir()
        let store = ProfileStore(directory: dir)
        let session = ProfileEditorSession(store: store, bundledDefault: dir.appendingPathComponent("bundled-defaults.json"))
        session.start()
        session.submit(Data("{\"kind\": \"preview\", \"proposed\": {\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}}".utf8))
        let id = session.reviewModel.pendingReviewID!
        session.confirm(reviewID: id, consent: .init(reviewID: id, approved: true))
        let saved = try JSONSerialization.jsonObject(with: session.document ?? Data()) as? NSDictionary
        let expected = try JSONSerialization.jsonObject(with: Self.one) as? NSDictionary
        #expect(saved == expected)
        #expect(session.entries.count == 1)
        #expect(session.entries.first?.profileCount == 0)
    }

    @Test("Corrupted document surfaces a validation error without publishing")
    func corruptedDocument() throws {
        let dir = try makeDir()
        let store = ProfileStore(directory: dir)
        let session = ProfileEditorSession(store: store, bundledDefault: dir.appendingPathComponent("bundled-defaults.json"))
        session.start()
        try Data("corrupt".utf8).write(to: dir.appendingPathComponent("games.json"))
        session.refresh()
        #expect(session.lastError?.hasPrefix("refresh:") == true)
        #expect(session.document == Self.empty)
    }

    @Test("Catalogue failure publishes neither document nor entries")
    func catalogueFailure() throws {
        let dir = try makeDir()
        let store = ProfileStore(directory: dir)
        let session = ProfileEditorSession(store: store, bundledDefault: dir.appendingPathComponent("bundled-defaults.json"))
        session.start()
        try Self.empty.write(to: dir.appendingPathComponent("backups"))
        try Self.one.write(to: dir.appendingPathComponent("games.json"))
        session.refresh()
        #expect(session.lastError?.hasPrefix("refresh:") == true)
        #expect(session.document == Self.empty)
        #expect(session.entries.isEmpty)
    }

    @Test("External document change invalidates the pending review")
    func externalChangeInvalidates() throws {
        let dir = try makeDir()
        let store = ProfileStore(directory: dir)
        let session = ProfileEditorSession(store: store, bundledDefault: dir.appendingPathComponent("bundled-defaults.json"))
        session.start()
        session.submit(Data("{\"kind\": \"preview\", \"proposed\": {\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}}".utf8))
        #expect(session.reviewModel.pendingReviewID != nil)
        try Self.one.write(to: dir.appendingPathComponent("games.json"))
        session.refresh()
        #expect(session.reviewModel.pendingReviewID == nil)
        #expect(session.document == Self.one)
    }

    @Test("Successful rollback refreshes document and catalogue")
    func rollbackRefreshes() throws {
        let dir = try makeDir()
        let store = ProfileStore(directory: dir)
        let session = ProfileEditorSession(store: store, bundledDefault: dir.appendingPathComponent("bundled-defaults.json"))
        session.start()
        session.submit(Data("{\"kind\": \"preview\", \"proposed\": {\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}}".utf8))
        session.confirm(reviewID: session.reviewModel.pendingReviewID!,
                        consent: .init(reviewID: session.reviewModel.pendingReviewID!, approved: true))
        let backupID = session.entries.first!.backupID
        session.submit(Data("{\"kind\": \"rollback\", \"backupId\": \"\(backupID)\"}".utf8))
        session.confirm(reviewID: session.reviewModel.pendingReviewID!,
                        consent: .init(reviewID: session.reviewModel.pendingReviewID!, approved: true))
        #expect(session.document == Self.empty)
        #expect(session.entries.count == 2)
    }

    @Test("Never activates runtime settings")
    func noActivation() throws {
        let dir = try makeDir()
        let store = ProfileStore(directory: dir)
        let session = ProfileEditorSession(store: store, bundledDefault: dir.appendingPathComponent("bundled-defaults.json"))
        session.start()
        session.submit(Data("{\"kind\": \"preview\", \"proposed\": {\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}}".utf8))
        let id = session.reviewModel.pendingReviewID!
        session.confirm(reviewID: id, consent: .init(reviewID: id, approved: true))
        #expect(session.reviewModel.saveOutcome == .savedNotActivated)
    }
}