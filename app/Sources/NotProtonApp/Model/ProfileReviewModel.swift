import Foundation
import Observation

// Issue #3G: profile review presentation model. @MainActor @Observable per
// app conventions. Exposes the pending review ID, ordered changes, validation
// errors and save outcomes; confirmation and cancellation bind to the
// displayed review ID; consent is an explicit review-bound decision; saving
// never claims activation.
@MainActor
@Observable
final class ProfileReviewModel {
    enum SaveOutcome: Equatable {
        case savedNotActivated
        case failed(String)
    }

    /// Explicit, review-bound consent decision from the user.
    struct Consent: Equatable {
        let reviewID: UUID
        let approved: Bool
    }

    private let coordinator: ProfileReviewCoordinator
    private(set) var pendingReviewID: UUID?
    private(set) var changes: [ProfileRowChange] = []
    private(set) var validationErrors: [String] = []
    private(set) var saveOutcome: SaveOutcome?

    init(coordinator: ProfileReviewCoordinator) {
        self.coordinator = coordinator
    }

    /// Submits a request. Duplicate submissions preserve the displayed
    /// review; any other failure cancels the coordinator's retained review
    /// so resubmission can create a fresh ID.
    func submit(_ request: Data) {
        validationErrors = []
        saveOutcome = nil
        do {
            let review = try coordinator.submit(request)
            pendingReviewID = review.id
            changes = review.preview.changes
        } catch ProfileReviewCoordinatorError.duplicateSubmission {
            validationErrors = ["duplicate submission"]
        } catch {
            if let displayed = pendingReviewID {
                coordinator.cancel(reviewID: displayed)
            }
            pendingReviewID = nil
            changes = []
            validationErrors = [String(describing: error)]
        }
    }

    /// Explicit user confirmation bound to the displayed review ID and a
    /// review-bound consent decision; never approves implicitly.
    func confirm(reviewID: UUID, consent: Consent) {
        guard reviewID == pendingReviewID else {
            saveOutcome = .failed("stale review \(reviewID)")
            return
        }
        guard consent.reviewID == reviewID else {
            saveOutcome = .failed("consent bound to \(consent.reviewID)")
            return
        }
        do {
            _ = try coordinator.confirm(reviewID: reviewID) { preview in
                guard consent.approved else { return nil }
                return try ProfileEditAuthorization.request(preview: preview) { reviewed in
                    consent.approved && consent.reviewID == self.pendingReviewID && reviewed.changes == self.changes
                }
            }
            saveOutcome = .savedNotActivated
            pendingReviewID = nil
            changes = []
        } catch {
            saveOutcome = .failed(String(describing: error))
            pendingReviewID = nil
            changes = []
        }
    }

    func resetDraftFeedback(error: String? = nil) {
        if let id = pendingReviewID { cancel(reviewID: id) }
        validationErrors = error.map { [$0] } ?? []
        saveOutcome = nil
    }

    /// Cancellation bound to the displayed review ID.
    func cancel(reviewID: UUID) {
        guard reviewID == pendingReviewID else { return }
        coordinator.cancel(reviewID: reviewID)
        pendingReviewID = nil
        changes = []
    }
}