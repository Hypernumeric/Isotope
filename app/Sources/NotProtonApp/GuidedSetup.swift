import Darwin
import Foundation

// First installs only. Never infer a replacement or upgrade from the preferred build.
struct GuidedSetup: Equatable, Sendable {
    let app: URL
    let wine: URL?

    static func isFirstInstall(_ state: StatusSnapshot) -> Bool {
        state.steam == .notInstalled && !state.installContent.blocksInstallation && state.runner == .none
            && state.installedRunners.isEmpty && state.orphanedRunners.isEmpty && state.damagedRunners.isEmpty
    }

    static func plan(_ state: StatusSnapshot, app: URL) -> Self? {
        guard isFirstInstall(state), !state.steamRunning else { return nil }
        let source = state.crossOver.first {
            if case .supported(let build) = $0.support { return build.id == DXMTVariant.buildID }
            return false
        }
        return Self(app: app, wine: source?.bundle)
    }

    static func checkDriver(payload: URL) throws {
        let driver = payload.appending(path: "bridge/winemac-dxmt-11.18.so")
        var info = stat()
        guard lstat(driver.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              Digest.sha256IfPresent(driver) == DXMTVariant.v080.driver else {
            throw StepFailure(step: "Set up Isotope", detail: "This build lacks the verified DXMT driver. Use a complete build or install Steam integration separately.")
        }
    }

    func matches(_ state: StatusSnapshot, app: URL) -> Bool {
        Self.plan(state, app: app) == self
    }

    // Tests replace desktop callbacks and can supply disposable copies of pinned downloads.
    struct Host: Sendable {
        var running: @Sendable () -> Bool = { SteamBundle.isRunning }
        var register: SteamInstaller.BundleRegistrar = { SteamBundle.register($0) }
        var reset: @Sendable () -> Void = { SteamInstaller.resetInputAccess() }
        var download: @Sendable (URL, String) async throws -> URL = { url, name in
            try await Transfer(label: name).start(url)
        }
    }

    private func checkTarget(_ host: Host, version: String) throws {
        guard SupportPaths.Steam.app == app, !host.running(),
              SteamBundle.deployment(bundledVersion: version, app: app) == .notInstalled,
              !DeploymentContent.current(version: version).blocksInstallation,
              RunnerStore.clonedBuilds().isEmpty else {
            throw StepFailure(step: "Set up Isotope", detail: "Quit Steam and refresh Home. Your installation may have changed.")
        }
        try SteamRepair.verifyValveSignature(app)
        try Self.checkFolders(SupportPaths.support)
        try Self.checkExisting(SupportPaths.support, files: ValvePackageManifest.bundled().files)
    }

    static func checkExisting(_ support: URL, files: [ValveFile]) throws {
        let conflict = StepFailure(step: "Set up Isotope", detail: "Existing Steam integration files found. Use Manual setup and repair in Home instead.")
        var info = stat()
        for name in ["tools", "dylib.version"] {
            guard lstat(support.appending(path: name).path, &info) != 0, errno == ENOENT else { throw conflict }
        }
        for file in files {
            var folder = support.appending(path: "bridge")
            for part in file.bridgePath.split(separator: "/").dropLast() {
                folder.append(path: String(part))
                if lstat(folder.path, &info) == 0 {
                    guard info.st_mode & S_IFMT == S_IFDIR else { throw conflict }
                } else if errno != ENOENT { throw conflict }
            }
            let item = support.appending(path: "bridge/" + file.bridgePath)
            if lstat(item.path, &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFREG, Digest.sha256IfPresent(item) == file.sha256 else { throw conflict }
            } else if errno != ENOENT { throw conflict }
        }
    }

    static func checkFolders(_ support: URL) throws {
        var info = stat()
        let folders = ["plugins", "variants", "variants/\(DXMTVariant.buildID)", "bridge", "runners"]
        for folder in [support] + folders.map({ support.appending(path: $0) }) {
            if lstat(folder.path, &info) == 0 ? info.st_mode & S_IFMT != S_IFDIR : errno != ENOENT {
                throw StepFailure(step: "Set up Isotope", detail: "Check the Isotope folder at \(folder.path). Setup requires ordinary directories, not links.")
            }
        }
        for file in ["plugins/dxmt", "plugins/dxmt.conf", "plugins/" + DXMTVariant.cachedMetal,
                     "variants/\(DXMTVariant.buildID)/dxmt-v0.80"] {
            guard lstat(support.appending(path: file).path, &info) != 0, errno == ENOENT else {
                throw StepFailure(step: "Set up Isotope", detail: "Existing graphics files found. Use the individual setup controls in Home instead.")
            }
        }
    }

    func run(host: Host, version: String, progress: @escaping @Sendable (String) -> Void) async throws {
        try Self.checkFolders(SupportPaths.support)
        let lock = try DeploymentContent.acquireInstallationLock()
        defer { lock.release() }
        try Self.checkDriver(payload: InstallPayload.root())
        try checkTarget(host, version: version)
        guard let build = SupportedRunners.build(id: DXMTVariant.buildID),
              let download = WineBuilds.pinned.first(where: { $0.id == build.id }), download.sha256 != nil,
              let layer = GraphicsBackends.layers.first(where: { $0.id == "dxmt" }), let hash = layer.sha256 else {
            throw StepFailure(step: "Set up Isotope", detail: "Missing verified download information.")
        }
        try DeploymentContent.checkLaunchers(SupportedRunners.tools(for: [build]), in: SupportPaths.Steam.compatTools)
        progress("Downloading DXMT 0.80")
        let archive = try await host.download(layer.url, layer.id)
        defer { try? FileManager.default.removeItem(at: archive) }
        try await Digest.verifySHA256(of: archive, expected: hash, asset: layer.url.lastPathComponent)
        let bundle: URL
        if let wine {
            bundle = wine
        } else {
            progress("Downloading WineHQ Staging 11.18")
            let package = try await host.download(download.url, download.id)
            defer { try? FileManager.default.removeItem(at: package) }
            bundle = try await WineBuilds().unpack(package, for: download)
        }
        let source = CrossOverSource.inspect(bundle: bundle)
        guard case .supported(let detected) = source.support, detected.id == build.id else {
            throw StepFailure(step: "Set up Isotope", detail: "WineHQ Staging 11.18 could not be verified. Refresh Home and try again.")
        }
        try CrossOverSource.verifyPatchInputs(root: source.crossOverRoot, build: build)
        progress("Downloading Steam components")
        try checkTarget(host, version: version)
        _ = try await ValveFetcher.run()
        try Task.checkCancellation()
        try checkTarget(host, version: version)
        progress("Installing Steam integration")
        let result = try SteamInstaller.run(version: version, app: app, holdingInstallationLock: true,
            stopClient: { _, _ in
                guard !host.running() else { throw StepFailure(step: "Set up Isotope", detail: "Quit Steam before continuing.") }
                return false
            }, register: host.register, resetInputAccess: host.reset)
        progress("Setting up WineHQ Staging 11.18")
        _ = try RunnerSetup.run(from: source, version: version, app: app)
        try SteamInstaller.finish(result)
        try Self.checkFolders(SupportPaths.support)
        progress("Preparing DXMT")
        try await GraphicsBackends().installDownloaded(layer, archive: archive)
        let variant = SupportPaths.support.appending(path: "variants/\(build.id)/dxmt-v0.80/CrossOver")
        guard try DXMTVariant.v080.current(variant, build: build, bridge: SupportPaths.bridge),
              try await Self.launchersMatch() else {
            throw StepFailure(step: "Set up Isotope", detail: "Steam integration was installed, but the Isotope launcher or DXMT needs repair. Check Home before playing.")
        }
    }

    @MainActor private static func launchersMatch() throws -> Bool {
        guard let files = ProfileEditorSession.packaged()?.launcherFiles(),
              files.contains(where: { $0.name == "isotope-proton/run" }) else { return false }
        return try files.allSatisfy { try $0.matches() }
    }
}