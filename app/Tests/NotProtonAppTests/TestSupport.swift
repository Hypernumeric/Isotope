import Foundation
import Testing

@testable import NotProtonApp

/// Resolve one shipped payload for every package test. A separately supplied
/// path opts into the archive fixtures, not a second set of app resources.
enum PackagedFixture {
    private static func path(_ key: String) -> URL? {
        guard let value = ProcessInfo.processInfo.environment[key], !value.isEmpty else { return nil }
        return URL(filePath: value)
    }

    static let app = path("ISOTOPE_PACKAGED_APP")
    private static let explicitPayload = path("ISOTOPE_PACKAGED_PAYLOAD")
    static let hasPayload = app != nil || explicitPayload != nil
    static let archiveTestsRequested = explicitPayload != nil
    static let expectsDriver = path("ISOTOPE_DRIVER") != nil

    static func payload() throws -> URL {
        guard let app else { return try #require(explicitPayload) }
        let bundle = app.appending(path: "Contents/Resources/NotProtonApp_NotProtonApp.bundle")
        let roots = ["payload", "Contents/Resources/payload"].map { bundle.appending(path: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        try #require(roots.count == 1, "Expected one packaged payload")
        let shipped = try #require(roots.first)
        if let explicitPayload {
            try #require(shipped.resolvingSymlinksInPath().path == explicitPayload.resolvingSymlinksInPath().path,
                         "ISOTOPE_PACKAGED_PAYLOAD does not belong to ISOTOPE_PACKAGED_APP")
        }
        return shipped
    }
}

func scratchDirectory(_ label: String) throws -> URL {
    let url = URL.temporaryDirectory.appending(path: "np-\(label)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func isolatedValveDownloads(in work: URL) throws -> URL {
    let downloads = work.appending(path: "downloads")
    try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
    if let bundle = try ValvePackageManifest.bundled().bundle {
        let cached = SupportPaths.packageDownloads.appending(path: bundle.file)
        let destination = downloads.appending(path: bundle.file)
        if FileManager.default.fileExists(atPath: cached.path),
           !FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.copyItem(at: cached, to: destination)
        }
    }
    return downloads
}
