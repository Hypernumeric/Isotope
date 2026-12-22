import Testing
import Foundation
import Synchronization
@testable import NotProtonApp

@Suite struct ProfileActivationAuthorizationTests {
    let saved = Data("{\"schema\": 1, \"games\": []}".utf8)
    let routing: Data = Data("".utf8)
    // Non-empty routing fixture from the real staged catalogue.
    var stagedSaved: Data {
        get throws {
            let url = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
                .appending(path: "profiles/games.json")
            return try Data(contentsOf: url)
        }
    }

    @Test func acceptsExactDigests() throws {
        let ap = try ProfileActivationAuthorization.issue(saved: saved, approved: true)
        try ap.consume(saved: saved, routing: routing)
    }

    @Test func declinedApproval() throws {
        let ap = try ProfileActivationAuthorization.issue(saved: saved, approved: false)
        #expect(throws: ProfileActivationAuthorization.Error.declined) {
            try ap.consume(saved: saved, routing: routing)
        }
    }

    @Test func staleSavedDigest() throws {
        let ap = try ProfileActivationAuthorization.issue(saved: saved, approved: true)
        #expect(throws: ProfileActivationAuthorization.Error.staleSaved) {
            try ap.consume(saved: Data("{\"schema\": 2, \"games\": []}".utf8), routing: routing)
        }
    }

    @Test func mismatchedRoutingBytes() throws {
        let ap = try ProfileActivationAuthorization.issue(saved: saved, approved: true)
        #expect(throws: ProfileActivationAuthorization.Error.staleRouting) {
            try ap.consume(saved: saved, routing: Data("816090\t-\t-\t-\t-\n".utf8))
        }
    }

    @Test func invalidJSONRejectedAtIssue() {
        #expect(throws: Swift.Error.self) {
            _ = try ProfileActivationAuthorization.issue(saved: Data("not json".utf8), approved: true)
        }
    }

    @Test func nonEmptyRoutingFixture() throws {
        let saved = try stagedSaved
        let ap = try ProfileActivationAuthorization.issue(saved: saved, approved: true)
        let compiled = try GameProfileRouting.compile(saved)
        try ap.consume(saved: saved, routing: Data(compiled.utf8))
        #expect(!compiled.isEmpty, "fixture must exercise non-empty routing")
    }

    @Test func missingApprovalIsRejected() throws {
        let dir = try scratchDirectory("missing-approval")
        defer { try? FileManager.default.removeItem(at: dir) }
        try saved.write(to: dir.appending(path: "games.json"))
        let store = ProfileStore(directory: dir)
        #expect(throws: ProfileActivationAuthorization.Error.missingApproval) {
            try store.activate(approval: nil)
        }
        #expect(!FileManager.default.fileExists(atPath: dir.appending(path: "active.tsv").path))
    }

    @Test func activationPublishesOnlyApprovedBytes() throws {
        let dir = try scratchDirectory("active-routes")
        defer { try? FileManager.default.removeItem(at: dir) }
        let document = dir.appending(path: "games.json")
        let active = dir.appending(path: "active.tsv")
        let store = ProfileStore(directory: dir)
        let original = try stagedSaved
        try original.write(to: document)
        let token = try ProfileActivationAuthorization.issue(saved: original, approved: true)
        try store.activate(approval: token)
        let expected = Data(try GameProfileRouting.compile(original).utf8)
        #expect(try Data(contentsOf: active) == expected)
        #expect(try store.current() == original)
        #expect(throws: ProfileActivationAuthorization.Error.replayedApproval) { try store.activate(approval: token) }
        let stale = try ProfileActivationAuthorization.issue(saved: original, approved: true)
        try saved.write(to: document)
        #expect(throws: ProfileActivationAuthorization.Error.staleSaved) { try store.activate(approval: stale) }
        #expect(try Data(contentsOf: active) == expected)
        try store.activate(approval: ProfileActivationAuthorization.issue(saved: saved, approved: true))
        #expect(try store.activeRouting() == Data())
        try FileManager.default.removeItem(at: active)
        try FileManager.default.createSymbolicLink(at: active, withDestinationURL: document)
        #expect(throws: ProfileStoreError.symlinkDestination) {
            try store.activate(approval: ProfileActivationAuthorization.issue(saved: saved, approved: true))
        }
        #expect(try store.current() == saved)
    }

    @Test func crossConsumerReplay() throws {
        let ap = try ProfileActivationAuthorization.issue(saved: saved, approved: true)
        try ap.consume(saved: saved, routing: routing)
        // A second, separate consumer must not accept the same approval.
        #expect(throws: ProfileActivationAuthorization.Error.replayedApproval) {
            try ap.consume(saved: saved, routing: routing)
        }
    }

    @Test func concurrentReplayAcrossConsumersProducesOneSuccess() throws {
        let ap = try ProfileActivationAuthorization.issue(saved: saved, approved: true)
        let count = Mutex(0)
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            do { try ap.consume(saved: saved, routing: routing); count.withLock { $0 += 1 } }
            catch {}
        }
        #expect(count.withLock { $0 } == 1)
    }
}