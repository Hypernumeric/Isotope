// Clones CrossOver, throws it in bridge, invokes ntdll patch,

import Foundation

enum RunnerSetup {

    enum Phase: Sendable {
        case cloning
        case staging
        case patching
        case finished

        var label: String {
            switch self {
            case .cloning: String(localized: "Copying Wine")
            case .staging: String(localized: "Patching")
            case .patching: String(localized: "Installing compatibility tool")
            case .finished: String(localized: "Done")
            }
        }
    }

    struct Outcome: Sendable {
        let build: RunnerBuild
        let staged: [WineArch]
        let installed: RunnerPatcher.Outcome
        var toolsChanged = false
        var launcherCreated = false
        var variantCreated = false
        var dxmtWarning: String?

        var stagedNothing: Bool {
            staged.isEmpty && installed.wroteNothing && !toolsChanged && !launcherCreated && !variantCreated
        }
    }

    static func run(
        from install: CrossOverInstall,
        replacingExisting: Bool = false,
        payload suppliedPayload: InstallPayload.Located? = nil,
        version: String = AppVersion.bundled,
        deployedVersion: URL = SupportPaths.deployedVersion,
        app: URL = SupportPaths.Steam.app,
        compatTools: URL = SupportPaths.Steam.compatTools,
        report: @Sendable (Phase) -> Void = { _ in }
    ) throws -> Outcome {
        // Both production callers hold the installation lock through clone and setup.
        let payload = try suppliedPayload ?? InstallPayload.locate()
        let bundled = DeploymentContent.Build(version: version, builtAt: payload.builtAt)
        try checkDeployment(bundled: bundled, deployedVersion: deployedVersion)
        let floor = try DeploymentContent.LauncherFloor(payload: payload, version: version, deployedVersion: deployedVersion)
        // Steam rewrites run from its embedded copy on startup. A standalone
        // repair must not publish a script that the installed writer will undo.
        let writer = DeploymentContent.File(source: payload.dylib, destination: SupportPaths.Steam.deployedDylib(inBundle: app),
                                            name: SupportPaths.dylibName, allowsResigning: true)
        var info = stat()
        if lstat(writer.destination.path(percentEncoded: false), &info) == 0 || errno != ENOENT {
            guard try writer.matches() else {
                throw StepFailure(step: prepareStep, detail: String(localized: "Update or repair the Steam installation in Home before setting up this runner."))
            }
        }
        let support = deployedVersion.deletingLastPathComponent()
        let runners = support.appending(path: "runners")
        if case .supported(let build) = install.support {
            try DeploymentContent.checkLaunchers(SupportedRunners.tools(for: [build]), in: compatTools)
        }
        report(.cloning)
        let build = try RunnerInstaller.clone(from: install, replacingExisting: replacingExisting, runners: runners)
        return try prepare(build, runners: runners, bridge: support.appending(path: "bridge"),
                           toolList: support.appending(path: "tools"), compatTools: compatTools,
                           runScript: { payload.run }, beforeLaunchers: floor.reserve, report: report)
    }

    static let prepareStep = String(localized: "Set up compatibility tool")

    static func checkDeployment(bundled: DeploymentContent.Build, deployedVersion: URL) throws {
        let record = DeploymentContent.record(beside: deployedVersion)
        let status = try DeploymentContent.inspect(
            files: [], bundled: bundled, installed: DeploymentContent.readBuild(at: record),
            legacyVersion: DeploymentContent.readLegacyVersion(at: deployedVersion))
        guard status != .newerInstalled else {
            throw StepFailure(step: prepareStep, detail: String(localized: "A newer build is installed. Use that build to set up or repair the runner."))
        }
    }

    static func prepare(
        _ build: RunnerBuild,
        runners: URL = SupportPaths.runners,
        bridge: URL = SupportPaths.bridge,
        toolList: URL = SupportPaths.toolList,
        compatTools: URL = SupportPaths.Steam.compatTools,
        runScript: () throws -> URL = { try InstallPayload.locate().run },
        beforeLaunchers: () throws -> Void = {},
        verify: (RunnerBuild, URL) throws -> Void = RunnerInstaller.verifyClone,
        stage: (RunnerBuild, URL, URL) throws -> [WineArch] = {
            try NtdllPatcher.stage(build: $0, runnerRoot: $1, bridge: $2)
        },
        patch: (RunnerBuild, URL, URL) throws -> RunnerPatcher.Outcome = {
            try RunnerPatcher.install(build: $0, root: $1, bridge: $2)
        },
        report: @Sendable (Phase) -> Void = { _ in }
    ) throws -> Outcome {
        guard RunnerInstaller.hasClone(forBuild: build.id, runners: runners) else {
            throw StepFailure(
                step: prepareStep, detail: String(localized: "Build \(build.displayVersion) has not been set up.")
            )
        }

        let root = SupportPaths.clonedRoot(forBuild: build.id, runners: runners)
        try verify(build, root)

        report(.staging)
        let staged = try stage(build, root, bridge)

        report(.patching)
        var outcome = Outcome(build: build, staged: staged, installed: try patch(build, root, bridge))
        // A missing script can hide a linked directory even on an unselected build.
        // Validate every new destination before publishing the tool list or receipt.
        let tools = CompatToolList.installed(runners: runners, file: toolList)
        let missing = tools.filter { tool in
            let run = compatTools.appending(path: "\(tool.name)/run")
            return !FileManager.default.fileExists(atPath: run.path(percentEncoded: false))
        }
        try DeploymentContent.checkLaunchers(missing, in: compatTools)
        let missingNames = Set(missing.map(\.name))
        try beforeLaunchers()
        outcome.toolsChanged = try CompatToolList.sync(
            runners: runners, bridge: bridge, file: toolList, compatTools: compatTools
        )
        for tool in tools {
            let refresh = tool.build == build.id && build.id.hasPrefix("winehq-")
            guard refresh || missingNames.contains(tool.name) else { continue }
            let run = compatTools.appending(path: "\(tool.name)/run")
            let launcher = DeploymentContent.File(
                source: try runScript(), destination: run, name: "\(tool.name)/run", executable: true)
            if try SteamInstaller.installIfChanged(launcher) { outcome.launcherCreated = true }
        }

        // Finish installing the stock tool before reporting an invalid optional runtime.
        outcome.variantCreated = try DXMTVariant.v080.prepare(build, runners: runners, bridge: bridge)
        if build.id == DXMTVariant.buildID {
            outcome.dxmtWarning = DXMTVariant.v080.missingDriverWarning(runners: runners, bridge: bridge)
        }
        report(.finished)
        return outcome
    }
}