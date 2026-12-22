import Foundation
import Testing
@testable import NotProtonApp

struct PackagedHostTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ISOTOPE_PACKAGED_PAYLOAD"] != nil))
    func repairsPackagedHost() throws {
        let path = try #require(ProcessInfo.processInfo.environment["ISOTOPE_PACKAGED_PAYLOAD"])
        let root = URL(filePath: path)
        let payload = try InstallPayload.locate(root: root)
        let bridge = try BridgePayload.locate(root: root.appending(path: "bridge"))
        let work = try scratchDirectory("packaged-host")
        defer { try? FileManager.default.removeItem(at: work) }
        let target = work.appending(path: "plugin-host.dylib")
        let files = DeploymentContent.files(
            payload: payload, bridgePayload: bridge, app: work.appending(path: "Steam.app"),
            bridge: work.appending(path: "bridge"), signatures: work.appending(path: "signatures"),
            fonts: work.appending(path: "fonts"), overlayShim: work.appending(path: "overlay-shim.dylib"),
            iconmaker: work.appending(path: "iconmaker"), appinfo: work.appending(path: "appinfo"),
            ownlaunch: work.appending(path: "ownlaunch"), pluginHost: target,
            compatTools: work.appending(path: "tools"), tools: [], runners: work.appending(path: "runners"))
        let hosts = files.filter { $0.name == "plugin-host.dylib" }
        try #require(hosts.count == 1)
        let host = hosts[0]
        try #require(host.destination == target)
        try #require(host.source == root.appending(path: "plugin-host.dylib"))
        for stale in [false, true] {
            if stale { try Data("stale".utf8).write(to: target) }
            #expect(try !host.matches())
            try SteamInstaller.installIfChanged(host)
            #expect(try host.matches())
            #expect(try Data(contentsOf: target) == Data(contentsOf: host.source))
        }
        for url in [host.source, target] {
            let path = url.path(percentEncoded: false)
            let arch = try Shell.run("/usr/bin/lipo", ["-info", path])
            #expect(arch.stdout.contains("arm64"), "packaged host lacks arm64: \(arch.stdout)")
            #expect(arch.stdout.contains("x86_64"), "packaged host lacks x86_64: \(arch.stdout)")
            let sig = try Shell.run("/usr/bin/codesign", ["--verify", "--strict", path])
            #expect(sig.status == 0, "strict codesign failed: \(sig.stderr)")
        }
    }
}
