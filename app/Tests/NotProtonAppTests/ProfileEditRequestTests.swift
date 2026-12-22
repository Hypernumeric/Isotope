import Testing
import Foundation
@testable import NotProtonApp

@Suite("Profile edit requests")
struct ProfileEditRequestTests {
    private static let empty = Data("{\"schema\": 1, \"games\": []}".utf8)
    private static let one = Data("{\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}".utf8)

    private func makeStore() throws -> (ProfileStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("profile-request-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Self.empty.write(to: dir.appendingPathComponent("games.json"))
        return (ProfileStore(directory: dir), dir)
    }

    @Test("Preview request returns deterministic digests and ordered changes")
    func previewRequest() throws {
        let (store, _) = try makeStore()
        let request = try ProfileEditRequest.parse(Data("""
        {"kind": "preview", "proposed": {"schema": 1, "games": [{"appid": 1, "runner": "winehq-staging-11.18"}]}}
        """.utf8))
        let result = try ProfileEditRequest.handle(request, store: store)
        #expect(result.beforeDigest == Digest.sha256(of: Self.empty))
        let proposedObj: Any = ["schema": 1, "games": [["appid": 1, "runner": "winehq-staging-11.18"]]]
        #expect(result.afterDigest == Digest.sha256(of: try JSONSerialization.data(withJSONObject: proposedObj, options: [.sortedKeys])))
        #expect(result.changes.map(\.appid) == [1])
        #expect(result.changes.first?.kind == .added)
    }

    @Test("Rollback request previews by validated backup ID")
    func rollbackRequest() throws {
        let (store, dir) = try makeStore()
        let approval = try ProfileEditAuthorization.request(
            preview: try ProfileEditPreview.make(current: Self.empty, proposed: Self.one)) { _ in true }
        _ = try store.save(proposed: Self.one, approval: approval)
        let id = Digest.sha256(of: Self.empty)
        let request = try ProfileEditRequest.parse(Data("{\"kind\": \"rollback\", \"backupId\": \"\(id)\"}".utf8))
        let result = try ProfileEditRequest.handle(request, store: store)
        #expect(result.afterDigest == id)
        #expect(result.changes.first?.kind == .removed)
        _ = dir
    }

    @Test("Unknown fields, commands, paths and direct commits are rejected")
    func rejections() throws {
        let (store, _) = try makeStore()
        for bad in [
            "{\"kind\": \"preview\", \"proposed\": {}, \"cmd\": \"rm\"}",
            "{\"kind\": \"preview\", \"proposed\": {}, \"path\": \"/tmp/x\"}",
            "{\"kind\": \"preview\", \"proposed\": {}, \"commit\": true}",
            "{\"kind\": \"preview\", \"proposed\": {}, \"authorize\": true}",
            "{\"kind\": \"commit\"}",
            "{\"kind\": \"rollback\", \"backupId\": \"../escape\"}",
        ] {
            do {
                let request = try ProfileEditRequest.parse(Data(bad.utf8))
                _ = try ProfileEditRequest.handle(request, store: store)
                Issue.record("accepted \(bad)")
            } catch is ProfileEditRequestError {
                // expected
            } catch { Issue.record("wrong error for \(bad): \(error)") }
        }
    }

    @Test("Float schema and AppID values are rejected before canonicalization")
    func floatRejections() throws {
        let (store, _) = try makeStore()
        for bad in [
            "{\"kind\": \"preview\", \"proposed\": {\"schema\": 1.0, \"games\": []}}",
            "{\"kind\": \"preview\", \"proposed\": {\"schema\": 1e0, \"games\": []}}",
            "{\"kind\": \"preview\", \"proposed\": {\"schema\": 1, \"games\": [{\"appid\": 816090.0, \"runner\": \"winehq-staging-11.18\"}]}}",
            "{\"kind\": \"preview\", \"proposed\": {\"schema\": 1, \"games\": [{\"appid\": 8.1609e5, \"runner\": \"winehq-staging-11.18\"}]}}",
        ] {
            do {
                let request = try ProfileEditRequest.parse(Data(bad.utf8))
                _ = try ProfileEditRequest.handle(request, store: store)
                Issue.record("accepted \(bad)")
            } catch is GameProfilesError {
                // expected: original validator rejects float values
            } catch { Issue.record("wrong error for \(bad): \(error)") }
        }
    }

    @Test("Requests cannot modify stored documents or manufacture approval")
    func noSideEffects() throws {
        let (store, _) = try makeStore()
        let before = try store.current()
        let request = try ProfileEditRequest.parse(Data("""
        {"kind": "preview", "proposed": {"schema": 1, "games": [{"appid": 1, "runner": "winehq-staging-11.18"}]}}
        """.utf8))
        _ = try ProfileEditRequest.handle(request, store: store)
        #expect(try store.current() == before)
        let backups = store.directory.appendingPathComponent("backups")
        #expect(!FileManager.default.fileExists(atPath: backups.path))
    }
}