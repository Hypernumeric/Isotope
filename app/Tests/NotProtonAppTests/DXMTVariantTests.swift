import Foundation
import Testing

@testable import NotProtonApp

struct DXMTVariantTests {
    private let fm = FileManager.default
    private let id = "winehq-staging-11.18"
    private let dlls = ["d3d10core.dll", "d3d11.dll", "dxgi.dll", "winemetal.dll"]

    @Test(arguments: ["valid", "wrongBuild", "missingDriver", "missingMetal", "partial", "badDLL",
                      "badMetal", "badDriver", "linkedPlugin", "linkedTarget", "linkedParent", "escape",
                      "dangling", "occupied", "badClone", "badCache", "linkedCache", "badStockWithCache"])
    func localInputs(_ scenario: String) throws {
        let work = try scratchDirectory("dxmt")
        defer { try? fm.removeItem(at: work) }
        let runners = work.appending(path: "runners")
        let bridge = work.appending(path: "bridge")
        let bytes = Data("fixture".utf8)
        let hash = Digest.sha256(of: bytes)
        let build = RunnerBuild(bundleVersion: scenario == "wrongBuild" ? "winehq-11.18" : id,
            releaseVersion: "11.18", flavor: nil, loaderSHA256: hash, cleanNtdll: [:],
            patchedNtdll: [.x86_64Windows: hash, .i386Windows: hash])
        let stock = SupportPaths.clonedRoot(forBuild: build.id, runners: runners)
        let wine = stock.appending(path: "lib/wine")
        let plugin = work.appending(path: "plugins/dxmt")
        let version = work.appending(path: "variants/\(build.id)/dxmt-v0.80")
        let outside = work.appending(path: "outside")
        for folder in [bridge, plugin, outside, wine.appending(path: "x86_64-windows"),
                       wine.appending(path: "i386-windows"), wine.appending(path: "x86_64-unix")] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let clients = RunnerPatcher.windowsBuiltins + [(arch: "x86_64-unix", name: "lsteamclient.so")]
        for builtin in clients {
            try fm.createDirectory(at: bridge.appending(path: builtin.arch), withIntermediateDirectories: true)
            try bytes.write(to: bridge.appending(path: "\(builtin.arch)/\(builtin.name)"))
            try bytes.write(to: wine.appending(path: "\(builtin.arch)/\(builtin.name)"))
        }
        for arch in build.patchedNtdll.keys {
            try bytes.write(to: wine.appending(path: "\(arch.rawValue)/ntdll.dll"))
        }
        for name in dlls + ["nvapi64.dll"] { try bytes.write(to: plugin.appending(path: name)) }
        let mac = bridge.appending(path: "winemac-dxmt-11.18.so")
        let metal = wine.appending(path: "x86_64-unix/winemetal.so")
        let cache = work.appending(path: "plugins/dxmt-v0.80-winemetal.so")
        let dll = plugin.appending(path: "dxgi.dll")
        let loader = wine.appending(path: "x86_64-unix/wine")
        for file in [mac, metal, loader] { try bytes.write(to: file) }
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: loader.path)
        switch scenario {
        case "missingDriver": try fm.removeItem(at: mac)
        case "missingMetal": try fm.removeItem(at: metal)
        case "partial": try fm.removeItem(at: dll)
        case "badDLL": try Data().write(to: dll)
        case "badMetal": try Data().write(to: metal)
        case "badStockWithCache":
            try bytes.write(to: cache)
            try Data().write(to: metal)
        case "badCache":
            try fm.removeItem(at: metal)
            try Data().write(to: cache)
        case "linkedCache":
            try fm.removeItem(at: metal)
            try fm.createSymbolicLink(at: cache, withDestinationURL: mac)
        case "badDriver": try Data().write(to: mac)
        case "badClone": try Data().write(to: loader)
        case "linkedPlugin":
            try fm.removeItem(at: dll)
            try fm.createSymbolicLink(at: dll, withDestinationURL: mac)
        case "linkedTarget":
            try fm.createSymbolicLink(at: wine.appending(path: "x86_64-windows/dxgi.dll"), withDestinationURL: mac)
        case "linkedParent":
            try fm.createSymbolicLink(at: work.appending(path: "variants"), withDestinationURL: outside)
        case "escape": try fm.createSymbolicLink(at: stock.appending(path: "other"), withDestinationURL: outside)
        case "dangling": try fm.createSymbolicLink(atPath: stock.appending(path: "other").path, withDestinationPath: "../../../missing")
        case "occupied":
            try fm.createDirectory(at: version, withIntermediateDirectories: true)
            try bytes.write(to: version.appending(path: "mine"))
        default: break
        }
        let fixture = DXMTVariant(dlls: Dictionary(uniqueKeysWithValues: dlls.map { ($0, hash) }), metal: hash, driver: hash)
        let created = (try? fixture.prepare(build, runners: runners, bridge: bridge)) ?? false
        #expect(created == (scenario == "valid"))
        let windows = version.appending(path: "CrossOver/lib/wine/x86_64-windows")
        #expect(fm.fileExists(atPath: windows.appending(path: "dxgi.dll").path) == (scenario == "valid"))
        #expect(!fm.fileExists(atPath: windows.appending(path: "nvapi64.dll").path))
        #expect(try fm.contentsOfDirectory(atPath: outside.path).isEmpty)
        if scenario == "occupied" { #expect(try Data(contentsOf: version.appending(path: "mine")) == bytes) }
        guard scenario == "valid" else { return }
        let installed = version.appending(path: "CrossOver/lib/wine")
        let mine = version.appending(path: "mine")
        try bytes.write(to: mine)
        func repeatSetup() throws -> Bool { try fixture.prepare(build, runners: runners, bridge: bridge) }
        #expect(try !repeatSetup())
        let sources = clients.map { bridge.appending(path: "\($0.arch)/\($0.name)") }
        let libraries = build.patchedNtdll.keys.map { installed.appending(path: "\($0.rawValue)/ntdll.dll") }
        for file in sources + libraries {
            try Data("changed".utf8).write(to: file)
            #expect(throws: StepFailure.self) { try repeatSetup() }
            #expect(try Data(contentsOf: file) == Data("changed".utf8))
            try bytes.write(to: file)
        }
        for path in [sources[0], sources[1].deletingLastPathComponent(), libraries[0], installed.appending(path: "i386-windows")] {
            let saved = work.appending(path: "saved")
            try fm.moveItem(at: path, to: saved)
            #expect(throws: StepFailure.self) { try repeatSetup() }
            try fm.createSymbolicLink(at: path, withDestinationURL: saved)
            #expect(throws: StepFailure.self) { try repeatSetup() }
            try fm.removeItem(at: path)
            try fm.moveItem(at: saved, to: path)
        }
        #expect(try !repeatSetup())
        #expect(try Data(contentsOf: mine) == bytes)
        #expect(try Data(contentsOf: loader) == bytes)

        // A package update is a separate boundary from create-only runner setup.
        let updated = Data("new bridge".utf8)
        let resources = work.appending(path: "resources")
        try fm.createDirectory(at: resources, withIntermediateDirectories: false)
        for entry in BridgePayload.entries { try updated.write(to: resources.appending(path: entry.resource)) }
        let payload = try BridgePayload.locate(root: resources)
        let client = installed.appending(path: "x86_64-unix/lsteamclient.so")
        let marker = version.appending(path: "CrossOver/unrelated")
        try bytes.write(to: marker)
        let parent = version.deletingLastPathComponent()
        func update(_ recorded: Bool = true, idle: () throws -> Void = {}) throws {
            try fixture.updateBridge(build, runners: runners, bridge: bridge, payload: payload,
                                     recorded: recorded, checkIdle: idle)
        }
        #expect(throws: StepFailure.self) { try update() } // unknown sibling
        try fm.removeItem(at: mine)
        #expect(throws: StepFailure.self) { try update(false) }
        try updated.write(to: client)
        #expect(throws: StepFailure.self) { try update() }
        try bytes.write(to: client)
        let old = work.appending(path: "previous")
        try fm.moveItem(at: version, to: old)
        try fm.createSymbolicLink(at: version, withDestinationURL: old)
        #expect(throws: StepFailure.self) { try update() }
        try fm.removeItem(at: version)
        try fm.moveItem(at: old, to: version)
        let escape = installed.appending(path: "escape")
        try fm.createSymbolicLink(at: escape, withDestinationURL: outside)
        #expect(throws: StepFailure.self) { try update() }
        try fm.removeItem(at: escape)
        enum Busy: Error { case runner }
        #expect(throws: Busy.self) { try update { throw Busy.runner } }
        #expect(try Data(contentsOf: client) == bytes)
        #expect(try fm.contentsOfDirectory(atPath: parent.path) == ["dxmt-v0.80"])
        try update()
        #expect(try Data(contentsOf: client) == updated)
        #expect(try Data(contentsOf: marker) == bytes)
        let installedNames = try fm.contentsOfDirectory(atPath: parent.path).sorted()
        #expect(installedNames.count == 2)
        let saved = try #require(installedNames.first { $0.hasPrefix("dxmt-v0.80.backup-") })
        #expect(try Data(contentsOf: parent.appending(path: "\(saved)/CrossOver/lib/wine/x86_64-unix/lsteamclient.so")) == bytes)
        // Simulate interruption immediately after exchange and before staging support.
        try update()
        _ = try BridgePayload.stage(located: payload, bridge: bridge)
        #expect(try fixture.current(version.appending(path: "CrossOver"), build: build, bridge: bridge))
        #expect(try fm.contentsOfDirectory(atPath: parent.path).sorted() == installedNames)
    }

    @Test func reportsStaleVariantAfterStockSetup() throws {
        let work = try scratchDirectory("stale")
        defer { try? fm.removeItem(at: work) }
        let runners = work.appending(path: "runners")
        let build = try #require(SupportedRunners.build(id: id))
        let stock = SupportPaths.clonedRoot(forBuild: id, runners: runners)
        let version = work.appending(path: "variants/\(id)/dxmt-v0.80")
        for dir in [stock.appending(path: "lib/wine"), version] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let script = work.appending(path: "run")
        try Data("#!/bin/sh\n".utf8).write(to: script)
        let error = #expect(throws: StepFailure.self) {
            try RunnerSetup.prepare(build, runners: runners, bridge: work.appending(path: "bridge"),
                toolList: work.appending(path: "tools"), compatTools: work.appending(path: "compat"),
                runScript: { script }, verify: { _, _ in }, stage: { _, _, _ in [] }, patch: { _, _, _ in .init() })
        }
        #expect(error?.detail.contains(version.path) == true)
        #expect(fm.isExecutableFile(atPath: work.appending(path: "compat/notproton-\(id)/run").path))
    }

    // Only the version labels are controlled by the test. Use actual package timestamps,
    // launcher bytes, clone, patching and destinations through the same entry as Status.
    @MainActor
    @Test(.enabled(if: PackagedFixture.archiveTestsRequested &&
                      ProcessInfo.processInfo.environment["ISOTOPE_PREVIOUS_PAYLOAD"] != nil))
    func packagedLauncherUpgrade() async throws {
        let env = ProcessInfo.processInfo.environment
        let current = try InstallPayload.locate(root: PackagedFixture.payload())
        let prior = try InstallPayload.locate(root: URL(filePath: #require(env["ISOTOPE_PREVIOUS_PAYLOAD"])))
        let oldBytes = try Data(contentsOf: prior.run)
        let newBytes = try Data(contentsOf: current.run)
        try #require(oldBytes != newBytes)
        let work = try scratchDirectory("launcher-upgrade")
        defer { try? fm.removeItem(at: work) }
        let version = work.appending(path: "dylib.version")
        let record = DeploymentContent.record(beside: version)
        let compat = work.appending(path: "compatibilitytools.d")
        let run = compat.appending(path: "notproton-\(id)/run")
        let app = work.appending(path: "Steam.app")
        let archive = URL(filePath: try #require(env["ISOTOPE_WINE_ARCHIVE"]))
        let builds = WineBuilds(installFolder: work.appending(path: "Applications"), temporaryDirectory: work)
        let download = try #require(WineBuilds.pinned.first { $0.id == id })
        let bundle = try await builds.unpack(archive, for: download)
        let install = CrossOverSource.inspect(bundle: bundle)
        let bridge = try BridgePayload.locate(root: current.run.deletingLastPathComponent().appending(path: "bridge"))
        _ = try BridgePayload.stage(located: bridge, bridge: work.appending(path: "bridge"))
        let lock = try DeploymentContent.acquireInstallationLock(in: work, steamFolder: nil)
        defer { lock.release() }
        func setup(_ payload: InstallPayload.Located, _ label: String, refusing: Bool = false) throws -> RunnerSetup.Outcome {
            try RunnerSetup.run(from: install, payload: payload, version: label, deployedVersion: version,
                                app: app, compatTools: compat, report: { _ in
                if refusing { Issue.record("refusal came after clone began") }
            })
        }
        try #require(try setup(prior, "1.0").launcherCreated)
        try #require(try Data(contentsOf: run) == oldBytes)
        #expect(!fm.fileExists(atPath: record.path))
        let full = DeploymentContent.Build(version: "1.0", builtAt: prior.builtAt,
                                           dylibHashes: try MachOBuild.hashesIgnoringSignature(of: prior.dylib))
        let original = try JSONEncoder().encode(full)
        try original.write(to: record)
        // Steam regenerates its tools from the installed dylib. A mismatched writer
        // must be updated first, even if the standalone launcher could be replaced.
        let writer = SupportPaths.Steam.deployedDylib(inBundle: app)
        try atomicReplace(writer, from: prior.dylib, step: "test")
        let mismatch = #expect(throws: StepFailure.self) { try setup(current, "2.0", refusing: true) }
        #expect(mismatch?.detail.contains(Pane.status.label) == true)
        #expect(try Data(contentsOf: run) == oldBytes)
        #expect(try setup(prior, "1.0").stagedNothing)
        try atomicReplace(writer, from: current.dylib, step: "test")
        try #require(try setup(current, "2.0").launcherCreated)
        try #require(try Data(contentsOf: run) == newBytes)
        let before = try fm.attributesOfItem(atPath: run.path)[.systemFileNumber] as? NSNumber
        #expect(try setup(current, "2.0").stagedNothing)
        let refusal = #expect(throws: StepFailure.self) { try setup(prior, "1.0", refusing: true) }
        #expect(refusal?.detail.contains("newer") == true)
        #expect(try Data(contentsOf: record) == original)
        #expect(try Data(contentsOf: run) == newBytes)
        #expect(fm.isExecutableFile(atPath: run.path))
        #expect(try fm.attributesOfItem(atPath: run.path)[.systemFileNumber] as? NSNumber == before)
        #expect(try setup(current, "2.0").stagedNothing)
    }

    // Use the requested build mode, not the contents of the package under test.
    // A missing private driver must fail, not silently turn a DXMT run into a stock one.
    @MainActor
    @Test(.serialized, .enabled(if: PackagedFixture.archiveTestsRequested),
          arguments: PackagedFixture.expectsDriver ? ["runnerFirst", "dxmtFirst"] : ["wineOnly"])
    func freshPackagedSetup(_ order: String) async throws {
        let env = ProcessInfo.processInfo.environment
        let payload = try PackagedFixture.payload()
        let wine = URL(filePath: try #require(env["ISOTOPE_WINE_ARCHIVE"]))
        let expected: GuidedSetup.Graphics = order == "wineOnly" ? .wine : .sharedDXMT
        try #require(try GuidedSetup.graphics(in: payload) == expected)
        let work = try scratchDirectory("packaged-setup")
        defer { try? fm.removeItem(at: work) }
        let runners = work.appending(path: "runners")
        let bridge = work.appending(path: "bridge")
        let tools = work.appending(path: "tools")
        let compat = work.appending(path: "compat")
        let script = payload.appending(path: "run")
        let builds = WineBuilds(installFolder: work.appending(path: "Applications"), temporaryDirectory: work)
        let download = try #require(WineBuilds.pinned.first { $0.id == id })
        let bundle = try await builds.unpack(wine, for: download)
        let located = try BridgePayload.locate(root: payload.appending(path: "bridge"))
        _ = try BridgePayload.stage(located: located, bridge: bridge)
        let graphics = GraphicsBackends(plugins: work.appending(path: "plugins"), runners: runners, temporaryDirectory: work)
        func installDXMT() async throws {
            let archive = URL(filePath: try #require(env["ISOTOPE_DXMT_ARCHIVE"]))
            let layer = try #require(GraphicsBackends.layers.first { $0.id == "dxmt" })
            try await graphics.installDownloaded(layer, archive: archive)
        }
        if order == "dxmtFirst" { try await installDXMT() }
        let install = CrossOverSource.inspect(bundle: bundle)
        let shipped = try InstallPayload.locate(root: payload)
        let stock = SupportPaths.clonedRoot(forBuild: id, runners: runners)
        let driver = "lib/wine/x86_64-unix/winemac.so"
        let original = try Digest.sha256(of: install.crossOverRoot.appending(path: driver))
        func prepare() throws -> RunnerSetup.Outcome {
            let lock = try DeploymentContent.acquireInstallationLock(in: work, steamFolder: nil)
            defer { lock.release() }
            return try RunnerSetup.run(from: install, payload: shipped, deployedVersion: work.appending(path: "dylib.version"),
                                       app: work.appending(path: "Steam.app"), compatTools: compat)
        }
        let first = try prepare()
        let build = first.build
        try #require(build.id == id)
        #expect(first.variantCreated == (order == "dxmtFirst"))
        #expect(first.dxmtWarning == nil)
        if order == "runnerFirst" { try await installDXMT() }
        let variant = work.appending(path: "variants/\(id)/dxmt-v0.80/CrossOver")
        #expect(graphics.dxmtWarning == nil)
        let runtime = expected == .wine ? stock : variant
        try RunnerInstaller.verifyClone(build: build, root: runtime)
        #expect(RunnerPatcher.verify(build: build, root: runtime, bridge: bridge).isEmpty)
        func verifyGraphics() throws {
            #expect(try Digest.sha256(of: stock.appending(path: driver)) == original)
            if expected == .wine {
                #expect(!fm.fileExists(atPath: variant.deletingLastPathComponent().path))
                #expect(!fm.fileExists(atPath: bridge.appending(path: "winemac-dxmt-11.18.so").path))
            } else {
                #expect(try Digest.sha256(of: variant.appending(path: driver)) == DXMTVariant.v080.driver)
                for (dll, hash) in DXMTVariant.v080.dlls {
                    #expect(try Digest.sha256(of: variant.appending(path: "lib/wine/x86_64-windows/\(dll)")) == hash)
                }
            }
        }
        try verifyGraphics()
        let installed = CompatToolList.installed(runners: runners, file: tools)
        try #require(installed.contains { $0.name == "notproton-\(id)" && $0.build == id })
        for tool in installed {
            let run = compat.appending(path: "\(tool.name)/run")
            #expect(fm.contentsEqual(atPath: script.path, andPath: run.path))
            #expect(fm.isExecutableFile(atPath: run.path))
        }
        #expect(try prepare().stagedNothing)

        // Simulate a stale Steam writer, then repair through Status's guarded entry.
        if let previous = env["ISOTOPE_PREVIOUS_PAYLOAD"] {
            let prior = URL(filePath: previous).appending(path: "run")
            try #require(!fm.contentsEqual(atPath: script.path, andPath: prior.path))
            for tool in installed {
                let run = compat.appending(path: "\(tool.name)/run")
                try Data(contentsOf: prior).write(to: run)
                try #require(fm.contentsEqual(atPath: prior.path, andPath: run.path))
                try #require(fm.isExecutableFile(atPath: run.path))
            }
            let change = try prepare()
            #expect(change.launcherCreated && !change.stagedNothing)
            for tool in installed {
                let run = compat.appending(path: "\(tool.name)/run")
                #expect(fm.contentsEqual(atPath: script.path, andPath: run.path))
                #expect(fm.isExecutableFile(atPath: run.path))
            }
            try verifyGraphics()
            #expect(try prepare().stagedNothing)
        }
    }

    @MainActor
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ISOTOPE_PREPARED"] != nil &&
                   ProcessInfo.processInfo.environment["ISOTOPE_DXMT_ARCHIVE"] != nil),
          arguments: ["runnerFirst", "dxmtFirst"])
    func installOrder(_ order: String) async throws {
        let env = ProcessInfo.processInfo.environment
        let prepared = URL(filePath: try #require(env["ISOTOPE_PREPARED"]))
        let driver = URL(filePath: try #require(env["ISOTOPE_DRIVER"]))
        let archive = URL(filePath: try #require(env["ISOTOPE_DXMT_ARCHIVE"]))
        let work = URL(filePath: try #require(env["ISOTOPE_SCRATCH"]))
            .appending(path: "order-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: work) }
        let runners = work.appending(path: "runners")
        let plugins = work.appending(path: "plugins")
        let bridge = work.appending(path: "bridge")
        let build = try #require(SupportedRunners.build(id: id))
        let stock = SupportPaths.clonedRoot(forBuild: id, runners: runners)
        let variant = work.appending(path: "variants/\(id)/dxmt-v0.80/CrossOver")
        let layer = try #require(GraphicsBackends.layers.first { $0.id == "dxmt" })
        let backends = GraphicsBackends(plugins: plugins, runners: runners, temporaryDirectory: work)
        let script = work.appending(path: "run")
        try Data("#!/bin/sh\n".utf8).write(to: script)
        func prepare() throws -> Bool {
            try RunnerSetup.prepare(build, runners: runners, bridge: bridge,
                toolList: work.appending(path: "tools"), compatTools: work.appending(path: "compat"),
                runScript: { script }, patch: { build, root, bridge in
                    try #require(RunnerPatcher.verify(build: build, root: root, bridge: bridge).isEmpty)
                    return .init()
                }).variantCreated
        }
        if order == "dxmtFirst" { try await backends.installDownloaded(layer, archive: archive) }
        for folder in [runners, bridge] {
            try fm.copyItem(at: prepared.appending(path: folder.lastPathComponent), to: folder)
        }
        try fm.copyItem(at: driver, to: bridge.appending(path: "winemac-dxmt-11.18.so"))
        let metal = "lib/wine/x86_64-unix/winemetal.so"
        let mac = "lib/wine/x86_64-unix/winemac.so"
        let stockDriver = try Digest.sha256(of: stock.appending(path: mac))
        #expect(try prepare() == (order == "dxmtFirst"))
        if order == "runnerFirst" { try await backends.installDownloaded(layer, archive: archive) }
        try #require(fm.fileExists(atPath: variant.path))
        try RunnerInstaller.verifyClone(build: build, root: variant)
        #expect(RunnerPatcher.verify(build: build, root: variant, bridge: bridge).isEmpty)
        let pins = DXMTVariant.v080
        for (name, hash) in pins.dlls {
            #expect(try Digest.sha256(of: variant.appending(path: "lib/wine/x86_64-windows/\(name)")) == hash)
        }
        #expect(try Digest.sha256(of: variant.appending(path: mac)) == pins.driver)
        #expect(try Digest.sha256(of: variant.appending(path: metal)) == pins.metal)
        #expect(try Digest.sha256(of: stock.appending(path: mac)) == stockDriver)
        #expect(!fm.fileExists(atPath: stock.appending(path: metal).path))
        #expect(!fm.fileExists(atPath: plugins.appending(path: "dxmt/winemetal.so").path))
        #expect(try !prepare())
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["ISOTOPE_PREPARED"] != nil))
    func preparedRunner() throws {
        let env = ProcessInfo.processInfo.environment
        let prepared = URL(filePath: try #require(env["ISOTOPE_PREPARED"]))
        let dxmt = URL(filePath: try #require(env["ISOTOPE_DXMT"]))
        let driver = URL(filePath: try #require(env["ISOTOPE_DRIVER"]))
        let work = URL(filePath: try #require(env["ISOTOPE_SCRATCH"]))
            .appending(path: "variant-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: work) }
        let runners = work.appending(path: "runners")
        let bridge = work.appending(path: "bridge")
        for folder in [runners, bridge] {
            try fm.copyItem(at: prepared.appending(path: folder.lastPathComponent), to: folder)
        }
        let build = try #require(SupportedRunners.build(id: id))
        let stock = SupportPaths.clonedRoot(forBuild: id, runners: runners)
        let variant = work.appending(path: "variants/\(id)/dxmt-v0.80/CrossOver")
        let plugin = work.appending(path: "plugins/dxmt")
        try fm.createDirectory(at: plugin, withIntermediateDirectories: true)
        for name in dlls {
            try fm.copyItem(at: dxmt.appending(path: "x86_64-windows/\(name)"), to: plugin.appending(path: name))
        }
        try fm.copyItem(at: driver, to: bridge.appending(path: "winemac-dxmt-11.18.so"))
        let metal = "lib/wine/x86_64-unix/winemetal.so"
        let mac = "lib/wine/x86_64-unix/winemac.so"
        let script = work.appending(path: "run")
        try Data("#!/bin/sh\n".utf8).write(to: script)
        func prepare() throws -> Bool {
            // Already patched. Check rather than re-sign the fixture.
            try RunnerSetup.prepare(build, runners: runners, bridge: bridge,
                toolList: work.appending(path: "tools"), compatTools: work.appending(path: "compat"),
                runScript: { script }, patch: { build, root, bridge in
                    try #require(RunnerPatcher.verify(build: build, root: root, bridge: bridge).isEmpty)
                    return .init()
                }).variantCreated
        }
        #expect(try !prepare())
        #expect(!fm.fileExists(atPath: variant.path))
        try fm.copyItem(at: dxmt.appending(path: "x86_64-unix/winemetal.so"), to: stock.appending(path: metal))
        let paths = dlls.map { "lib/wine/x86_64-windows/\($0)" } + [mac, metal]
        let before = paths.map { Digest.sha256IfPresent(stock.appending(path: $0)) }
        #expect(try prepare())
        try #require(fm.fileExists(atPath: variant.path))
        try RunnerInstaller.verifyClone(build: build, root: variant)
        #expect(RunnerPatcher.verify(build: build, root: variant, bridge: bridge).isEmpty)
        for (path, input) in zip(paths, dlls.map { plugin.appending(path: $0) } + [driver, stock.appending(path: metal)]) {
            #expect(try Digest.sha256(of: variant.appending(path: path)) == Digest.sha256(of: input))
        }
        let installed = variant.appending(path: mac)
        let inode = try #require(fm.attributesOfItem(atPath: installed.path)[.systemFileNumber] as? NSNumber)
        #expect(try !prepare())
        #expect(try fm.attributesOfItem(atPath: installed.path)[.systemFileNumber] as? NSNumber == inode)
        #expect(paths.map { Digest.sha256IfPresent(stock.appending(path: $0)) } == before)
    }

    // Missing-driver installation orders against the real packaged payload:
    // the driver is removed from a disposable bridge copy in both orders.
    @MainActor
    @Test(.serialized, .enabled(if: PackagedFixture.archiveTestsRequested),
          arguments: ["wine-then-dxmt", "dxmt-then-wine"])
    func missingDriverInstallationOrders(_ order: String) async throws {
        let env = ProcessInfo.processInfo.environment
        let payload = try PackagedFixture.payload()
        let wine = URL(filePath: try #require(env["ISOTOPE_WINE_ARCHIVE"]))
        let dxmt = URL(filePath: try #require(env["ISOTOPE_DXMT_ARCHIVE"]))
        let work = try scratchDirectory("dxmt-order")
        defer { try? fm.removeItem(at: work) }
        let runners = work.appending(path: "runners")
        let bridge = work.appending(path: "bridge")
        let tools = work.appending(path: "tools")
        let compat = work.appending(path: "compat")
        let script = payload.appending(path: "run")
        let builds = WineBuilds(installFolder: work.appending(path: "Applications"), temporaryDirectory: work)
        let download = try #require(WineBuilds.pinned.first { $0.id == id })
        let bundle = try await builds.unpack(wine, for: download)
        let located = try BridgePayload.locate(root: payload.appending(path: "bridge"))
        _ = try BridgePayload.stage(located: located, bridge: bridge)
        let localDriver = bridge.appending(path: "winemac-dxmt-11.18.so")
        // A source-only build already omits the optional driver. A local
        // build must stage the pinned file before simulating its absence.
        if PackagedFixture.expectsDriver {
            try #require(try Digest.sha256(of: localDriver) == DXMTVariant.v080.driver)
            try fm.removeItem(at: localDriver)
        }
        try #require(!fm.fileExists(atPath: localDriver.path))
        let graphics = GraphicsBackends(plugins: work.appending(path: "plugins"), runners: runners, temporaryDirectory: work)
        let layer = try #require(GraphicsBackends.layers.first { $0.id == "dxmt" })
        if order == "dxmt-then-wine" { try await graphics.installDownloaded(layer, archive: dxmt) }
        #expect(graphics.dxmtWarning == nil)
        let build = try RunnerInstaller.clone(from: CrossOverSource.inspect(bundle: bundle), runners: runners)
        try #require(build.id == id)
        let stock = SupportPaths.clonedRoot(forBuild: id, runners: runners)
        let driver = "lib/wine/x86_64-unix/winemac.so"
        let original = try Digest.sha256(of: stock.appending(path: driver))
        func prepare() throws -> RunnerSetup.Outcome {
            try RunnerSetup.prepare(build, runners: runners, bridge: bridge, toolList: tools,
                                    compatTools: compat, runScript: { script })
        }
        let first = try prepare()
        #expect(!first.variantCreated)
        if order == "wine-then-dxmt" {
            #expect(first.dxmtWarning == nil)
            #expect(graphics.dxmtWarning == nil)
            try await graphics.installDownloaded(layer, archive: dxmt)
        } else {
            #expect(first.dxmtWarning?.contains("DXMT driver is missing") == true)
        }
        #expect(graphics.dxmtWarning?.contains("DXMT driver is missing") == true)
        #expect(try prepare().dxmtWarning == graphics.dxmtWarning)
        #expect(!fm.fileExists(atPath: work.appending(path: "variants/\(id)/dxmt-v0.80").path))
        #expect(fm.isExecutableFile(atPath: compat.appending(path: "notproton-\(id)/run").path))
        #expect(try Digest.sha256(of: stock.appending(path: driver)) == original)
    }
}
