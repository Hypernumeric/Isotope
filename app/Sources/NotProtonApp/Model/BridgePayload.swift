// The Bridge Payload consists of the components Proton uses to 'bridge'
// communication between the game running under Proton and the native
// Steam client. This component of the app deploys them.

import Foundation

enum BridgePayload {
    static let step = String(localized: "Copy the built bridge files")

    struct Entry: Sendable {
        // Two different lsteamclient binaries, one 32 bit and one 64 bit.
        let resource: String
        let bridgePaths: [String]
    }

    static let entries: [Entry] = [
        Entry(resource: "steam.exe", bridgePaths: [
            "steam.exe",
        ]),
        Entry(resource: "x86_64-windows-lsteamclient.dll", bridgePaths: [
            "lsteamclient.dll",
            "x86_64-windows/lsteamclient.dll",
        ]),
        Entry(resource: "aarch64-unix-lsteamclient.so", bridgePaths: [
            "aarch64-unix/lsteamclient.so",
        ]),
        Entry(resource: "x86_64-unix-lsteamclient.so", bridgePaths: [
            "lsteamclient.so",
            "x86_64-unix/lsteamclient.so",
        ]),
        Entry(resource: "i386-windows-lsteamclient.dll", bridgePaths: [
            "i386-windows/lsteamclient.dll",
        ]),
    ]

    private static let driver = "winemac-dxmt-11.18.so"

    private static func fileType(_ url: URL) -> FileAttributeType? {
        try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
    }

    private static func verifiedDriver(_ source: URL) throws -> Data {
        guard fileType(source.deletingLastPathComponent()) == .typeDirectory,
              fileType(source) == .typeRegular,
              let data = try? Data(contentsOf: source), Digest.sha256(of: data) == DXMTVariant.v080.driver else {
            throw StepFailure(step: step, detail: String(localized: "Invalid local driver: \(driver)."))
        }
        return data
    }

    struct Located: Sendable {
        let sources: [(source: URL, bridgePaths: [String])]
    }

    static func locate(root: URL? = nil) throws -> Located {
        let base: URL
        if let root {
            base = root
        } else {
            guard let payloadRoot = try? InstallPayload.root() else {
                throw StepFailure(
                    step: step,
                    detail: String(localized: "Isotope carries no components.")
                )
            }
            base = payloadRoot.appending(path: "bridge")
        }

        let files = FileManager.default
        var missing: [String] = []
        var sources: [(source: URL, bridgePaths: [String])] = []

        for entry in entries {
            let url = base.appending(path: entry.resource)
            if files.fileExists(atPath: url.path(percentEncoded: false)) {
                sources.append((source: url, bridgePaths: entry.bridgePaths))
            } else {
                missing.append(entry.resource)
            }
        }

        guard missing.isEmpty else {
            throw StepFailure(
                step: step,
                detail: String(localized: "Missing components: \(missing.joined(separator: ", ")). Run make app-payload and build the app again.")
            )
        }

        // Keep the optional driver outside the required manifest. Check it before any writes.
        let optional = base.appending(path: driver)
        if fileType(optional) != nil {
            _ = try verifiedDriver(optional)
            sources.insert((source: optional, bridgePaths: [driver]), at: 0)
        }
        return Located(sources: sources)
    }

    struct Outcome: Sendable {
        let staged: [String]
        let unchanged: [String]
    }

    static func stage(
        located: Located,
        bridge: URL = SupportPaths.bridge
    ) throws -> Outcome {
        var staged: [String] = []
        var unchanged: [String] = []

        for entry in located.sources {
            if entry.bridgePaths == [driver] {
                let destination = bridge.appending(path: driver)
                let data = try verifiedDriver(entry.source)
                guard fileType(bridge) != .typeSymbolicLink,
                      fileType(destination) ?? .typeRegular == .typeRegular else {
                    throw StepFailure(step: step, detail: String(localized: "Invalid destination for \(driver)."))
                }
                if Digest.sha256IfPresent(destination) == DXMTVariant.v080.driver {
                    unchanged.append(driver)
                } else {
                    try WriteRefused.catching(destination) { try atomicReplace(destination, with: data, step: step) }
                    staged.append(driver)
                }
                continue
            }
            let sourceHash = try Digest.sha256(of: entry.source)
            for bridgePath in entry.bridgePaths {
                let destination = bridge.appending(path: bridgePath)
                if Digest.sha256IfPresent(destination) == sourceHash {
                    unchanged.append(bridgePath)
                    continue
                }

                try WriteRefused.catching(destination) {
                    try atomicReplace(destination, from: entry.source, step: step)
                }
                staged.append(bridgePath)
            }
        }

        return Outcome(staged: staged, unchanged: unchanged)
    }
}
