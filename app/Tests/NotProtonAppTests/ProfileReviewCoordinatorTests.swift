import Testing
import Foundation
@testable import NotProtonApp

@Suite("Profile review coordinator")
struct ProfileReviewCoordinatorTests {
    private static let empty = Data("{\"schema\": 1, \"games\": []}".utf8)
    private static let one = Data("{\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}".utf8)
    private static let two = Data("{\"schema\": 1, \"games\": [{\"appid\": 2, \"runner\": \"winehq-staging-11.18\"}]}".utf8)

    private func makeStore() throws -> (ProfileStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("profile-review-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Self.empty.write(to: dir.appendingPathComponent("games.json"))
        return (ProfileStore(directory: dir), dir)
    }

    private static func canonical(_ data: Data) -> Data {
        let object = try! JSONSerialization.jsonObject(with: data)
        return try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    private func request(_ proposed: Data) -> Data {
        Data("{\"kind\": \"preview\", \"proposed\": \(String(data: proposed, encoding: .utf8)!)}".utf8)
    }

    @Test("Confirmed preview saves the exact proposed bytes")
    func confirmedSave() throws {
        let (store, _) = try makeStore()
        let coordinator = ProfileReviewCoordinator(store: store)
        try coordinator.submit(request(Self.one))
        _ = try coordinator.confirm { preview in try ProfileEditAuthorization.request(preview: preview) { _ in true } }
        #expect(try store.current() == Self.canonical(Self.one))
    }

    @Test("Cancellation invalidates the pending review")
    func cancelled() throws {
        let (store, _) = try makeStore()
        let coordinator = ProfileReviewCoordinator(store: store)
        try coordinator.submit(request(Self.one))
        coordinator.cancel()
        do {
            _ = try coordinator.confirm { preview in try ProfileEditAuthorization.request(preview: preview) { _ in true } }
            Issue.record("cancelled review confirmed")
        } catch let error as ProfileReviewCoordinatorError {
            #expect(error == .noPendingReview)
        }
        #expect(try store.current() == Self.empty)
    }

    @Test("Changed proposal replaces the pending review")
    func changedProposal() throws {
        let (store, _) = try makeStore()
        let coordinator = ProfileReviewCoordinator(store: store)
        try coordinator.submit(request(Self.one))
        try coordinator.submit(request(Self.two))
        _ = try coordinator.confirm { preview in try ProfileEditAuthorization.request(preview: preview) { _ in true } }
        #expect(try store.current() == Self.canonical(Self.two))
    }

    @Test("Document change after submission makes confirmation stale")
    func staleDocument() throws {
        let (store, dir) = try makeStore()
        let coordinator = ProfileReviewCoordinator(store: store)
        try coordinator.submit(request(Self.one))
        try Self.two.write(to: dir.appendingPathComponent("games.json"))
        do {
            _ = try coordinator.confirm { preview in try ProfileEditAuthorization.request(preview: preview) { _ in true } }
            Issue.record("stale document confirmed")
        } catch let error as ProfileReviewCoordinatorError {
            #expect(error == .staleDocument)
        }
        #expect(try store.current() == Self.two)
    }

    @Test("Rollback review restores through the coordinator")
    func rollbackReview() throws {
        let (store, _) = try makeStore()
        let approval = try ProfileEditAuthorization.request(
            preview: try ProfileEditPreview.make(current: Self.empty, proposed: Self.one)) { _ in true }
        _ = try store.save(proposed: Self.one, approval: approval)
        let id = Digest.sha256(of: Self.empty)
        let coordinator = ProfileReviewCoordinator(store: store)
        try coordinator.submit(Data("{\"kind\": \"rollback\", \"backupId\": \"\(id)\"}".utf8))
        _ = try coordinator.confirm { preview in try ProfileEditAuthorization.request(preview: preview) { _ in true } }
        #expect(try store.current() == Self.empty)
    }

    @Test("Declined confirmation clears the review")
    func declined() throws {
        let (store, _) = try makeStore()
        let coordinator = ProfileReviewCoordinator(store: store)
        try coordinator.submit(request(Self.one))
        do {
            _ = try coordinator.confirm { _ in nil }
            Issue.record("declined not raised")
        } catch let error as ProfileReviewCoordinatorError {
            #expect(error == .declined)
        }
        do {
            _ = try coordinator.confirm { preview in try ProfileEditAuthorization.request(preview: preview) { _ in true } }
            Issue.record("declined review reusable")
        } catch let error as ProfileReviewCoordinatorError {
            #expect(error == .noPendingReview)
        }
        #expect(try store.current() == Self.empty)
        #expect(!FileManager.default.fileExists(atPath: store.directory.appendingPathComponent("backups").path))
    }

    @Test("Cancellation during confirmation saves nothing")
    func cancelDuringConfirm() throws {
        let (store, _) = try makeStore()
        let coordinator = ProfileReviewCoordinator(store: store)
        try coordinator.submit(request(Self.one))
        do {
            _ = try coordinator.confirm { preview in
                coordinator.cancel()
                return try ProfileEditAuthorization.request(preview: preview) { _ in true }
            }
            Issue.record("cancelled during confirm saved")
        } catch let error as ProfileReviewCoordinatorError {
            #expect(error == .noPendingReview)
        }
        #expect(try store.current() == Self.empty)
        #expect(!FileManager.default.fileExists(atPath: store.directory.appendingPathComponent("backups").path))
    }

    @Test("Replacement during confirmation invalidates the old confirmation")
    func replaceDuringConfirm() throws {
        let (store, _) = try makeStore()
        let coordinator = ProfileReviewCoordinator(store: store)
        try coordinator.submit(request(Self.one))
        do {
            _ = try coordinator.confirm { preview in
                try coordinator.submit(request(Self.two))
                return try ProfileEditAuthorization.request(preview: preview) { _ in true }
            }
            Issue.record("superseded confirmation saved")
        } catch let error as ProfileReviewCoordinatorError {
            #expect(error == .noPendingReview)
        }
        #expect(try store.current() == Self.empty)
        // the newly submitted review survives and can still be confirmed
        _ = try coordinator.confirm { preview in try ProfileEditAuthorization.request(preview: preview) { _ in true } }
        #expect(try store.current() == Self.canonical(Self.two))
    }

    @Test("Recursive confirmation is rejected")
    func recursive() throws {
        let (store, _) = try makeStore()
        let coordinator = ProfileReviewCoordinator(store: store)
        try coordinator.submit(request(Self.one))
        do {
            _ = try coordinator.confirm { _ in
                _ = try coordinator.confirm { _ in nil }
                return nil
            }
            Issue.record("recursive confirm accepted")
        } catch let error as ProfileReviewCoordinatorError {
            #expect(error == .recursiveConfirmation)
        }
    }

    @Test("Duplicate submissions are rejected")
    func duplicate() throws {
        let (store, _) = try makeStore()
        let coordinator = ProfileReviewCoordinator(store: store)
        try coordinator.submit(request(Self.one))
        do {
            try coordinator.submit(request(Self.one))
            Issue.record("duplicate accepted")
        } catch let error as ProfileReviewCoordinatorError {
            #expect(error == .duplicateSubmission)
        }
    }

    @Test func decliningSupersededReviewPreservesReplacement() throws {
        let (store, dir) = try makeStore()
        let c = ProfileReviewCoordinator(store: store)
        try c.submit(request(Self.one))
        #expect(throws: ProfileReviewCoordinatorError.noPendingReview) {
            _ = try c.confirm { _ in
                try c.submit(request(Self.two))
                return nil
            }
        }
        #expect(try store.current() == Self.empty)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("backups").path))
        try c.confirm { preview in try ProfileEditAuthorization.request(preview: preview) { _ in true } }
        #expect(try store.current() == Self.canonical(Self.two))
    }

    @Test func staleDialogCannotAffectNewReview() throws {
        let (store, _) = try makeStore()
        let c = ProfileReviewCoordinator(store: store)
        let old = try c.submit(request(Self.one))
        let next = try c.submit(request(Self.two))
        c.cancel(reviewID: old.id)
        #expect(throws: ProfileReviewCoordinatorError.noPendingReview) {
            _ = try c.confirm(reviewID: old.id) { _ in Issue.record("stale callback"); return nil }
        }
        #expect(try store.current() == Self.empty)
        try c.confirm(reviewID: next.id) { preview in try ProfileEditAuthorization.request(preview: preview) { _ in true } }
        #expect(try store.current() == Self.canonical(Self.two))
    }

    @Test func coordinatorRecoversAfterStoreThrows() throws {
        let (store, dir) = try makeStore()
        let c = ProfileReviewCoordinator(store: store)
        try c.submit(request(Self.one))
        let other = try ProfileEditPreview.make(current: Self.empty, proposed: Self.canonical(Self.two))
        #expect(throws: ProfileEditAuthorizationError.changedProposal) {
            _ = try c.confirm { _ in try ProfileEditAuthorization.request(preview: other) { _ in true } }
        }
        #expect(try store.current() == Self.empty)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("backups").path))
        try c.submit(request(Self.one))
        try c.confirm { preview in try ProfileEditAuthorization.request(preview: preview) { _ in true } }
        #expect(try store.current() == Self.canonical(Self.one))
    }
}
