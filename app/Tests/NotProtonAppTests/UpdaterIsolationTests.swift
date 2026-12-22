import Foundation
import Testing

@testable import NotProtonApp

/// Issue #4 regression: the inherited upstream Sparkle update path must stay
/// disabled — no feed, no signing key, no active check, no menu item.
@Suite("Updater isolation")
struct UpdaterIsolationTests {

    private static func repoRoot() -> URL {
        URL(filePath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private static func read(_ relative: String) throws -> String {
        try String(contentsOf: repoRoot().appending(path: relative), encoding: .utf8)
    }

    @Test("Info.plist carries no upstream update feed or key")
    func plistHasNoUpstreamUpdateKeys() throws {
        let data = try Data(contentsOf: Self.repoRoot().appending(path: "app/Info.plist"))
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        let dict = try #require(plist as? [String: Any])
        #expect(dict["SUFeedURL"] == nil)
        #expect(dict["SUPublicEDKey"] == nil)
    }

    @Test("AppUpdater runs no Sparkle check")
    func updaterHasNoSparkleCheck() throws {
        let src = try Self.read("app/Sources/NotProtonApp/Support/AppUpdater.swift")
        #expect(!src.contains("checkForUpdates("))
        #expect(!src.contains("import Sparkle"))
        #expect(!src.contains("startingUpdater: true"))
    }

    @Test("Update menu item is hidden")
    func noUpdateMenuItem() throws {
        let src = try Self.read("app/Sources/NotProtonApp/App.swift")
        #expect(!src.contains("Check for Updates"))
    }

    // Packaged-app checks. ISOTOPE_PACKAGED_APP points at the built .app;
    // the controls point at a Sparkle-carrying and a Sparkle-free bundle.
    private static func env(_ name: String) -> String? {
        let v = ProcessInfo.processInfo.environment[name]
        return v?.isEmpty == false ? v : nil
    }

    private static func bundleExecutable(_ app: String) throws -> String {
        let keys = try Self.plistKeys(app)
        return try #require(keys["CFBundleExecutable"] as? String)
    }

    private static func hasSparkleFramework(_ app: String) -> Bool {
        FileManager.default.fileExists(atPath:
            app + "/Contents/Frameworks/Sparkle.framework")
    }

    private static func linksSparkle(_ app: String) throws -> Bool {
        let exeName = try Self.bundleExecutable(app)
        let exe = app + "/Contents/MacOS/" + exeName
        let p = Process()
        p.executableURL = URL(filePath: "/usr/bin/otool")
        p.arguments = ["-L", exe]
        let pipe = Pipe()
        p.standardOutput = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        try #require(p.terminationStatus == 0, "otool failed for \(exe)")
        let output = try #require(String(data: data, encoding: .utf8))
        try #require(output.contains("compatibility version"), "No linked libraries reported for \(exe)")
        return output.contains("Sparkle.framework/")
    }

    private static func plistKeys(_ app: String) throws -> [String: Any] {
        let data = try Data(contentsOf: URL(filePath: app + "/Contents/Info.plist"))
        return (try PropertyListSerialization.propertyList(from: data, format: nil)
                as? [String: Any]) ?? [:]
    }

    @Test("Packaged app carries no Sparkle framework, linkage or feed keys",
          .disabled(if: Self.env("ISOTOPE_PACKAGED_APP") == nil))
    func packagedAppHasNoSparkle() throws {
        let app = try #require(Self.env("ISOTOPE_PACKAGED_APP"))
        #expect(!Self.hasSparkleFramework(app),
                "the bundle ships no Sparkle.framework")
        #expect(try !Self.linksSparkle(app),
                "the executable links no Sparkle")
        let keys = try Self.plistKeys(app)
        #expect(keys["SUFeedURL"] == nil)
        #expect(keys["SUPublicEDKey"] == nil)
        #expect(keys["SUEnableAutomaticChecks"] == nil)
    }

    @Test("Controls: a Sparkle bundle fails and a free bundle passes",
          .disabled(if: Self.env("ISOTOPE_SCOPE_APP") == nil
                     || Self.env("ISOTOPE_NOUPDATER_APP") == nil))
    func packagedControls() throws {
        let scope = try #require(Self.env("ISOTOPE_SCOPE_APP"))
        let free = try #require(Self.env("ISOTOPE_NOUPDATER_APP"))
        #expect(Self.hasSparkleFramework(scope),
                "the negative control really carries Sparkle")
        #expect(try Self.linksSparkle(scope),
                "the negative control's executable links Sparkle")
        #expect(!Self.hasSparkleFramework(free),
                "the positive control carries no Sparkle")
        #expect(try !Self.linksSparkle(free),
                "the positive control's executable links no Sparkle")
    }
}