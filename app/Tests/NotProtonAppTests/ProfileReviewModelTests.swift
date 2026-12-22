import Testing
import Foundation
@testable import NotProtonApp

@Suite("Profile review presentation model")
@MainActor
struct ProfileReviewModelTests {
    private static let empty = Data("{\"schema\": 1, \"games\": []}".utf8)
    private static let one = Data("{\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}".utf8)
    private static let two = Data("{\"schema\": 1, \"games\": [{\"appid\": 2, \"runner\": \"winehq-staging-11.18\"}]}".utf8)

    private func makeModel() throws -> (ProfileReviewModel, ProfileStore) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("profile-model-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Self.empty.write(to: dir.appendingPathComponent("games.json"))
        let store = ProfileStore(directory: dir)
        return (ProfileReviewModel(coordinator: ProfileReviewCoordinator(store: store)), store)
    }

    private func request(_ proposed: Data) -> Data {
        Data("{\"kind\": \"preview\", \"proposed\": \(String(data: proposed, encoding: .utf8)!)}".utf8)
    }

    @Test("Replacement shows the newest review and its changes")
    func replacement() throws {
        let (model, _) = try makeModel()
        model.submit(request(Self.one))
        let first = model.pendingReviewID
        model.submit(request(Self.two))
        #expect(model.pendingReviewID != first)
        #expect(model.changes.map(\.appid) == [2])
        #expect(model.validationErrors.isEmpty)
    }

    @Test("Stale dialog confirmation fails without writing")
    func staleDialog() throws {
        let (model, store) = try makeModel()
        model.submit(request(Self.one))
        let staleID = model.pendingReviewID!
        model.submit(request(Self.two))
        model.confirm(reviewID: staleID, consent: .init(reviewID: staleID, approved: true))
        #expect(model.saveOutcome == .failed("stale review \(staleID)"))
        #expect(try store.current() == Self.empty)
    }

    @Test("Cancellation clears the displayed review")
    func cancellation() throws {
        let (model, store) = try makeModel()
        model.submit(request(Self.one))
        model.cancel(reviewID: model.pendingReviewID!)
        #expect(model.pendingReviewID == nil)
        #expect(model.changes.isEmpty)
        #expect(try store.current() == Self.empty)
    }

    @Test("Failed save recovers: outcome recorded and resubmission works")
    func failedSaveRecovery() throws {
        let (model, store) = try makeModel()
        model.submit(request(Self.one))
        // make the document stale behind the dialog
        try Self.two.write(to: store.directory.appendingPathComponent("games.json"))
        model.confirm(reviewID: model.pendingReviewID!, consent: .init(reviewID: model.pendingReviewID!, approved: true))
        if case .failed = model.saveOutcome {} else { Issue.record("expected failed outcome") }
        #expect(model.pendingReviewID == nil)
        model.submit(request(Self.one))
        #expect(model.pendingReviewID != nil)
        model.confirm(reviewID: model.pendingReviewID!, consent: .init(reviewID: model.pendingReviewID!, approved: true))
        #expect(model.saveOutcome == .savedNotActivated)
    }

    @Test("Duplicate submission preserves the displayed review")
    func duplicatePreserves() throws {
        let (model, store) = try makeModel()
        model.submit(request(Self.one))
        let displayed = model.pendingReviewID
        model.submit(request(Self.one))
        #expect(model.pendingReviewID == displayed)
        #expect(model.changes.map(\.appid) == [1])
        #expect(model.validationErrors == ["duplicate submission"])
        #expect(try store.current() == Self.empty)
        #expect(!FileManager.default.fileExists(atPath: store.directory.appendingPathComponent("backups").path))
    }

    @Test("Invalid replacement cancels the retained review and resubmits fresh")
    func invalidReplacement() throws {
        let (model, store) = try makeModel()
        model.submit(request(Self.one))
        let displayed = model.pendingReviewID
        model.submit(Data("{\"kind\": \"preview\"}".utf8))
        #expect(model.pendingReviewID == nil)
        #expect(!model.validationErrors.isEmpty)
        model.submit(request(Self.one))
        #expect(model.pendingReviewID != displayed)
        #expect(model.pendingReviewID != nil)
        #expect(try store.current() == Self.empty)
        #expect(!FileManager.default.fileExists(atPath: store.directory.appendingPathComponent("backups").path))
    }

    @Test func mismatchedConsentPreservesReview() throws {
        let (model, store) = try makeModel()
        model.submit(request(Self.one))
        let old = try #require(model.pendingReviewID)
        model.submit(request(Self.two))
        let current = try #require(model.pendingReviewID)
        model.confirm(reviewID: current, consent: .init(reviewID: old, approved: true))
        #expect(model.pendingReviewID == current)
        #expect(model.changes.map(\.appid) == [2])
        #expect(try store.current() == Self.empty)
        #expect(!FileManager.default.fileExists(atPath: store.directory.appendingPathComponent("backups").path))
        model.confirm(reviewID: current, consent: .init(reviewID: current, approved: true))
        #expect(model.saveOutcome == .savedNotActivated)
    }

    @Test("Declined consent leaves storage and backups untouched")
    func declinedConsent() throws {
        let (model, store) = try makeModel()
        model.submit(request(Self.one))
        model.confirm(reviewID: model.pendingReviewID!, consent: .init(reviewID: model.pendingReviewID!, approved: false))
        #expect(model.pendingReviewID == nil)
        #expect(try store.current() == Self.empty)
        #expect(!FileManager.default.fileExists(atPath: store.directory.appendingPathComponent("backups").path))
    }

    @Test("Rollback presents as saved-not-activated and restores")
    func rollbackPresentation() throws {
        let (model, store) = try makeModel()
        let approval = try ProfileEditAuthorization.request(
            preview: try ProfileEditPreview.make(current: Self.empty, proposed: Self.one)) { _ in true }
        _ = try store.save(proposed: Self.one, approval: approval)
        let id = Digest.sha256(of: Self.empty)
        model.submit(Data("{\"kind\": \"rollback\", \"backupId\": \"\(id)\"}".utf8))
        #expect(model.changes.first?.kind == .removed)
        model.confirm(reviewID: model.pendingReviewID!, consent: .init(reviewID: model.pendingReviewID!, approved: true))
        #expect(model.saveOutcome == .savedNotActivated)
        #expect(try store.current() == Self.empty)
    }
}