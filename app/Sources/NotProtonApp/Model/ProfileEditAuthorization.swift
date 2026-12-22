import Foundation
import Synchronization

// Issue #3B: consent-bound edit authorization. Approval binds to both
// exact-byte digests and the reviewed change set, is single-use and
// in-memory, with an injectable confirmation boundary for headless tests.
// Authorization recomputes the validated preview and requires exact equality.
// No production auto-approval path exists.
enum ProfileEditAuthorizationError: Error, Equatable {
    case missingApproval
    case notApproved
    case changedProposal
    case staleCurrent
    case replayedApproval
    case reviewedChangesMismatch
}

final class ProfileEditApproval: Sendable {
    let beforeDigest: String
    let afterDigest: String
    let changes: [ProfileRowChange]
    fileprivate let used = Mutex(false)
    fileprivate init(beforeDigest: String, afterDigest: String, changes: [ProfileRowChange]) {
        self.beforeDigest = beforeDigest
        self.afterDigest = afterDigest
        self.changes = changes
    }
}

enum ProfileEditAuthorization {
    /// Confirmation boundary: returns true only on explicit user consent.
    static func request(preview: ProfileEditPreview,
                        confirm: (ProfileEditPreview) -> Bool) throws -> ProfileEditApproval {
        guard confirm(preview) else { throw ProfileEditAuthorizationError.notApproved }
        return ProfileEditApproval(beforeDigest: preview.beforeDigest,
                                   afterDigest: preview.afterDigest,
                                   changes: preview.changes)
    }

    /// The only authorization path. Recomputes the validated preview from the
    /// supplied documents and requires exact equality of digests and reviewed
    /// changes; consumption is serialized and single-use.
    static func commit(current: Data, proposed: Data,
                       approval: ProfileEditApproval?) throws {
        guard let approval else { throw ProfileEditAuthorizationError.missingApproval }
        try approval.used.withLock { used in
            guard !used else { throw ProfileEditAuthorizationError.replayedApproval }
            guard Digest.sha256(of: current) == approval.beforeDigest else {
                throw ProfileEditAuthorizationError.staleCurrent
            }
            guard Digest.sha256(of: proposed) == approval.afterDigest else {
                throw ProfileEditAuthorizationError.changedProposal
            }
            let preview = try ProfileEditPreview.make(current: current, proposed: proposed)
            guard preview.changes == approval.changes else {
                throw ProfileEditAuthorizationError.reviewedChangesMismatch
            }
            used = true
        }
    }
}
