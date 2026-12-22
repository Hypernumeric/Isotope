import Testing
import Foundation
@testable import NotProtonApp

/// Regression baseline for the profile-activation status surfacing: the
/// status layer must distinguish missing, outdated, non-executable and
/// current WineHQ launchers using the existing deployment check.
@MainActor
@Suite struct LauncherStatusTests {
    private func fixture() throws -> (root: URL, source: URL, destination: URL) {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "launcher-status-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appending(path: "payload-run")
        try Data("#!/bin/sh\ncurrent\n".utf8).write(to: source)
        let destination = root.appending(path: "compatibilitytools.d/notproton-winehq/run")
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        return (root, source, destination)
    }

    private func file(_ f: (root: URL, source: URL, destination: URL)) -> DeploymentContent.File {
        DeploymentContent.File(source: f.source, destination: f.destination,
                               name: "notproton-winehq/run", executable: true)
    }

    @Test func missingLauncherIsNotCurrent() throws {
        let f = try fixture(); defer { try? FileManager.default.removeItem(at: f.root) }
        #expect(try file(f).matches() == false)
    }

    @Test func outdatedLauncherIsNotCurrent() throws {
        let f = try fixture(); defer { try? FileManager.default.removeItem(at: f.root) }
        try Data("#!/bin/sh\nstale\n".utf8).write(to: f.destination)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.destination.path)
        #expect(try file(f).matches() == false)
    }

    @Test func nonExecutableLauncherIsNotCurrent() throws {
        let f = try fixture(); defer { try? FileManager.default.removeItem(at: f.root) }
        try Data("#!/bin/sh\ncurrent\n".utf8).write(to: f.destination)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: f.destination.path)
        #expect(try file(f).matches() == false)
    }

    @Test func currentLauncherIsCurrent() throws {
        let f = try fixture(); defer { try? FileManager.default.removeItem(at: f.root) }
        try Data("#!/bin/sh\ncurrent\n".utf8).write(to: f.destination)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.destination.path)
        #expect(try file(f).matches() == true)
    }

    // MARK: - ProfileEditorSession.launcherReady

    private func session(in dir: URL, launcherFiles: @escaping () -> [DeploymentContent.File]) throws -> ProfileEditorSession {
        try Data("{\"schema\": 1, \"games\": []}".utf8).write(to: dir.appending(path: "bundled-defaults.json"))
        return ProfileEditorSession(store: ProfileStore(directory: dir),
                                    bundledDefault: dir.appending(path: "bundled-defaults.json"),
                                    launcherFiles: launcherFiles)
    }

    @Test func sessionLauncherReadyMissing() throws {
        let f = try fixture(); defer { try? FileManager.default.removeItem(at: f.root) }
        let s = try session(in: f.root, launcherFiles: { [self.file(f)] })
        s.start()
        s.refresh()
        try #require(s.lastError == nil)
        #expect(s.launcherReady == false)
    }

    @Test func sessionLauncherReadyOutdated() throws {
        let f = try fixture(); defer { try? FileManager.default.removeItem(at: f.root) }
        try Data("#!/bin/sh\nstale\n".utf8).write(to: f.destination)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.destination.path)
        let s = try session(in: f.root, launcherFiles: { [self.file(f)] })
        s.start()
        s.refresh()
        try #require(s.lastError == nil)
        #expect(s.launcherReady == false)
    }

    @Test func sessionLauncherReadyNonExecutable() throws {
        let f = try fixture(); defer { try? FileManager.default.removeItem(at: f.root) }
        try Data("#!/bin/sh\ncurrent\n".utf8).write(to: f.destination)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: f.destination.path)
        let s = try session(in: f.root, launcherFiles: { [self.file(f)] })
        s.start()
        s.refresh()
        try #require(s.lastError == nil)
        #expect(s.launcherReady == false)
    }

    @Test func sessionLauncherReadyCurrent() throws {
        let f = try fixture(); defer { try? FileManager.default.removeItem(at: f.root) }
        try Data("#!/bin/sh\ncurrent\n".utf8).write(to: f.destination)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.destination.path)
        let s = try session(in: f.root, launcherFiles: { [self.file(f)] })
        s.start()
        s.refresh()
        try #require(s.lastError == nil)
        #expect(s.launcherReady == true)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["ISOTOPE_PACKAGED_PAYLOAD"] != nil))
    func packagedSessionRequiresRegisteredConsumer() throws {
        let root = try scratchDirectory("profile-registration")
        defer { try? FileManager.default.removeItem(at: root) }
        let payload = URL(filePath: try #require(ProcessInfo.processInfo.environment["ISOTOPE_PACKAGED_PAYLOAD"]))
        let runners = root.appending(path: "runners")
        let tools = root.appending(path: "tools")
        let compat = root.appending(path: "compatibilitytools.d")
        let runner = SupportPaths.clonedRoot(forBuild: DXMTVariant.buildID, runners: runners)
        try FileManager.default.createDirectory(at: runner.appending(path: "lib/wine"), withIntermediateDirectories: true)
        let run = compat.appending(path: "notproton-\(DXMTVariant.buildID)/run")
        try atomicReplace(run, from: payload.appending(path: "run"), step: "test")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: run.path)
        let session = try #require(ProfileEditorSession.packaged(payload: payload, support: root, compatTools: compat))
        session.start()
        try #require(session.lastError == nil)
        #expect(!session.launcherReady)
        func register() throws {
            try CompatToolList.sync(runners: runners, bridge: root.appending(path: "bridge"), file: tools, compatTools: compat)
            session.refresh()
            try #require(session.launcherReady)
        }
        // Both launchers consume the same routes. Registration alone cannot
        // authorize activation when one is missing or stale.
        let official = compat.appending(path: "isotope-proton/run")
        try CompatToolList.sync(runners: runners, bridge: root.appending(path: "bridge"), file: tools, compatTools: compat)
        session.refresh()
        #expect(!session.launcherReady)
        try atomicReplace(official, from: payload.appending(path: "run"), step: "test")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: official.path)
        try FileManager.default.removeItem(at: run)
        session.refresh()
        #expect(!session.launcherReady)
        try atomicReplace(run, from: payload.appending(path: "run"), step: "test")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: run.path)
        try register()
        session.submit(Data(#"{"kind":"preview","proposed":{"schema":1,"games":[{"appid":7,"runner":"winehq-staging-11.18"}]}}"#.utf8))
        let id = try #require(session.reviewModel.pendingReviewID)
        session.confirm(reviewID: id, consent: .init(reviewID: id, approved: true))
        let saved = try #require(session.document)
        try #require(try session.store.activeRouting() == nil)
        // Run only the row reader extracted from the deployed script, never the launcher.
        let script = try String(contentsOf: run, encoding: .utf8)
        let start = try #require(script.range(of: "np_profile_rows() {"))
        let end = try #require(script.range(of: "\nNP_PROFILE_ROWS\n}", range: start.upperBound..<script.endIndex))
        let reader = "np_support=$1\n" + script[start.lowerBound..<end.upperBound] + "\nnp_profile_rows"
        func rows() throws -> String {
            let result = try Shell.run("/bin/sh", ["-c", reader, "read-routing", root.path])
            try #require(result.succeeded)
            return result.stdout
        }
        let defaults = try rows()
        try #require(defaults.contains("816090\t") && defaults.contains("2272360\t"))
        try FileManager.default.removeItem(at: tools)
        session.activate(displayed: saved, approved: true)
        #expect(!session.launcherReady)
        #expect(try session.store.activeRouting() == nil)
        #expect(try rows() == defaults)
        try register()
        session.activate(displayed: saved, approved: true)
        #expect(session.routingMatchesSaved)
        #expect(try rows() == "7\twinehq-staging-11.18\t-\t-\t-\n")
    }

    @Test func sessionLauncherReadyEmptyToolList() throws {
        let f = try fixture(); defer { try? FileManager.default.removeItem(at: f.root) }
        let s = try session(in: f.root, launcherFiles: { [] })
        s.start()
        s.refresh()
        try #require(s.lastError == nil)
        #expect(s.launcherReady == false)
    }
}