import Foundation

// Issue #3F: headless profile review coordinator. Accepts validated edit and
// rollback requests, retains exact proposed bytes and the reviewed preview,
// requires explicit confirmation before saving or rolling back, and
// invalidates pending approval on proposal change, document change or
// cancellation. Confirmation is bound to a unique review identity and
// rechecked after the confirmation callback. Reuses authorization,
// persistence and rollback; no internal auto-approval closures.
enum ProfileReviewCoordinatorError: Error, Equatable {
    case noPendingReview
    case duplicateSubmission
    case staleDocument
    case declined
    case recursiveConfirmation
}

final class ProfileReviewCoordinator {
    struct Review: Sendable {
        let id: UUID
        let preview: ProfileEditPreview
    }

    private struct Pending {
        let review: Review
        let request: ProfileEditRequest.Kind
    }

    private let store: ProfileStore
    private let lock = NSLock()
    private var pending: Pending?
    private var confirming = false

    init(store: ProfileStore) { self.store = store }

    @discardableResult
    func submit(_ request: Data) throws -> Review {
        try lock.withLock {
            let kind = try ProfileEditRequest.parse(request)
            let result = try ProfileEditRequest.handle(kind, store: store)
            let preview = ProfileEditPreview(beforeDigest: result.beforeDigest,
                                             afterDigest: result.afterDigest, changes: result.changes)
            if let pending, pending.request == kind, pending.review.preview == preview {
                throw ProfileReviewCoordinatorError.duplicateSubmission
            }
            let review = Review(id: UUID(), preview: preview)
            pending = Pending(review: review, request: kind)
            return review
        }
    }

    // A delayed UI action must supply the identity shown in its dialog.
    @discardableResult
    func confirm(reviewID: UUID? = nil, confirm: (ProfileEditPreview) throws -> ProfileEditApproval?) throws -> Data {
        let selected: Pending = try lock.withLock {
            guard !confirming else { throw ProfileReviewCoordinatorError.recursiveConfirmation }
            guard let pending, reviewID == nil || reviewID == pending.review.id else {
                throw ProfileReviewCoordinatorError.noPendingReview
            }
            confirming = true
            return pending
        }
        // Never hold the lock across client code. Only consume the selected review.
        let decision = Result { try confirm(selected.review.preview) }
        return try lock.withLock {
            defer { confirming = false }
            guard pending?.review.id == selected.review.id else {
                throw ProfileReviewCoordinatorError.noPendingReview
            }
            pending = nil
            guard let approval = try decision.get() else { throw ProfileReviewCoordinatorError.declined }
            guard Digest.sha256(of: try store.current()) == selected.review.preview.beforeDigest else {
                throw ProfileReviewCoordinatorError.staleDocument
            }
            switch selected.request {
            case .preview(let bytes):
                return try store.save(proposed: bytes, approval: approval)
            case .rollbackPreview(let id):
                return try ProfileRollback.rollback(store: store, backupID: id, approval: approval)
            }
        }
    }

    func cancel(reviewID: UUID? = nil) {
        lock.withLock {
            if reviewID == nil || pending?.review.id == reviewID { pending = nil }
        }
    }
}
