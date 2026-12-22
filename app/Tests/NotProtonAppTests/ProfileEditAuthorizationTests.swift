import Testing
import Foundation
import Synchronization
@testable import NotProtonApp

@Suite("Profile edit authorization")
struct ProfileEditAuthorizationTests {
    private static let empty = Data("{\"schema\": 1, \"games\": []}".utf8)
    private static let one = Data("{\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}".utf8)

    @Test("Approved edit commits once and binds to both digests")
    func happyPath() throws {
        let preview = try ProfileEditPreview.make(current: Self.empty, proposed: Self.one)
        let approval = try ProfileEditAuthorization.request(preview: preview) { _ in true }
        try ProfileEditAuthorization.commit(current: Self.empty, proposed: Self.one, approval: approval)
    }

    @Test("Missing approval is rejected")
    func missingApproval() {
        do {
            try ProfileEditAuthorization.commit(current: Self.empty, proposed: Self.one, approval: nil)
            Issue.record("missing approval accepted")
        } catch let error as ProfileEditAuthorizationError {
            #expect(error == .missingApproval)
        } catch { Issue.record("wrong error \(error)") }
    }

    @Test("Declined confirmation produces no approval")
    func notApproved() {
        let preview = try! ProfileEditPreview.make(current: Self.empty, proposed: Self.one)
        do {
            _ = try ProfileEditAuthorization.request(preview: preview) { _ in false }
            Issue.record("declined confirmation approved")
        } catch let error as ProfileEditAuthorizationError {
            #expect(error == .notApproved)
        } catch { Issue.record("wrong error \(error)") }
    }

    @Test("Changed proposal and stale current are rejected")
    func changedAndStale() throws {
        let preview = try ProfileEditPreview.make(current: Self.empty, proposed: Self.one)
        let approval = try ProfileEditAuthorization.request(preview: preview) { _ in true }
        do {
            try ProfileEditAuthorization.commit(current: Self.empty, proposed: Self.empty, approval: approval)
            Issue.record("changed proposal accepted")
        } catch let error as ProfileEditAuthorizationError {
            #expect(error == .changedProposal)
        }
        do {
            try ProfileEditAuthorization.commit(current: Self.one, proposed: Self.one, approval: approval)
            Issue.record("stale current accepted")
        } catch let error as ProfileEditAuthorizationError {
            #expect(error == .staleCurrent)
        }
    }

    @Test("Replayed approval is rejected")
    func replayed() throws {
        let preview = try ProfileEditPreview.make(current: Self.empty, proposed: Self.one)
        let approval = try ProfileEditAuthorization.request(preview: preview) { _ in true }
        try ProfileEditAuthorization.commit(current: Self.empty, proposed: Self.one, approval: approval)
        do {
            try ProfileEditAuthorization.commit(current: Self.empty, proposed: Self.one, approval: approval)
            Issue.record("replayed approval accepted")
        } catch let error as ProfileEditAuthorizationError {
            #expect(error == .replayedApproval)
        }
    }

    @Test("Invalid documents at authorization are rejected")
    func invalidAtAuthorization() throws {
        let preview = try ProfileEditPreview.make(current: Self.empty, proposed: Self.one)
        let approval = try ProfileEditAuthorization.request(preview: preview) { _ in true }
        let bad = Data("{\"schema\": 2, \"games\": []}".utf8)
        do {
            try ProfileEditAuthorization.commit(current: bad, proposed: Self.one, approval: approval)
            Issue.record("invalid current accepted at authorization")
        } catch let error as ProfileEditAuthorizationError {
            #expect(error == .staleCurrent)
        }
        do {
            try ProfileEditAuthorization.commit(current: Self.empty, proposed: bad, approval: approval)
            Issue.record("invalid proposed accepted at authorization")
        } catch let error as ProfileEditAuthorizationError {
            #expect(error == .changedProposal)
        }
    }

    @Test("Zero-change approval cannot authorize a real modification")
    func zeroChangesBlocked() throws {
        let preview = try ProfileEditPreview.make(current: Self.empty, proposed: Self.empty)
        #expect(preview.changes.isEmpty)
        let approval = try ProfileEditAuthorization.request(preview: preview) { _ in true }
        do {
            try ProfileEditAuthorization.commit(current: Self.empty, proposed: Self.one, approval: approval)
            Issue.record("zero-change approval authorized a modification")
        } catch let error as ProfileEditAuthorizationError {
            #expect(error == .changedProposal)
        }
    }

    @Test("Concurrent replay consumes the approval exactly once")
    func concurrentReplay() throws {
        let preview = try ProfileEditPreview.make(current: Self.empty, proposed: Self.one)
        let approval = try ProfileEditAuthorization.request(preview: preview) { _ in true }
        let queue = DispatchQueue.global()
        let group = DispatchGroup()
        let successes = Mutex(0)
        let replays = Mutex(0)
        for _ in 0..<8 {
            group.enter()
            queue.async {
                defer { group.leave() }
                do {
                    try ProfileEditAuthorization.commit(current: Self.empty, proposed: Self.one, approval: approval)
                    successes.withLock { $0 += 1 }
                } catch ProfileEditAuthorizationError.replayedApproval {
                    replays.withLock { $0 += 1 }
                } catch { Issue.record("unexpected error: \(error)") }
            }
        }
        group.wait()
        #expect(successes.withLock { $0 } == 1)
        #expect(replays.withLock { $0 } == 7)
    }

    @Test func matchingDigestsWithOmittedChanges() throws {
        let real = try ProfileEditPreview.make(current: Self.empty, proposed: Self.one)
        let falsePreview = ProfileEditPreview(beforeDigest: real.beforeDigest, afterDigest: real.afterDigest, changes: [])
        let token = try ProfileEditAuthorization.request(preview: falsePreview) { _ in true }
        #expect(throws: ProfileEditAuthorizationError.reviewedChangesMismatch) {
            try ProfileEditAuthorization.commit(current: Self.empty, proposed: Self.one, approval: token)
        }
    }

    @Test("Invalid documents propagate from preview, not auto-approved")
    func invalidPropagates() {
        let bad = Data("{\"schema\": 2, \"games\": []}".utf8)
        do {
            _ = try ProfileEditPreview.make(current: bad, proposed: Self.empty)
            Issue.record("invalid document accepted")
        } catch is GameProfilesError {
            // expected: authorization never sees an invalid preview
        } catch { Issue.record("wrong error \(error)") }
    }
}