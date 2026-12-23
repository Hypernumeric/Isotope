import Darwin
import Foundation

struct DXMTVariant {
    static let buildID = "winehq-staging-11.18"
    static let cachedMetal = "dxmt-v0.80-winemetal.so"
    let dlls: [String: String]
    let metal: String
    let driver: String

    static let v080 = DXMTVariant(dlls: [
        "d3d10core.dll": "833d26971abc8661efc8b5cc18548c70ce8e482e4ea4b1d3f69a367612264d26",
        "d3d11.dll": "7ca382af0eb32d8a432f6efb14d594fefb45673663be1f7e6682254bff885c47",
        "dxgi.dll": "fc58aae0aba511a1ec4d2417e5bba6adb888bb14315d0f59cccdfd27f670d544",
        "winemetal.dll": "514245d533c750599614311a792c45ed600aef52948571d98c0fc70fd3df16e0",
    ], metal: "3d50d7f39c64778c71d0af2fce1cde818d09ffbce7c4f7b8ae24ae1df567c0ca",
       // The local driver is built separately from the upstream DXMT release.
       driver: "c2df87e37ae192141fd55ccdd12d0df5e8e5a631dc4a37e37ef40b133ac63789")

    // A no-op prepare can also mean a valid existing variant or an incomplete first install.
    func missingDriverWarning(runners: URL, bridge: URL) -> String? {
        let support = runners.deletingLastPathComponent()
        guard type(bridge.appending(path: "winemac-dxmt-11.18.so")) == nil,
              isDirectory(bridge),
              type(support.appending(path: "variants/\(Self.buildID)/dxmt-v0.80")) == nil,
              validLayout(SupportPaths.clonedRoot(forBuild: Self.buildID, runners: runners)),
              dlls.keys.allSatisfy({ type(support.appending(path: "plugins/dxmt/\($0)")) == .typeRegular })
        else { return nil }
        return String(localized: "The DXMT driver is missing. To enable the shared DXMT runtime, use an app build that includes the driver and run setup again.")
    }

    // Normal setup is create-only. Only a verified update may exchange a complete version.
    func prepare(_ build: RunnerBuild, runners: URL, bridge: URL) throws -> Bool {
        guard build.id == Self.buildID else { return false }
        let fm = FileManager.default
        let support = runners.deletingLastPathComponent()
        let plugins = support.appending(path: "plugins")
        let dxmt = plugins.appending(path: "dxmt")
        let stock = SupportPaths.clonedRoot(forBuild: build.id, runners: runners)
        let variants = support.appending(path: "variants")
        let parent = variants.appending(path: build.id)
        let destination = parent.appending(path: "dxmt-v0.80")
        let library = "lib/wine/x86_64-unix/winemetal.so"
        var inputs = dlls.map { (dxmt.appending(path: $0.key), "lib/wine/x86_64-windows/\($0.key)", $0.value) }
            + [(bridge.appending(path: "winemac-dxmt-11.18.so"), "lib/wine/x86_64-unix/winemac.so", driver)]

        guard isDirectory(support) else { return false }
        for directory in [variants, parent] where type(directory) != nil {
            guard isDirectory(directory) else { throw stale(directory) }
        }
        if type(destination) != nil {
            guard isDirectory(destination),
                  (try? current(destination.appending(path: "CrossOver"), build: build, bridge: bridge)) == true else {
                throw stale(destination)
            }
            return false
        }
        guard [runners, stock.deletingLastPathComponent(), bridge, plugins, dxmt].allSatisfy(isDirectory),
              validLayout(stock) else { return false }
        // A cached library may fill a gap, never mask a changed stock file.
        let stockMetal = stock.appending(path: library)
        if type(stockMetal) == nil {
            inputs.append((plugins.appending(path: Self.cachedMetal), library, metal))
        } else if !matches(stockMetal, metal) {
            return false
        }
        guard inputs.allSatisfy({ matches($0.0, $0.2) }),
              try linksStayInside(stock) else { return false }

        for directory in [variants, parent] {
            if type(directory) == nil {
                try fm.createDirectory(at: directory, withIntermediateDirectories: false)
            }
            guard isDirectory(directory) else { return false }
        }
        let staging = parent.appending(path: ".dxmt-\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        try RunnerInstaller.copyPayload(from: stock, to: staging)
        let clone = staging.appending(path: "CrossOver")
        guard validLayout(clone) else { return false }
        for (source, path, hash) in inputs {
            let target = clone.appending(path: path)
            if let kind = type(target) {
                guard kind == .typeRegular else { return false }
                try fm.removeItem(at: target)
            }
            try fm.copyItem(at: source, to: target)
            guard matches(target, hash) else { return false }
        }
        guard try current(clone, build: build, bridge: bridge) else { return false }
        return renamex_np(staging.path, destination.path, UInt32(RENAME_EXCL)) == 0
    }

    // An ordinary prepare never replaces a variant. Only a locked app update can
    // migrate a previously installed runtime, while the old bridge still proves
    // which files belong to it. An interrupted update may already have swapped.
    static func version(in runners: URL) -> URL {
        runners.deletingLastPathComponent().appending(path: "variants/\(buildID)/dxmt-v0.80")
    }

    func installedVersion(in runners: URL) throws -> URL? {
        let support = runners.deletingLastPathComponent()
        let variants = support.appending(path: "variants")
        let version = Self.version(in: runners)
        for dir in [support, variants, variants.appending(path: Self.buildID), version] {
            var info = stat()
            if lstat(dir.path, &info) != 0 {
                if errno == ENOENT { return nil }
                throw stale(dir)
            }
            guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == geteuid() else { throw stale(dir) }
        }
        return version
    }

    func updateBridge(_ build: RunnerBuild, runners: URL, bridge: URL, payload: BridgePayload.Located,
                      recorded: Bool, checkIdle: () throws -> Void) throws {
        guard build.id == Self.buildID, let version = try installedVersion(in: runners) else { return }
        let fm = FileManager.default
        let parent = version.deletingLastPathComponent()
        let root = version.appending(path: "CrossOver")
        let stock = SupportPaths.clonedRoot(forBuild: build.id, runners: runners)
        let incoming = parent.appending(path: ".bridge-\(UUID().uuidString)")
        try fm.createDirectory(at: incoming, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: incoming) }
        _ = try BridgePayload.stage(located: payload, bridge: incoming)
        if (try? current(root, build: build, bridge: incoming)) == true { return }

        func verifyPrevious() throws {
            guard recorded, try installedVersion(in: runners) == version,
                  try fm.contentsOfDirectory(atPath: version.path) == ["CrossOver"],
                  [runners, stock.deletingLastPathComponent()].allSatisfy(isDirectory), validLayout(stock),
                  try current(root, build: build, bridge: bridge), try linksStayInside(root) else {
                throw stale(version)
            }
            for path in Self.clients {
                let previous = bridge.appending(path: path)
                guard let hash = Digest.sha256IfPresent(previous),
                      matches(stock.appending(path: "lib/wine/\(path)"), hash) else { throw stale(version) }
            }
        }
        try verifyPrevious()
        let backup = parent.appending(path: "dxmt-v0.80.backup-\(UUID().uuidString)")
        try fm.createDirectory(at: backup, withIntermediateDirectories: false)
        var swapped = false
        defer { if !swapped { try? fm.removeItem(at: backup) } }
        try RunnerInstaller.copyPayload(from: root, to: backup)
        let candidate = backup.appending(path: "CrossOver")
        guard validLayout(candidate) else { throw stale(version) }
        for path in Self.clients {
            let source = incoming.appending(path: path)
            let target = candidate.appending(path: "lib/wine/\(path)")
            guard isDirectory(source.deletingLastPathComponent()), type(source) == .typeRegular,
                  type(target) == .typeRegular else { throw stale(version) }
            try atomicReplace(target, from: source, step: SteamInstaller.step)
        }
        guard try current(candidate, build: build, bridge: incoming) else { throw stale(version) }
        try verifyPrevious()
        try checkIdle()
        // A single same-volume exchange either keeps the old tree in place or
        // leaves it intact at backup. Never clean up that backup after success.
        guard renamex_np(backup.path, version.path, UInt32(RENAME_SWAP)) == 0 else { throw stale(version) }
        swapped = true
        AppLog.note("install: saved previous shared DXMT runtime at \(backup.path)")
    }

    private static let clients = (RunnerPatcher.windowsBuiltins + [(arch: "x86_64-unix", name: "lsteamclient.so")])
        .map { "\($0.arch)/\($0.name)" }

    private func stale(_ directory: URL) -> StepFailure {
        StepFailure(step: String(localized: "Prepare shared DXMT runtime"),
            detail: String(localized: "The shared DXMT runtime at \(directory.path) is stale or invalid. It was left untouched. Move it aside and retry setup to rebuild it."))
    }

    func current(_ root: URL, build: RunnerBuild, bridge: URL) throws -> Bool {
        let wine = root.appending(path: "lib/wine")
        let loader = wine.appending(path: "x86_64-unix/wine")
        guard validLayout(root), isDirectory(bridge), type(loader) == .typeRegular,
              FileManager.default.isExecutableFile(atPath: loader.path),
              matches(wine.appending(path: "x86_64-unix/winemac.so"), driver),
              matches(wine.appending(path: "x86_64-unix/winemetal.so"), metal),
              dlls.allSatisfy({ matches(wine.appending(path: "x86_64-windows/\($0.key)"), $0.value) }) else { return false }

        // RunnerPatcher checks patched hashes but tolerates absent bridge inputs.
        // Require readable originals here and reject links even when bytes match.
        for path in Self.clients {
            let source = bridge.appending(path: path)
            guard isDirectory(source.deletingLastPathComponent()), type(source) == .typeRegular,
                  let expected = Digest.sha256IfPresent(source),
                  matches(wine.appending(path: path), expected) else { return false }
        }
        for arch in [WineArch.i386Windows, .x86_64Windows] {
            guard build.patchedNtdll[arch] != nil,
                  type(wine.appending(path: "\(arch.rawValue)/ntdll.dll")) == .typeRegular else { return false }
        }
        try RunnerInstaller.verifyClone(build: build, root: root)
        return RunnerPatcher.verify(build: build, root: root, bridge: bridge).isEmpty
    }

    // copyPayload scrubs attributes recursively. Wine's relative links must
    // resolve inside the payload before they can be copied to staging.
    private func linksStayInside(_ root: URL) throws -> Bool {
        let fm = FileManager.default
        let prefix = root.resolvingSymlinksInPath().path + "/"
        var complete = true
        guard let files = fm.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey],
            errorHandler: { _, _ in complete = false; return false }) else { return false }
        for case let file as URL in files {
            if try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true {
                let target = try fm.destinationOfSymbolicLink(atPath: file.path)
                guard !target.hasPrefix("/"), fm.fileExists(atPath: file.path),
                      file.resolvingSymlinksInPath().path.hasPrefix(prefix) else { return false }
            }
        }
        return complete
    }

    private func validLayout(_ root: URL) -> Bool {
        isDirectory(root) && ["lib", "lib/wine", "lib/wine/i386-windows", "lib/wine/x86_64-windows", "lib/wine/x86_64-unix"]
            .allSatisfy { isDirectory(root.appending(path: $0)) }
    }

    private func matches(_ file: URL, _ hash: String) -> Bool {
        type(file) == .typeRegular && Digest.sha256IfPresent(file) == hash
    }

    private func isDirectory(_ url: URL) -> Bool { type(url) == .typeDirectory }

    private func type(_ url: URL) -> FileAttributeType? {
        try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
    }
}