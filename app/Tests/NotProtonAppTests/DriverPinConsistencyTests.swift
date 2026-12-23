import Foundation
import Testing

@testable import NotProtonApp

/// The locally built DXMT driver's sha256 is pinned in four places that must
/// never diverge: the Swift variant manifest, the runtime staging script, the
/// app-payload Makefile, and the release link script. A silent divergence
/// would let one path stage a driver another path then rejects.
struct DriverPinConsistencyTests {
    private static let hex = "[0-9a-f]{64}"

    /// Repository-relative path plus the regex that captures the driver pin
    /// from that file's contents. Each anchor is unique within its file.
    private static let pins: [(path: String, pattern: String)] = [
        ("app/Sources/NotProtonApp/Model/DXMTVariant.swift", "driver:\\s*\"(\(hex))\""),
        ("dylib/feats/compat_run.sh", "(\(hex))\\s+x86_64-unix/winemac\\.so"),
        ("Makefile", "(?m)^(?:override )?LOCAL_DRIVER_SHA256[ \\t]*:=[ \\t]*(\(hex))[ \\t]*$"),
        ("bridge/winemac-dxmt/link-release.sh", "winemac-dxmt-11\\.18\\.so\\\\n'\\s*(\(hex))"),
    ]

    private static var repoRoot: URL {
        URL(filePath: #filePath)
            .deletingLastPathComponent()  // DriverPinConsistencyTests.swift
            .deletingLastPathComponent()  // NotProtonAppTests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // app
    }

    /// The driver pin each file declares; nil when a file declares none.
    static func extracted(from contents: [String: String]) -> [String: String?] {
        var result: [String: String?] = [:]
        for pin in pins {
            guard let text = contents[pin.path],
                  let regex = try? NSRegularExpression(pattern: pin.pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else {
                result[pin.path] = nil
                continue
            }
            result[pin.path] = String(text[range])
        }
        return result
    }

    private static func readRepoFiles() throws -> [String: String] {
        var contents: [String: String] = [:]
        for pin in pins {
            let url = repoRoot.appending(path: pin.path)
            contents[pin.path] = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        }
        return contents
    }

    @Test func allFourPinsAgreeWithTheSwiftManifest() throws {
        let extracted = Self.extracted(from: try Self.readRepoFiles())
        let expected = DXMTVariant.v080.driver
        for pin in Self.pins {
            let found = extracted[pin.path]
            #expect(found != nil, "\(pin.path) declares no driver pin")
            #expect(found == expected, "\(pin.path) pins \(found ?? "nothing"), manifest says \(expected)")
        }
    }

    @Test func stagingAndArchiveUseTheManifestPinEvenWithAMakeOverride() throws {
        // Exercise the expanded recipes without staging files or running a build.
        let make = Process()
        make.currentDirectoryURL = Self.repoRoot
        make.executableURL = URL(filePath: "/usr/bin/make")
        let wrong = String(repeating: "0", count: 64)
        make.arguments = ["-n", "app-payload-driver", "packagecheck", "LOCAL_DRIVER_SHA256=\(wrong)"]
        make.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        let pipe = Pipe()
        make.standardOutput = pipe
        try make.run()
        let commands = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        make.waitUntilExit()
        try #require(make.terminationStatus == 0)
        let expected = DXMTVariant.v080.driver
        #expect(commands.contains("pin=\(expected);"))
        #expect(commands.contains("--driver-sha256 \"\(expected)\""))
        #expect(!commands.contains(wrong))
    }

    @Test func aDivergentPinInOneFileIsCaught() throws {
        var contents = try Self.readRepoFiles()
        let victim = "Makefile"
        let wrong = String(repeating: "0", count: 64)
        contents[victim] = contents[victim]!.replacingOccurrences(of: DXMTVariant.v080.driver, with: wrong)
        let extracted = Self.extracted(from: contents)
        #expect(extracted[victim] == wrong)
        for pin in Self.pins where pin.path != victim {
            #expect(extracted[pin.path] == DXMTVariant.v080.driver)
        }
    }

    @Test func aFileThatLosesItsPinIsCaught() throws {
        var contents = try Self.readRepoFiles()
        contents["dylib/feats/compat_run.sh"] = "# pin removed\n"
        let extracted = Self.extracted(from: contents)
        #expect(extracted["dylib/feats/compat_run.sh"] == nil)
        #expect(extracted["Makefile"] == DXMTVariant.v080.driver)
    }
}