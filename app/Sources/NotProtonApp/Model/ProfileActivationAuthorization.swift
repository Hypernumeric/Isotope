import Foundation

/// Binds an explicit activation approval to the exact saved profile document
/// digest and the independently compiled routing digest. Single-use and
/// thread-safe; no persistence, UI or auto-approval path.
final class ProfileActivationAuthorization: @unchecked Sendable {
    let savedDigest: String
    let routingDigest: String
    let approved: Bool

    private let used = NSLock()
    private var consumed = false

    private init(savedDigest: String, routingDigest: String, approved: Bool) {
        self.savedDigest = savedDigest
        self.routingDigest = routingDigest
        self.approved = approved
    }

    /// Issues an approval only after validating the saved JSON and compiling
    /// its routing with `GameProfileRouting.compile`.
    static func issue(saved: Data, approved: Bool) throws -> ProfileActivationAuthorization {
        let routing = try GameProfileRouting.compile(saved)
        return ProfileActivationAuthorization(savedDigest: Digest.sha256(of: saved),
                                              routingDigest: Digest.sha256(of: Data(routing.utf8)),
                                              approved: approved)
    }

    func consume(saved: Data, routing: Data) throws {
        guard approved else { throw Error.declined }
        try used.withLock {
            guard !consumed else { throw Error.replayedApproval }
            guard Digest.sha256(of: saved) == savedDigest else { throw Error.staleSaved }
            let compiled = try GameProfileRouting.compile(saved)
            guard routing == Data(compiled.utf8), Digest.sha256(of: routing) == routingDigest else { throw Error.staleRouting }
            consumed = true
        }
    }

    enum Error: Swift.Error, Equatable {
        case missingApproval
        case declined
        case staleSaved
        case staleRouting
        case replayedApproval
    }
}