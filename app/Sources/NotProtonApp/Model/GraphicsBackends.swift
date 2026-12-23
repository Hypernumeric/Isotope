// Downloads the free Direct3D layers into the plugin folder the Steam panel reads, so a
// prefix can be switched to one per game. Nothing is bundled: each layer comes from its own
// release when the user asks for it, and its licence travels with that download.

import Foundation
import Observation

struct GraphicsLayer: Sendable, Equatable, Identifiable {
    // Also the plugin folder and the conf name, which pair a layer with the panel's entry.
    let id: String
    let title: String
    // Written into the conf, where the panel shows it, so it is read on install.
    let summary: String
    let note: String?
    let url: URL
    let sha256: String
    // Folder inside the archive holding the DLLs that are staged into system32.
    let dllFolder: String
    // A library that has to sit in the runner instead, DXMT's winemetal.so.
    let unixLibrary: String?
    let overrides: String
    let requires: String
}

@MainActor
@Observable
final class GraphicsBackends {

    // DXVK-macOS has no d3d9, and DXMT's Metal half exists for x86_64 only, so FEX (arm64)
    // runners get neither from these two.
    nonisolated static let layers: [GraphicsLayer] = [
        GraphicsLayer(
            id: "dxvk",
            title: "DXVK",
            summary: "Direct3D 10/11 through Vulkan.",
            note: nil,
            url: URL(
                string:
                    "https://github.com/Gcenx/DXVK-macOS/releases/download/v1.10.3-20230507-repack/dxvk-macOS-async-v1.10.3-20230507-repack.tar.gz"
            )!,
            sha256: "acd1520ad105d8ef124a09c8e11a259a5dc8bdc565ad18e0e52693f9807b2477",
            dllFolder: "x64",
            unixLibrary: nil,
            overrides: "d3d10core=n,b;d3d11=n,b",
            requires: "d3d11.dll"
        ),
        GraphicsLayer(
            id: "dxmt",
            title: "DXMT",
            summary: "Direct3D 10/11 through Metal.",
            note: "x86_64 runners only: it needs winemetal.so in each runner, which FEX (arm64) runners do not have.",
            url: URL(
                string: "https://github.com/3Shain/dxmt/releases/download/v0.80/dxmt-v0.80-builtin.tar.gz"
            )!,
            sha256: "8f260e36b5739e68f3bad613381441385c4dc7b85b78ba8de653d5a6a264529d",
            dllFolder: "x86_64-windows",
            unixLibrary: "x86_64-unix/winemetal.so",
            overrides: "d3d10core=n,b;d3d11=n,b;dxgi=n,b",
            requires: "d3d11.dll"
        ),
    ]

    enum State: Equatable {
        case downloading(Double)
        case unpacking
        case failed(String)
    }

    private(set) var states: [String: State] = [:]

    private let plugins: URL
    private let runners: URL
    private let temporaryDirectory: URL

    init(plugins: URL = GraphicsBackends.pluginsFolder, runners: URL = SupportPaths.runners,
         temporaryDirectory: URL = FileManager.default.temporaryDirectory) {
        self.plugins = plugins
        self.runners = runners
        self.temporaryDirectory = temporaryDirectory
    }

    var dxmtWarning: String? {
        DXMTVariant.v080.missingDriverWarning(runners: runners, bridge: runners.deletingLastPathComponent().appending(path: "bridge"))
    }

    var isBusy: Bool {
        states.values.contains { state in
            switch state {
            case .downloading, .unpacking: true
            case .failed: false
            }
        }
    }

    nonisolated static var pluginsFolder: URL {
        SupportPaths.support.appending(path: "plugins", directoryHint: .isDirectory)
    }

    // What the conf tells the panel to stage. relative because the panel reads it from $HOME.
    nonisolated static func stagePath(_ id: String) -> String {
        "Library/Application Support/\(SupportPaths.supportDirName)/plugins/\(id)"
    }

    nonisolated static func conf(for layer: GraphicsLayer) -> String {
        """
        key = NOTPROTON_\(layer.id.uppercased())
        label = \(layer.title)
        description = \(layer.summary)
        section = dev
        stage = \(stagePath(layer.id))
        overrides = \(layer.overrides)
        requires = \(stagePath(layer.id))/\(layer.requires)

        """
    }

    nonisolated static func installed(_ layers: [GraphicsLayer] = layers, plugins: URL = pluginsFolder) -> Set<String> {
        Set(
            layers.filter { layer in
                FileManager.default.fileExists(
                    atPath: plugins.appending(path: "\(layer.id)/\(layer.requires)").path(percentEncoded: false))
            }.map(\.id))
    }

    func install(_ layer: GraphicsLayer) async -> Bool {
        states[layer.id] = .downloading(0)
        let transfer = Transfer(label: layer.id) { [weak self] id, fraction in
            Task { @MainActor in self?.report(id, fraction) }
        }
        do {
            let archive = try await transfer.start(layer.url)
            defer { try? FileManager.default.removeItem(at: archive) }

            states[layer.id] = .unpacking
            try await installDownloaded(layer, archive: archive)
            states[layer.id] = nil
            AppLog.note("installed \(layer.id) into \(plugins.path(percentEncoded: false))")
            return true
        } catch {
            states[layer.id] = .failed(error.localizedDescription)
            AppLog.note("\(layer.id) failed: \(error)")
            return false
        }
    }

    private func report(_ id: String, _ fraction: Double) {
        guard case .downloading = states[id] else { return }
        states[id] = .downloading(fraction)
    }

    func installDownloaded(_ layer: GraphicsLayer, archive: URL) async throws {
        try await Digest.verifySHA256(of: archive, expected: layer.sha256, asset: layer.url.lastPathComponent)
        try await Task.detached(priority: .utility) { [self] in
            try place(layer, archive: archive)
            guard layer.id == "dxmt", let build = SupportedRunners.build(id: DXMTVariant.buildID) else { return }
            let bridge = runners.deletingLastPathComponent().appending(path: "bridge")
            _ = try DXMTVariant.v080.prepare(build, runners: runners, bridge: bridge)
        }.value
    }

    nonisolated func place(_ layer: GraphicsLayer, archive: URL) throws {
        let files = FileManager.default
        let staging = temporaryDirectory.appending(path: "notproton-\(layer.id)-\(UUID().uuidString)")
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: staging) }

        let tar = try Shell.run(
            "/usr/bin/tar",
            ["-xzf", archive.path(percentEncoded: false), "-C", staging.path(percentEncoded: false)])
        guard tar.succeeded else {
            throw Failure(tar.stderr.isEmpty ? "tar exited \(tar.status)." : tar.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        let folder = try tree(in: staging).first { $0.lastPathComponent == layer.dllFolder }
        guard let folder else {
            throw Failure(String(localized: "The archive does not hold a \(layer.dllFolder) folder."))
        }

        let destination = plugins.appending(path: layer.id)
        for dir in [plugins.deletingLastPathComponent(), plugins, destination] {
            if let kind = fileType(dir), kind != .typeDirectory {
                throw Failure("Invalid plugin directory: \(dir.path)")
            }
        }
        try files.createDirectory(at: destination, withIntermediateDirectories: true)
        // Validate the whole set before replacing any DLL. removeItem also
        // deletes directories recursively, which is never an upgrade operation.
        let sources = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        for file in sources {
            let target = destination.appending(path: file.lastPathComponent)
            guard fileType(file) == .typeRegular, fileType(target) ?? .typeRegular == .typeRegular else {
                throw Failure("Invalid plugin file: \(target.path)")
            }
        }
        for file in sources {
            try atomicReplace(destination.appending(path: file.lastPathComponent), from: file, step: layer.title)
        }

        if let library = layer.unixLibrary, let source = try tree(in: staging).first(where: {
            $0.path.hasSuffix("/" + library)
        }) {
            // The panel copies everything inside dxmt to system32.
            if layer.id == "dxmt", fileType(source) == .typeRegular, Digest.sha256IfPresent(source) == DXMTVariant.v080.metal {
                let cache = plugins.appending(path: DXMTVariant.cachedMetal)
                if fileType(cache) != .typeRegular || Digest.sha256IfPresent(cache) != DXMTVariant.v080.metal {
                    try Data(contentsOf: source, options: .mappedIfSafe).write(to: cache, options: .atomic)
                }
            }
            addRunnerLibrary(source)
        }

        let conf = plugins.appending(path: "\(layer.id).conf")
        if !files.fileExists(atPath: conf.path(percentEncoded: false)) {
            try Self.conf(for: layer).write(to: conf, atomically: true, encoding: .utf8)
        }
    }

    nonisolated private func fileType(_ url: URL) -> FileAttributeType? {
        try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
    }

    // DXMT's Metal half is loaded by the Windows side from the runner's unix folder.
    nonisolated private func addRunnerLibrary(_ source: URL) {
        let files = FileManager.default
        guard fileType(runners.deletingLastPathComponent()) == .typeDirectory,
              fileType(runners) == .typeDirectory else { return }
        let runnerDirs = (try? files.contentsOfDirectory(at: runners, includingPropertiesForKeys: nil)) ?? []
        // The shared variant owns its library; keep the supported stock runner pristine.
        let stock = SupportPaths.runnerRoot(forBuild: DXMTVariant.buildID, runners: runners)
        for runner in runnerDirs where runner.lastPathComponent != stock.lastPathComponent {
            let root = runner.appending(path: "CrossOver")
            let wine = root.appending(path: "lib/wine")
            let unix = wine.appending(path: "x86_64-unix")
            guard [runner, root, root.appending(path: "lib"), wine, unix].allSatisfy({ fileType($0) == .typeDirectory }) else { continue }
            let target = unix.appending(path: source.lastPathComponent)
            if let kind = fileType(target), kind != .typeRegular { continue }
            try? files.removeItem(at: target)
            try? files.copyItem(at: source, to: target)
        }
    }

    nonisolated private func tree(in root: URL) throws -> [URL] {
        let files = FileManager.default
        guard let walk = files.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        return walk.compactMap { $0 as? URL }
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?

        init(_ message: String) { errorDescription = message }
    }
}
