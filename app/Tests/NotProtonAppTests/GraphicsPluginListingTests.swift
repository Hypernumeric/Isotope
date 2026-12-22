import Foundation
import Testing
@testable import NotProtonApp

struct GraphicsPluginListingTests {
    @Test @MainActor
    func generatedLayerConfigsAreReadWithoutMutation() async throws {
        let fm = FileManager.default
        let home = try scratchDirectory("graphics-listing")
        defer { try? fm.removeItem(at: home) }
        let folder = home.appending(path: "Library/Application Support/\(SupportPaths.supportDirName)/plugins")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let layers = GraphicsBackends.layers
        try #require(!layers.isEmpty)
        for layer in layers {
            try GraphicsBackends.conf(for: layer).write(to: folder.appending(path: "\(layer.id).conf"), atomically: true, encoding: .utf8)
        }
        for present in [false, true] {
            let model = PluginsModel(folder: folder, home: home, compatTools: home.appending(path: "tools"))
            await model.load()
            #expect(model.plugins.count == layers.count)
            for layer in layers {
                let name = "\(layer.id).conf"
                let file = try #require(model.plugins.first { $0.url.lastPathComponent == name })
                #expect((model.missing(file) == nil) == present)
                #expect(try String(contentsOf: folder.appending(path: name), encoding: .utf8) == GraphicsBackends.conf(for: layer))
                if !present {
                    let required = folder.appending(path: layer.id).appending(path: layer.requires)
                    try fm.createDirectory(at: required.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Data(layer.id.utf8).write(to: required)
                }
            }
        }
    }
}
