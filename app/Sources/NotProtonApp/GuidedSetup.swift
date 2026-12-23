import Darwin
import Foundation

// First installs only. Never infer a replacement or upgrade from the preferred build.
struct GuidedSetup: Equatable, Sendable {
    enum Graphics: Sendable {
        case wine, sharedDXMT

        var label: String {
            switch self {
            case .wine: String(localized: "WineHQ Staging 11.18 (standard graphics)")
            case .sharedDXMT: String(localized: "WineHQ Staging 11.18 and DXMT")
            }
        }
    }

    let app: URL
    let wine: URL?
    let graphics: Graphics

    var confirmation: String {
        let source = wine.map { String(localized: "Use WineHQ Staging 11.18 at \($0.path).") }
            ?? String(localized: "Download WineHQ Staging 11.18 to ~/Applications.")
        let components = switch graphics {
        case .wine: String(localized: "Download Steam components and use standard WineHQ graphics without DXMT.")
        case .sharedDXMT: String(localized: "Download Steam components and DXMT 0.80.")
        }
        return String(localized: "\(source) \(components) Isotope will modify and re-sign \(app.path). macOS may ask for controller permission again. Keep Steam closed until setup finishes. You can restore Steam with Repair Steam.")
    }

    static func isFirstInstall(_ state: StatusSnapshot) -> Bool {
        state.steam == .notInstalled && !state.installContent.blocksInstallation && state.runner == .none
            && state.installedRunners.isEmpty && state.orphanedRunners.isEmpty && state.damagedRunners.isEmpty
    }

    static func plan(_ state: StatusSnapshot, app: URL) -> Self? {
        guard isFirstInstall(state), !state.steamRunning, let graphics = state.setupGraphics else { return nil }
        let source = state.crossOver.first {
            if case .supported(let build) = $0.support { return build.id == DXMTVariant.buildID }
            return false
        }
        return Self(app: app, wine: source?.bundle, graphics: graphics)
    }

    // A driver-free package is supported. A broken or inaccessible driver is not.
    static func graphics(in payload: URL) throws -> Graphics {
        let bridge = payload.appending(path: "bridge")
        let invalid = StepFailure(step: step, detail: String(localized: "Isotope’s setup files are incomplete. Rebuild or replace the app."))
        var info = stat()
        for folder in [payload, bridge] {
            guard lstat(folder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { throw invalid }
        }
        let files = try InstallPayload.locate(root: payload)
        let required = [files.dylib, files.overlayShim, files.iconmaker, files.appinfo, files.ownlaunch,
                        files.pluginHost, files.run] + BridgePayload.entries.map { bridge.appending(path: $0.resource) }
        for file in required {
            guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0 else { throw invalid }
        }
        if lstat(bridge.appending(path: driver).path, &info) != 0 {
            guard errno == ENOENT else { throw invalid }
            return .wine
        }
        try checkDriver(payload: payload)
        return .sharedDXMT
    }

    func verifyPackage(_ payload: URL) throws {
        guard try Self.graphics(in: payload) == graphics else {
            throw StepFailure(step: Self.step, detail: String(localized: "Setup changed. Refresh Home and review the new settings."))
        }
    }

    private static let step = String(localized: "Set up Isotope")
    private static let driver = "winemac-dxmt-11.18.so"

    static func checkDriver(payload: URL) throws {
        let driver = payload.appending(path: "bridge/" + Self.driver)
        var info = stat()
        guard lstat(driver.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              Digest.sha256IfPresent(driver) == DXMTVariant.v080.driver else {
            throw StepFailure(step: Self.step, detail: String(localized: "The DXMT driver could not be verified. Rebuild or replace Isotope."))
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
        try verifyPackage(InstallPayload.root())
        guard SupportPaths.Steam.app == app, !host.running(),
              SteamBundle.deployment(bundledVersion: version, app: app) == .notInstalled,
              !DeploymentContent.current(version: version).blocksInstallation,
              RunnerStore.clonedBuilds().isEmpty else {
            throw StepFailure(step: Self.step, detail: String(localized: "Quit Steam and refresh Home. Your installation may have changed."))
        }
        try SteamRepair.verifyValveSignature(app)
        try Self.checkFolders(SupportPaths.support)
        try Self.checkExisting(SupportPaths.support, files: ValvePackageManifest.bundled().files)
    }

    static func checkExisting(_ support: URL, files: [ValveFile]) throws {
        let conflict = StepFailure(step: Self.step, detail: String(localized: "Existing Steam integration files found. Use Manual setup and repair in Home instead."))
        var info = stat()
        for name in ["tools", "dylib.version", "bridge/" + driver] {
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
                throw StepFailure(step: Self.step, detail: String(localized: "Check the Isotope folder at \(folder.path). Setup requires ordinary directories, not links."))
            }
        }
        for file in ["plugins/dxmt", "plugins/dxmt.conf", "plugins/" + DXMTVariant.cachedMetal,
                     "variants/\(DXMTVariant.buildID)/dxmt-v0.80"] {
            guard lstat(support.appending(path: file).path, &info) != 0, errno == ENOENT else {
                throw StepFailure(step: Self.step, detail: String(localized: "Existing graphics files found. Use the individual setup controls in Home instead."))
            }
        }
    }

    func run(host: Host, version: String, progress: @escaping @Sendable (String) -> Void) async throws {
        try Self.checkFolders(SupportPaths.support)
        let lock = try DeploymentContent.acquireInstallationLock()
        defer { lock.release() }
        try checkTarget(host, version: version)
        guard let build = SupportedRunners.build(id: DXMTVariant.buildID),
              let download = WineBuilds.pinned.first(where: { $0.id == build.id }), download.sha256 != nil else {
            throw StepFailure(step: Self.step, detail: String(localized: "Missing verified download information."))
        }
        try DeploymentContent.checkLaunchers(SupportedRunners.tools(for: [build]), in: SupportPaths.Steam.compatTools)
        var dxmt: (layer: GraphicsLayer, archive: URL)?
        defer { if let dxmt { try? FileManager.default.removeItem(at: dxmt.archive) } }
        if graphics == .sharedDXMT {
            guard let layer = GraphicsBackends.layers.first(where: { $0.id == "dxmt" }), let hash = layer.sha256 else {
                throw StepFailure(step: Self.step, detail: String(localized: "Missing verified download information."))
            }
            progress(String(localized: "Downloading DXMT 0.80"))
            let archive = try await host.download(layer.url, layer.id)
            dxmt = (layer, archive)
            try await Digest.verifySHA256(of: archive, expected: hash, asset: layer.url.lastPathComponent)
        }
        let bundle: URL
        if let wine {
            bundle = wine
        } else {
            progress(String(localized: "Downloading WineHQ Staging 11.18"))
            let package = try await host.download(download.url, download.id)
            defer { try? FileManager.default.removeItem(at: package) }
            bundle = try await WineBuilds().unpack(package, for: download)
        }
        let source = CrossOverSource.inspect(bundle: bundle)
        guard case .supported(let detected) = source.support, detected.id == build.id else {
            throw StepFailure(step: Self.step, detail: String(localized: "WineHQ Staging 11.18 could not be verified. Refresh Home and try again."))
        }
        try CrossOverSource.verifyPatchInputs(root: source.crossOverRoot, build: build)
        progress(String(localized: "Downloading Steam components"))
        try checkTarget(host, version: version)
        _ = try await ValveFetcher.run()
        try Task.checkCancellation()
        try checkTarget(host, version: version)
        progress(String(localized: "Installing Steam integration"))
        let result = try SteamInstaller.run(version: version, app: app, holdingInstallationLock: true,
            stopClient: { _, _ in
                guard !host.running() else { throw StepFailure(step: Self.step, detail: String(localized: "Quit Steam before continuing.")) }
                return false
            }, register: host.register, resetInputAccess: host.reset)
        progress(String(localized: "Setting up WineHQ Staging 11.18"))
        _ = try RunnerSetup.run(from: source, version: version, app: app)
        try SteamInstaller.finish(result)
        try Self.checkFolders(SupportPaths.support)
        if let dxmt {
            progress(String(localized: "Preparing DXMT"))
            try await GraphicsBackends().installDownloaded(dxmt.layer, archive: dxmt.archive)
            let variant = SupportPaths.support.appending(path: "variants/\(build.id)/dxmt-v0.80/CrossOver")
            guard try DXMTVariant.v080.current(variant, build: build, bridge: SupportPaths.bridge) else {
                throw StepFailure(step: Self.step, detail: String(localized: "Steam integration was installed, but DXMT needs repair. Check Home before playing."))
            }
        }
        guard try await Self.launchersMatch() else {
            throw StepFailure(step: Self.step, detail: String(localized: "Steam integration was installed, but the Isotope launcher needs repair. Check Home before playing."))
        }
    }

    @MainActor private static func launchersMatch() throws -> Bool {
        guard let files = ProfileEditorSession.packaged()?.launcherFiles(),
              files.contains(where: { $0.name == "isotope-proton/run" }) else { return false }
        return try files.allSatisfy { try $0.matches() }
    }
}