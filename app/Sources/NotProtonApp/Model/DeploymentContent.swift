import Darwin
import Foundation

enum DeploymentContent {
    struct Build: Codable, Equatable, Sendable {
        let version: String
        let builtAt: Int64
        var dylibHashes: [String]? = nil

        var isValid: Bool { !version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && builtAt > 0 }

        func isNewer(than other: Build) -> Bool {
            let order = version.compare(other.version, options: .numeric)
            return order == .orderedDescending || (order == .orderedSame && builtAt > other.builtAt)
        }
    }

    struct File: Sendable {
        let source: URL
        let destination: URL
        let name: String
        var allowsResigning = false
        var executable = false
        var needsClientStopped = true

        func matches() throws -> Bool {
            let expected = try Digest.sha256(of: source)
            var info = stat()
            guard lstat(destination.path(percentEncoded: false), &info) == 0,
                info.st_mode & S_IFMT == S_IFREG else { return false }
            if executable && !FileManager.default.isExecutableFile(atPath: destination.path(percentEncoded: false)) {
                return false
            }
            if Digest.sha256IfPresent(destination) == expected { return true }
            guard allowsResigning else { return false }
            return try MachOBuild.matchesIgnoringSignature(source, destination)
        }
    }

    enum Status: Equatable, Sendable {
        case unchecked
        case current
        case update([String])
        case repair([String])
        case unrecorded([String])
        case newerInstalled
        case unavailable(String)

        var blocksInstallation: Bool {
            switch self {
            case .newerInstalled, .unavailable: true
            default: false
            }
        }
    }

    static func record(beside versionFile: URL) -> URL {
        versionFile.deletingLastPathComponent().appending(path: "install-build.json")
    }

    // Both the runner and the Steam dylib publish run. Reserve their minimum build
    // before publication so even an interrupted update cannot be undone by an older
    // app. This is NOT an installation receipt: only finish can certify all files.
    struct LauncherFloor {
        private struct Stamp: Codable {
            let build: Build
            let sha256: String
        }

        private let file: URL
        private let next: Stamp?

        init(payload: InstallPayload.Located, version: String, deployedVersion: URL) throws {
            file = deployedVersion.deletingLastPathComponent().appending(path: "launcher-build.json")
            let build = Build(version: version, builtAt: payload.builtAt)
            let digest = try Digest.sha256(of: payload.run)
            if let data = try recordData(at: file) {
                let prior = try JSONDecoder().decode(Stamp.self, from: data)
                guard prior.build.isValid, prior.sha256.utf8.count == 64,
                      prior.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
                    throw invalidRecord
                }
                if prior.build.isNewer(than: build) {
                    throw StepFailure(step: RunnerSetup.prepareStep,
                                      detail: String(localized: "A newer launcher is installed. Use that build or a newer one to finish setup."))
                }
                if !build.isNewer(than: prior.build) {
                    guard prior.sha256 == digest else {
                        throw StepFailure(step: RunnerSetup.prepareStep,
                                          detail: String(localized: "This build has a different launcher with the same version and build time. Use the original build or a newer one."))
                    }
                    next = nil
                    return
                }
            }
            next = Stamp(build: build, sha256: digest)
        }

        // Caller holds the installation lock from preflight through publication.
        func reserve() throws {
            guard let next else { return }
            try atomicReplace(file, with: JSONEncoder().encode(next), step: RunnerSetup.prepareStep)
        }
    }

    struct InstallationLock {
        fileprivate let descriptors: [Int32]

        func release() {
            descriptors.reversed().forEach(FileLock.release)
        }
    }

    static func acquireInstallationLock(
        in folder: URL = SupportPaths.applicationSupport,
        steamFolder: URL? = SupportPaths.Steam.app.deletingLastPathComponent(),
        waiting: Bool = false,
        waitTimeout: TimeInterval = 120
    ) throws -> InstallationLock {
        let deadline = waiting ? ProcessInfo.processInfo.systemUptime + waitTimeout : nil
        let own = try lock(folder, required: true, deadline: deadline)!
        guard let steamFolder else { return InstallationLock(descriptors: [own]) }
        do {
            guard let steam = try lock(steamFolder, required: false, unless: own, deadline: deadline) else {
                return InstallationLock(descriptors: [own])
            }
            return InstallationLock(descriptors: [own, steam])
        } catch {
            FileLock.release(own)
            throw error
        }
    }

    static func acquireSteamLock(for app: URL, holding lock: InstallationLock) throws -> InstallationLock {
        let descriptor = try self.lock(app.deletingLastPathComponent(), required: false, unless: lock.descriptors.first)
        return InstallationLock(descriptors: descriptor.map { [$0] } ?? [])
    }

    private static func lock(
        _ folder: URL, required: Bool, unless held: Int32? = nil, deadline: TimeInterval? = nil
    ) throws -> Int32? {
        let parent = folder.path(percentEncoded: false)
        let fd = open(parent, O_RDONLY | O_DIRECTORY | O_CLOEXEC | (required ? O_NOFOLLOW : 0))
        guard fd >= 0 else {
            if !required, errno == ENOENT || errno == ENOTDIR { return nil }
            throw StepFailure(step: SteamInstaller.step, detail: String(localized: "Could not lock the installation at \(parent): \(String(cString: strerror(errno)))."))
        }
        if let held {
            var mine = stat(), this = stat()
            if fstat(held, &mine) == 0, fstat(fd, &this) == 0, mine.st_dev == this.st_dev, mine.st_ino == this.st_ino {
                close(fd)
                return nil
            }
        }
        var locked = flock(fd, LOCK_EX | LOCK_NB) == 0
        var failure = errno
        while !locked, let deadline, failure == EWOULDBLOCK || failure == EINTR,
            ProcessInfo.processInfo.systemUptime < deadline {
            Thread.sleep(forTimeInterval: 0.05)
            locked = flock(fd, LOCK_EX | LOCK_NB) == 0
            failure = errno
        }
        guard locked else {
            close(fd)
            throw StepFailure(step: SteamInstaller.step, detail: String(localized: "Another installation operation is changing files here. Wait for it to finish."))
        }
        return fd
    }

    private static let invalidRecord = StepFailure(step: String(localized: "Check installed files"),
                                                   detail: String(localized: "The installed build record is invalid."))

    private static func recordData(at file: URL) throws -> Data? {
        var info = stat()
        guard lstat(file.path(percentEncoded: false), &info) == 0 else {
            if errno == ENOENT { return nil }
            throw invalidRecord
        }
        guard info.st_mode & S_IFMT == S_IFREG else { throw invalidRecord }
        return try Data(contentsOf: file)
    }

    static func readLegacyVersion(at file: URL) throws -> String? {
        guard let data = try recordData(at: file) else { return nil }
        guard let version = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !version.isEmpty else { throw invalidRecord }
        return version
    }

    static func readBuild(at file: URL) throws -> Build? {
        guard let data = try recordData(at: file) else { return nil }
        let build = try JSONDecoder().decode(Build.self, from: data)
        guard build.isValid else { throw invalidRecord }
        return build
    }

    static func inspect(files: [File], bundled: Build, installed: Build?, legacyVersion: String? = nil,
                        additionalDifferences: [String] = []) throws -> Status {
        if let installed, installed.isNewer(than: bundled) { return .newerInstalled }
        if let legacyVersion, legacyVersion.compare(bundled.version, options: .numeric) == .orderedDescending {
            return .newerInstalled
        }
        let changed = try files.filter { try !$0.matches() }
        let differences = changed.map(\.name) + additionalDifferences
        guard !differences.isEmpty else { return .current }
        guard let installed else {
            if let legacyVersion, legacyVersion.compare(bundled.version, options: .numeric) == .orderedAscending {
                return .update(differences)
            }
            return .unrecorded(differences)
        }
        if let hashes = installed.dylibHashes,
            let dylib = changed.first(where: \.allowsResigning),
            try Shell.run("/usr/bin/codesign", ["--verify", "--strict", dylib.destination.path(percentEncoded: false)]).succeeded,
            let deployed = try MachOBuild.hashesIgnoringSignature(of: dylib.destination),
            hashes != deployed
        {
            throw StepFailure(step: String(localized: "Check installed files"),
                              detail: String(localized: "Steam's installed dylib does not match this account's build record. Finish or repair its installation with the app that last installed it."))
        }
        return bundled.isNewer(than: installed) ? .update(differences) : .repair(differences)
    }

    // A reserved tool name does not make a pre-existing script ours. The same
    // header is checked by the Steam writer in compat.c before regenerating run.
    static func checkLaunchers(_ tools: [InstalledTool], in directory: URL) throws {
        let header = Data("#!/bin/sh\n# notproton CrossOver compatibility tool shim\n".utf8)
        for tool in tools {
            let folder = directory.appending(path: tool.name)
            let run = folder.appending(path: "run")
            let refusal = StepFailure(step: RunnerSetup.prepareStep, detail: String(localized: "Cannot safely replace the launcher path \(run.path). Move the existing custom tool aside before continuing."))
            for path in [directory, folder, run] {
                var info = stat()
                guard lstat(path.path(percentEncoded: false), &info) == 0 else {
                    if errno == ENOENT { break }
                    throw refusal
                }
                if path == run {
                    guard info.st_mode & S_IFMT == S_IFREG else { throw refusal }
                    let handle = try FileHandle(forReadingFrom: path)
                    defer { try? handle.close() }
                    guard try handle.read(upToCount: header.count) == header else { throw refusal }
                } else if info.st_mode & S_IFMT != S_IFDIR {
                    throw refusal
                }
            }
        }
    }

    static func files(
        payload: InstallPayload.Located, bridgePayload: BridgePayload.Located,
        app: URL, bridge: URL, signatures: URL, fonts: URL, overlayShim: URL, iconmaker: URL, appinfo: URL,
        ownlaunch: URL,
        pluginHost: URL,
        compatTools: URL, tools: [InstalledTool], runners: URL
    ) -> [File] {
        var files = [
            File(source: payload.dylib, destination: SupportPaths.Steam.deployedDylib(inBundle: app),
                 name: "notproton.dylib", allowsResigning: true),
            File(source: payload.overlayShim, destination: overlayShim, name: "overlay-shim.dylib"),
            File(source: payload.iconmaker, destination: iconmaker, name: "iconmaker", executable: true),
            File(source: payload.appinfo, destination: appinfo, name: "appinfo", executable: true),
            File(source: payload.ownlaunch, destination: ownlaunch, name: "ownlaunch", executable: true),
            File(source: payload.pluginHost, destination: pluginHost, name: "plugin-host.dylib"),
        ]
        files += payload.signatures.map {
            File(source: $0, destination: signatures.appending(path: $0.lastPathComponent),
                 name: "signatures/\($0.lastPathComponent)")
        }
        files += payload.fonts.map {
            File(source: payload.fontsRoot.appending(path: $0), destination: fonts.appending(path: $0),
                 name: "fonts/\($0)", needsClientStopped: false)
        }
        for entry in bridgePayload.sources {
            files += entry.bridgePaths.map {
                File(source: entry.source, destination: bridge.appending(path: $0), name: "bridge/\($0)")
            }
        }
        files += tools.map {
            File(source: payload.run, destination: compatTools.appending(path: "\($0.name)/run"),
                 name: "\($0.name)/run", executable: true)
        }
        for build in Set(tools.map(\.build)).sorted() {
            let root = SupportPaths.clonedRoot(forBuild: build, runners: runners)
            for builtin in RunnerPatcher.builtins(in: root) {
                let path = "\(builtin.arch)/\(builtin.name)"
                if let entry = bridgePayload.sources.first(where: { $0.bridgePaths.contains(path) }) {
                    files.append(File(source: entry.source, destination: root.appending(path: "lib/wine/\(path)"),
                                      name: "crossover-\(build)/\(path)"))
                }
            }
        }
        return files
    }

    static func current(version: String) -> Status {
        do {
            let payload = try InstallPayload.locate()
            let bridge = try BridgePayload.locate()
            let pinned = try pinnedFiles(bridge: SupportPaths.bridge, runners: SupportPaths.runners)
                .filter { Digest.sha256IfPresent($0.destination) != $0.hash }.map(\.name)
            let files = files(payload: payload, bridgePayload: bridge, app: SupportPaths.Steam.app,
                              bridge: SupportPaths.bridge, signatures: SupportPaths.signatures,
                              fonts: SupportPaths.fonts,
                              overlayShim: SupportPaths.overlayShim, iconmaker: SupportPaths.iconmaker,
                              appinfo: SupportPaths.appinfo, ownlaunch: SupportPaths.ownlaunch,
                              pluginHost: SupportPaths.pluginHost,
                              compatTools: SupportPaths.Steam.compatTools,
                              tools: CompatToolList.installed(), runners: SupportPaths.runners)
            let status = try inspect(files: files, bundled: Build(version: version, builtAt: payload.builtAt),
                               installed: readBuild(at: record(beside: SupportPaths.deployedVersion)),
                               legacyVersion: readLegacyVersion(at: SupportPaths.deployedVersion), additionalDifferences: pinned.sorted())
            if !status.blocksInstallation {
                _ = try LauncherFloor(payload: payload, version: version, deployedVersion: SupportPaths.deployedVersion)
            }
            return status
        } catch {
            return .unavailable(error.localizedDescription)
        }
    }

    static func pinnedFiles(bridge: URL, runners: URL) throws -> [(destination: URL, hash: String, name: String)] {
        let manifest = try ValvePackageManifest.bundled()
        var files = manifest.files.map {
            (destination: bridge.appending(path: $0.bridgePath), hash: $0.sha256, name: "bridge/\($0.bridgePath)")
        }
        let list = runners.deletingLastPathComponent().appending(path: "tools")
        let tools = CompatToolList.installed(runners: runners, file: list)
        if !tools.isEmpty || FileManager.default.fileExists(atPath: list.path(percentEncoded: false)) {
            files.append((list, Digest.sha256(of: Data(CompatToolList.contents(tools).utf8)), "tools"))
        }
        for build in RunnerStore.installedBuilds(in: runners) {
            for (arch, hash) in build.patchedNtdll {
                let file = SupportPaths.clonedRoot(forBuild: build.id, runners: runners)
                    .appending(path: "lib/wine/\(arch.rawValue)/ntdll.dll")
                files.append((file, hash, "crossover-\(build.id)/\(arch.rawValue)/ntdll.dll"))
                files.append((NtdllPatcher.stagedCopy(of: arch, build: build.id, in: bridge), hash,
                              "bridge/wine/\(build.id)/\(arch.rawValue)/ntdll.dll"))
            }
        }
        return files
    }
}
