import Testing
import Foundation
import SwiftUI
@testable import NotProtonApp

@Suite("Profile review view")
@MainActor
struct ProfileReviewViewTests {
    @Test("Saving is disabled without reviewed changes")
    func canSave() {
        #expect(ProfileReviewView.canSave([]) == false)
        #expect(ProfileReviewView.canSave([
            ProfileRowChange(appid: 1, kind: .added, before: nil, after: "row"),
        ]) == true)
    }

    @Test("Rows render labelled Runner, Renderer, Fallback and Audio")
    func formatting() {
        let row = "816090\twinehq-staging-11.18\tdxmt\tdeathwing-dxmt-816090\txaudio2_7:native-then-builtin"
        let formatted = ProfileReviewView.format(row)
        #expect(formatted.contains("Runner: winehq-staging-11.18"))
        #expect(formatted.contains("Renderer: dxmt"))
        #expect(formatted.contains("Fallback: deathwing-dxmt-816090"))
        #expect(formatted.contains("Audio: xaudio2_7:native-then-builtin"))
        #expect(!formatted.contains("\t"))
        let sparse = ProfileReviewView.format("2272360\twinehq-staging-11.18\tdxmt\t-\t-")
        #expect(sparse.contains("Fallback: —"))
        #expect(sparse.contains("Audio: —"))
    }

    @Test("Stale dialog identity is never redirected to a replacement review")
    func staleDialogIdentity() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("profile-view-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{\"schema\": 1, \"games\": []}".utf8)
            .write(to: dir.appendingPathComponent("games.json"))
        let store = ProfileStore(directory: dir)
        let model = ProfileReviewModel(coordinator: ProfileReviewCoordinator(store: store))
        model.submit(Data("{\"kind\": \"preview\", \"proposed\": {\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}}".utf8))
        let captured = model.pendingReviewID!
        model.submit(Data("{\"kind\": \"preview\", \"proposed\": {\"schema\": 1, \"games\": [{\"appid\": 2, \"runner\": \"winehq-staging-11.18\"}]}}".utf8))
        model.confirm(reviewID: captured, consent: .init(reviewID: captured, approved: true))
        #expect(model.saveOutcome == .failed("stale review \(captured)"))
        #expect(try store.current() == Data("{\"schema\": 1, \"games\": []}".utf8))
    }

    @Test("View compiles and binds to the injected model")
    func viewCompiles() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("profile-view-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{\"schema\": 1, \"games\": []}".utf8)
            .write(to: dir.appendingPathComponent("games.json"))
        let model = ProfileReviewModel(coordinator: ProfileReviewCoordinator(
            store: ProfileStore(directory: dir)))
        let view = ProfileReviewView(model: model)
        #expect(view.model.pendingReviewID == nil)
    }
}