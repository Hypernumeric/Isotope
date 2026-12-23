import Foundation
import Testing

@testable import NotProtonApp

@Suite("Graphics backends")
struct GraphicsBackendsTests {

    private static let dxvk = try! #require(GraphicsBackends.layers.first { $0.id == "dxvk" })

    private var scratch: URL {
        if let path = ProcessInfo.processInfo.environment["TMPDIR"] { return URL(filePath: path) }
        return FileManager.default.temporaryDirectory
    }

    @Test("The conf tells the panel where the layer is staged")
    func confText() {
        let conf = GraphicsBackends.conf(for: Self.dxvk)

        // The panel refuses a key that is not NOTPROTON_ plus capitals, and skips the file.
        #expect(conf.contains("key = NOTPROTON_DXVK"))
        #expect(conf.contains("label = DXVK"))
        #expect(conf.contains("section = dev"))
        #expect(conf.contains("stage = Library/Application Support/notproton/plugins/dxvk"))
        #expect(conf.contains("overrides = d3d10core=n,b;d3d11=n,b"))
        #expect(conf.contains("requires = Library/Application Support/notproton/plugins/dxvk/d3d11.dll"))
    }

    @Test("Every key is one the panel accepts")
    func keysAreAccepted() {
        for layer in GraphicsBackends.layers {
            let key = GraphicsBackends.conf(for: layer)
                .split(separator: "\n")
                .first { $0.hasPrefix("key = ") }?
                .dropFirst("key = ".count) ?? ""
            #expect(key.hasPrefix("NOTPROTON_"))
            #expect(key.dropFirst("NOTPROTON_".count).allSatisfy { $0.isUppercase || $0.isNumber || $0 == "_" })
        }
    }

    @MainActor
    @Test("A well-formed but substituted DXVK archive never reaches plugin installation")
    func rejectsUnverifiedDXVK() async throws {
        let root = try fixture(app: "launch")
        defer { try? FileManager.default.removeItem(at: root) }
        let plugins = root.appending(path: "plugins")
        let dll = plugins.appending(path: "dxvk/d3d11.dll")
        try FileManager.default.createDirectory(at: dll.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("original".utf8).write(to: dll)
        let backends = GraphicsBackends(plugins: plugins, runners: root.appending(path: "runners"), temporaryDirectory: root)
        let error = await #expect(throws: (any Error).self) {
            try await backends.installDownloaded(Self.dxvk, archive: root.appending(path: "layer.tgz"))
        }
        #expect(error?.localizedDescription.contains("SHA-256") == true)
        #expect(try Data(contentsOf: dll) == Data("original".utf8))
        #expect(!FileManager.default.fileExists(atPath: plugins.appending(path: "dxvk.conf").path))
    }

    @MainActor
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ISOTOPE_DXVK_ARCHIVE"] != nil))
    func genuineDXVKArchive() async throws {
        let archive = try #require(ProcessInfo.processInfo.environment["ISOTOPE_DXVK_ARCHIVE"])
        let root = try scratchDirectory("dxvk")
        defer { try? FileManager.default.removeItem(at: root) }
        let plugins = root.appending(path: "plugins")
        let backends = GraphicsBackends(plugins: plugins, runners: root.appending(path: "runners"), temporaryDirectory: root)
        try await backends.installDownloaded(Self.dxvk, archive: URL(filePath: archive))
        let expected = ["d3d10core.dll": "0fa08bba860c63e3abeeabfc96d0e7aa327411a975f8f23d2dc63594ef5f796e",
                        "d3d11.dll": "0ff0b0835dde29556bd01dfce7b1ae348d7f229cb1e1a37cc71ea1a028beeca4"]
        for (name, hash) in expected {
            #expect(try Digest.sha256(of: plugins.appending(path: "dxvk/\(name)")) == hash)
        }
        #expect(GraphicsBackends.installed(plugins: plugins) == ["dxvk"])
    }

    @Test("Graphics setup refuses an occupied DLL directory without deleting its contents")
    @MainActor
    func preservesOccupiedDLLDirectory() throws {
        let root = try fixture(app: "launch")
        defer { try? FileManager.default.removeItem(at: root) }
        let plugins = root.appending(path: "plugins")
        let occupied = plugins.appending(path: "dxvk/d3d11.dll")
        try FileManager.default.createDirectory(at: occupied, withIntermediateDirectories: true)
        let marker = occupied.appending(path: "mine")
        try Data("keep".utf8).write(to: marker)
        let backends = GraphicsBackends(plugins: plugins, runners: root.appending(path: "runners"), temporaryDirectory: root)
        let error = #expect(throws: (any Error).self) { try backends.place(Self.dxvk, archive: root.appending(path: "layer.tgz")) }
        #expect(error?.localizedDescription.contains("d3d11.dll") == true)
        #expect(try Data(contentsOf: marker) == Data("keep".utf8))
        #expect(!FileManager.default.fileExists(atPath: plugins.appending(path: "dxvk.conf").path))
    }

    @MainActor
    @Test("An archive is unpacked into the plugin folder with its conf")
    func stagesLayer() async throws {
        let root = try fixture(app: "launch")
        defer { try? FileManager.default.removeItem(at: root) }

        let backends = GraphicsBackends(plugins: root.appending(path: "plugins"), runners: root.appending(path: "runners"), temporaryDirectory: root)
        let archive = root.appending(path: "layer.tgz")
        let layer = Self.dxvk
        let fixture = GraphicsLayer(id: layer.id, title: layer.title, summary: layer.summary, note: layer.note,
            url: layer.url, sha256: try Digest.sha256(of: archive), dllFolder: layer.dllFolder,
            unixLibrary: layer.unixLibrary, overrides: layer.overrides, requires: layer.requires)
        try await backends.installDownloaded(fixture, archive: archive)

        let plugins = root.appending(path: "plugins")
        #expect(FileManager.default.fileExists(atPath: plugins.appending(path: "dxvk/d3d11.dll").path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: plugins.appending(path: "dxvk.conf").path(percentEncoded: false)))
        #expect(GraphicsBackends.installed(plugins: plugins) == ["dxvk"])
    }

    @MainActor
    @Test func reportsStaleDXMTVariant() async throws {
        let root = try fixture(app: "launch")
        defer { try? FileManager.default.removeItem(at: root) }
        let version = root.appending(path: "variants/winehq-staging-11.18/dxmt-v0.80")
        try FileManager.default.createDirectory(at: version, withIntermediateDirectories: true)
        let archive = root.appending(path: "layer.tgz")
        let layer = GraphicsLayer(id: "dxmt", title: "DXMT", summary: "", note: nil, url: archive,
            sha256: try Digest.sha256(of: archive), dllFolder: "x86_64-windows", unixLibrary: nil,
            overrides: "", requires: "d3d11.dll")
        let backends = GraphicsBackends(plugins: root.appending(path: "plugins"),
            runners: root.appending(path: "runners"), temporaryDirectory: root)
        let error = await #expect(throws: StepFailure.self) { try await backends.installDownloaded(layer, archive: archive) }
        #expect(error?.detail.contains(version.path) == true)
    }

    @MainActor
    @Test("A conf that is already there is left alone")
    func keepsEditedConf() throws {
        let root = try fixture(app: "launch")
        defer { try? FileManager.default.removeItem(at: root) }
        let plugins = root.appending(path: "plugins")
        try FileManager.default.createDirectory(at: plugins, withIntermediateDirectories: true)
        let conf = plugins.appending(path: "dxvk.conf")
        try "key = NOTPROTON_DXVK\nlabel = Mine\n".write(to: conf, atomically: true, encoding: .utf8)

        let backends = GraphicsBackends(plugins: plugins, runners: root.appending(path: "runners"), temporaryDirectory: root)
        try backends.place(Self.dxvk, archive: root.appending(path: "layer.tgz"))

        #expect(try String(contentsOf: conf, encoding: .utf8) == "key = NOTPROTON_DXVK\nlabel = Mine\n")
    }

    @MainActor
    @Test("DXMT's library goes into each x86_64 runner that has one")
    func copiesRunnerLibrary() throws {
        let root = try fixture(app: "launch")
        defer { try? FileManager.default.removeItem(at: root) }
        let runners = root.appending(path: "runners")
        let unix = runners.appending(path: "crossover-11.18/CrossOver/lib/wine/x86_64-unix")
        let arm = runners.appending(path: "crossover-11.18/CrossOver/lib/wine/aarch64-unix")
        try FileManager.default.createDirectory(at: unix, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: arm, withIntermediateDirectories: true)

        let dxmt = try #require(GraphicsBackends.layers.first { $0.id == "dxmt" })
        let backends = GraphicsBackends(plugins: root.appending(path: "plugins"), runners: runners, temporaryDirectory: root)
        try backends.place(dxmt, archive: root.appending(path: "layer.tgz"))

        #expect(FileManager.default.fileExists(atPath: unix.appending(path: "winemetal.so").path(percentEncoded: false)))
        #expect(
            !FileManager.default.fileExists(
                atPath: arm.appending(path: "winemetal.so").path(percentEncoded: false)))
    }

    @MainActor
    @Test("Library placement skips linked runner directories")
    func linkedRunner() throws {
        let root = try fixture(app: "launch")
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let runners = root.appending(path: "runners")
        let wine = runners.appending(path: "test/CrossOver/lib/wine")
        let outside = root.appending(path: "outside")
        try fm.createDirectory(at: wine, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: wine.appending(path: "x86_64-unix"), withDestinationURL: outside)
        let dxmt = try #require(GraphicsBackends.layers.first { $0.id == "dxmt" })
        let backends = GraphicsBackends(plugins: root.appending(path: "plugins"), runners: runners, temporaryDirectory: root)
        try backends.place(dxmt, archive: root.appending(path: "layer.tgz"))
        #expect(try fm.contentsOfDirectory(atPath: outside.path).isEmpty)
    }

    @MainActor
    @Test("Substituted and missing DXMT archives leave the plugin and runner untouched")
    func rejectsUnverifiedDXMT() async throws {
        let root = try fixture(app: "launch")
        defer { try? FileManager.default.removeItem(at: root) }
        let plugins = root.appending(path: "plugins")
        let runners = root.appending(path: "runners")
        let dll = plugins.appending(path: "dxmt/d3d11.dll")
        let library = runners.appending(path: "test/CrossOver/lib/wine/x86_64-unix/winemetal.so")
        for file in [dll, library] {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("original".utf8).write(to: file)
        }
        let dxmt = try #require(GraphicsBackends.layers.first { $0.id == "dxmt" })
        let backends = GraphicsBackends(plugins: plugins, runners: runners, temporaryDirectory: root)
        for name in ["layer.tgz", "missing.tgz"] {
            do {
                try await backends.installDownloaded(dxmt, archive: root.appending(path: name))
                Issue.record("Accepted \(name)")
            } catch {
                if name == "layer.tgz" { #expect(error.localizedDescription.contains("SHA-256")) }
                else { #expect(error is CocoaError) }
            }
            #expect(try Data(contentsOf: dll) == Data("original".utf8))
            #expect(try Data(contentsOf: library) == Data("original".utf8))
            #expect(!FileManager.default.fileExists(atPath: plugins.appending(path: "dxmt.conf").path))
        }
    }

    @MainActor
    @Test("The published DXMT v0.80 builtin archive installs its x64 DLLs and runner library",
          .enabled(if: ProcessInfo.processInfo.environment["ISOTOPE_DXMT_ARCHIVE"] != nil))
    func genuineDXMTArchive() async throws {
        let archive = try #require(ProcessInfo.processInfo.environment["ISOTOPE_DXMT_ARCHIVE"])
        let dxmt = try #require(GraphicsBackends.layers.first { $0.id == "dxmt" })
        let root = scratch.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let plugins = root.appending(path: "plugins")
        let runners = root.appending(path: "runners")
        let unix = runners.appending(path: "test/CrossOver/lib/wine/x86_64-unix")
        try FileManager.default.createDirectory(at: unix, withIntermediateDirectories: true)
        let backends = GraphicsBackends(plugins: plugins, runners: runners, temporaryDirectory: root)
        try await backends.installDownloaded(dxmt, archive: URL(filePath: archive))

        for (name, size) in ["d3d10core.dll": 1531476, "d3d11.dll": 5350886, "dxgi.dll": 1890058,
                             "winemetal.dll": 73478, "nvapi64.dll": 1905830, "nvngx.dll": 1579890] {
            let file = plugins.appending(path: "dxmt/\(name)")
            #expect(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == size)
        }
        let library = unix.appending(path: "winemetal.so")
        #expect(try library.resourceValues(forKeys: [.fileSizeKey]).fileSize == 31805040)
        #expect(GraphicsBackends.installed(plugins: plugins) == ["dxmt"])
    }

    @Test("An archive without the expected folder is refused")
    @MainActor
    func refusesWrongArchive() throws {
        let root = try fixture(app: "launch")
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = scratch.appending(path: "np-empty-\(UUID().uuidString).tgz")
        defer { try? FileManager.default.removeItem(at: archive) }
        let archiveAt = archive.path(percentEncoded: false)
        let rootAt = root.path(percentEncoded: false)
        let tar = try Shell.run("/usr/bin/tar", ["-czf", archiveAt, "-C", rootAt, "launch"])
        try #require(tar.succeeded)

        let backends = GraphicsBackends(plugins: root.appending(path: "plugins"), runners: root.appending(path: "runners"), temporaryDirectory: root)
        #expect(throws: (any Error).self) { try backends.place(Self.dxvk, archive: archive) }
    }

    // An archive shaped like the release's: <anything>/x64/*.dll and <anything>/x86_64-unix/winemetal.so.
    private func fixture(app: String) throws -> URL {
        let root = scratch.appending(path: "np-layer-\(UUID().uuidString)")
        let source = root.appending(path: "source/payload")
        try FileManager.default.createDirectory(at: root.appending(path: app), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: source.appending(path: "x64"), withIntermediateDirectories: true)
        try Data("dll".utf8).write(to: source.appending(path: "x64/d3d11.dll"))
        try FileManager.default.createDirectory(
            at: source.appending(path: "x86_64-windows"), withIntermediateDirectories: true)
        try Data("dll".utf8).write(to: source.appending(path: "x86_64-windows/d3d11.dll"))
        try FileManager.default.createDirectory(
            at: source.appending(path: "x86_64-unix"), withIntermediateDirectories: true)
        try Data("so".utf8).write(to: source.appending(path: "x86_64-unix/winemetal.so"))

        let archive = root.appending(path: "layer.tgz").path(percentEncoded: false)
        let sourceAt = root.appending(path: "source").path(percentEncoded: false)
        let tar = try Shell.run("/usr/bin/tar", ["-czf", archive, "-C", sourceAt, "payload"])
        try #require(tar.succeeded)
        return root
    }
}
