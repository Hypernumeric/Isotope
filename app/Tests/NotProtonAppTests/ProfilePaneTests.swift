import Foundation
import Testing
@testable import NotProtonApp

@MainActor struct ProfilePaneTests {
    @Test func sidebarPanes() {
        #expect(Pane.allCases == [.status, .prefixes, .backups, .profiles])
        #expect(Pane.status.symbol == "house")
    }

    @Test func packagedReview() throws {
        guard let payload = ProcessInfo.processInfo.environment["ISOTOPE_PACKAGED_PAYLOAD"] else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = URL(fileURLWithPath: payload).appendingPathComponent("games.json")
        let session = ProfileEditorSession(store: ProfileStore(directory: dir), bundledDefault: url)
        #expect(Pane.allCases.contains(.profiles))
        #expect(!FileManager.default.fileExists(atPath: dir.path))
        session.start()
        let original = try Data(contentsOf: url)
        #expect(session.document == original)
        let editor = ProfileEditorView(session: session)
        ProfileEditorView.preview(.proposal(#"{"schema":1,"games":[]}"#), model: editor.model)
        let id = try #require(editor.model.pendingReviewID)
        #expect(try session.store.current() == original)
        editor.review.confirm(id, approved: true)
        #expect(session.document == (try session.store.current()))
        let backup = try #require(session.entries.first)
        #expect(backup.backupID == Digest.sha256(of: original))
        ProfileEditorView.preview(.rollback(backup.backupID), model: editor.model)
        let restore = try #require(editor.model.pendingReviewID)
        editor.review.confirm(restore, approved: true)
        #expect(session.document == original)
        #expect(session.entries.count == 2)
        #expect(editor.model.saveOutcome == .savedNotActivated)
    }
}