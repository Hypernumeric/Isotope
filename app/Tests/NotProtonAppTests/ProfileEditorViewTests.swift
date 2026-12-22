import Testing
import Foundation
import SwiftUI
@testable import NotProtonApp

@Suite("Profile editor container")
@MainActor
struct ProfileEditorViewTests {
    @Test func gameSettingsReview() throws {
        let (_, store) = try makeModel()
        let original = Data(#"{"schema":1,"games":[{"appid":816090,"runner":"winehq-staging-11.18","optimize":{"renderer":"dxmt"},"legacyFallback":"deathwing-dxmt-816090","audio":{"dll":"xaudio2_7","policy":"native-then-builtin"}},{"appid":42,"runner":"winehq-staging-11.18"}]}"#.utf8)
        let url = store.directory.appendingPathComponent("games.json")
        try original.write(to: url)
        let defaults = store.directory.appendingPathComponent("default.json")
        try original.write(to: defaults)
        let session = ProfileEditorSession(store: store, bundledDefault: defaults)
        session.refresh()
        let first = try #require(GameProfiles.parse(original).first)
        #expect(!session.canRestoreBundled(first))
        #expect(ProfileEditorView.title(816090).contains("Deathwing"))
        #expect(ProfileEditorView.title(2272360).contains("Dawn of War IV"))
        #expect(ProfileEditorView.title(42) == "Steam App 42")
        session.previewGame(816090, saved: original, restore: false)
        let review = session.reviewModel
        let id = try #require(review.pendingReviewID)
        #expect(review.changes.map(\.appid) == [816090])
        #expect(try store.current() == original)
        session.confirm(reviewID: id, consent: .init(reviewID: id, approved: true))
        let updated = try #require(session.document)
        let games = try GameProfiles.parse(updated)
        let changed = try #require(games.first)
        #expect(session.canRestoreBundled(changed))
        #expect(games.first == GameProfile(appid: 816090, runner: "winehq-staging-11.18", renderer: nil, legacyFallback: nil, audio: nil))
        let previous = try GameProfiles.parse(original)
        #expect(games.last == previous.last)
        session.previewGame(816090, saved: updated, restore: true)
        let restoreID = try #require(review.pendingReviewID)
        session.confirm(reviewID: restoreID, consent: .init(reviewID: restoreID, approved: true))
        #expect(try GameProfiles.parse(store.current()) == previous)
        #expect(try store.activeRouting() == nil)
        let current = try store.current()
        try updated.write(to: url)
        session.previewGame(816090, saved: current, restore: false)
        #expect(review.pendingReviewID == nil && !review.validationErrors.isEmpty)
        #expect(try store.current() == updated)
    }

    private func makeModel() throws -> (ProfileReviewModel, ProfileStore) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("profile-editor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{\"schema\": 1, \"games\": []}".utf8)
            .write(to: dir.appendingPathComponent("games.json"))
        let store = ProfileStore(directory: dir)
        return (ProfileReviewModel(coordinator: ProfileReviewCoordinator(store: store)), store)
    }

    @Test("Preview request wraps edited JSON; invalid JSON yields nil")
    func previewRequest() {
        let good = ProfileEditorView.previewRequest("{\"schema\": 1, \"games\": []}")
        #expect(good != nil)
        #expect(String(data: good!, encoding: .utf8)!.hasPrefix("{\"kind\": \"preview\""))
        #expect(ProfileEditorView.previewRequest("{not json") == nil)
    }

    @Test("Rollback request validates the 64-hex backup ID")
    func rollbackRequest() {
        let id = String(repeating: "ab", count: 32)
        #expect(ProfileEditorView.rollbackRequest(id) != nil)
        #expect(ProfileEditorView.rollbackRequest("short") == nil)
        #expect(ProfileEditorView.rollbackRequest(String(repeating: "z", count: 64)) == nil)
    }

    @Test("Input change invalidates the pending review")
    func inputChangeInvalidates() throws {
        let (model, store) = try makeModel()
        model.submit(Data("{\"kind\": \"preview\", \"proposed\": {\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}}".utf8))
        #expect(model.pendingReviewID != nil)
        ProfileEditorView.inputChanged(model: model)
        #expect(model.pendingReviewID == nil)
        #expect(try store.current() == Data("{\"schema\": 1, \"games\": []}".utf8))
    }

    @Test("Invalid input surfaces errors and cannot leave a review confirmable")
    func invalidInput() throws {
        let (model, store) = try makeModel()
        model.submit(Data("{\"kind\": \"preview\", \"proposed\": {\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}}".utf8))
        #expect(model.pendingReviewID != nil)
        // invalid proposal click path
        ProfileEditorView.preview(.proposal("{not json"), model: model)
        #expect(model.pendingReviewID == nil)
        #expect(model.validationErrors == ["Invalid proposal JSON"])
        #expect(ProfileEditorView.previewRequest("{not json") == nil)
        // invalid backup ID click path
        ProfileEditorView.preview(.proposal(#"{"schema":1,"games":[{"appid":1,"runner":"winehq-staging-11.18"}]}"#), model: model)
        let old = try #require(model.pendingReviewID)
        ProfileEditorView.preview(.rollback("short"), model: model)
        #expect(model.validationErrors == ["Backup ID must be 64 hex characters"])
        model.confirm(reviewID: old, consent: .init(reviewID: old, approved: true))
        #expect(!FileManager.default.fileExists(atPath: store.directory.appendingPathComponent("backups").path))
        #expect(model.pendingReviewID == nil)
        #expect(ProfileEditorView.rollbackRequest("short") == nil)
        #expect(try store.current() == Data("{\"schema\": 1, \"games\": []}".utf8))
    }

    @Test("Editor view compiles with the injected model")
    func viewCompiles() throws {
        let (model, _) = try makeModel()
        let view = ProfileEditorView(model: model)
        #expect(view.model.pendingReviewID == nil)
    }
}