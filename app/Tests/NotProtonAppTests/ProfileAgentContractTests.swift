import Testing
import Foundation
@testable import NotProtonApp

@Suite("Profile agent contract")
struct ProfileAgentContractTests {
    private static let empty = Data("{\"schema\": 1, \"games\": []}".utf8)
    private static let one = Data("{\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}".utf8)

    private func makeStore() throws -> (ProfileStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("profile-contract-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Self.empty.write(to: dir.appendingPathComponent("games.json"))
        return (ProfileStore(directory: dir), dir)
    }

    private func object(_ data: Data) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    @Test("Rollback previews verify both digests and actual changes")
    func rollbackDigest() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("profile-contract-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Self.one.write(to: dir.appendingPathComponent("games.json"))
        let backups = dir.appendingPathComponent("backups")
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        let id = Digest.sha256(of: Self.empty)
        try Self.empty.write(to: backups.appendingPathComponent("profiles-\(id).json"))
        let store = ProfileStore(directory: dir)
        let body = try object(ProfileAgentAdapter.handle(
            Data("{\"kind\": \"rollback\", \"backupId\": \"\(id)\"}".utf8), store: store))
        #expect(body["ok"] as? Bool == true)
        #expect(body["beforeDigest"] as? String == Digest.sha256(of: Self.one))
        #expect(body["afterDigest"] as? String == id)
        let changes = body["changes"] as? [[String: Any]] ?? []
        #expect(changes.count == 1)
        #expect(changes.first?["kind"] as? String == "removed")
        // wrong digest rejects
        let bad = try object(ProfileAgentAdapter.handle(
            Data("{\"kind\": \"rollback\", \"backupId\": \"\(String(repeating: "0", count: 64))\"}".utf8),
            store: store))
        #expect(bad["ok"] as? Bool == false)
    }

    @Test("Valid JSON substituted under an existing backup ID rejects digestMismatch")
    func substitutedBackup() throws {
        let (store, dir) = try makeStore()
        let backups = dir.appendingPathComponent("backups")
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        let id = Digest.sha256(of: Self.empty)
        try Self.one.write(to: backups.appendingPathComponent("profiles-\(id).json"))
        let body = try object(ProfileAgentAdapter.handle(
            Data("{\"kind\": \"rollback\", \"backupId\": \"\(id)\"}".utf8), store: store))
        #expect(body["ok"] as? Bool == false)
        #expect((body["error"] as? String)?.contains("digestMismatch") == true)
    }

    @Test("Multiple changes appear in numeric AppID order")
    func numericOrder() throws {
        let (store, _) = try makeStore()
        let proposed = "{\"schema\": 1, \"games\": [{\"appid\": 10, \"runner\": \"winehq-staging-11.18\"}, {\"appid\": 2, \"runner\": \"winehq-staging-11.18\"}, {\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}"
        let body = try object(ProfileAgentAdapter.handle(
            Data("{\"kind\": \"preview\", \"proposed\": \(proposed)}".utf8), store: store))
        let changes = body["changes"] as? [[String: Any]] ?? []
        #expect(changes.map { $0["appID"] as? Int } == [1, 2, 10])
    }

    @Test("Malformed JSON and nested prohibited fields reject")
    func malformed() throws {
        let (store, _) = try makeStore()
        for request in [
            "{not json",
            "{\"kind\": \"preview\", \"proposed\": {\"schema\": 1, \"games\": [], \"approve\": true}}",
            "{\"kind\": \"preview\", \"proposed\": {\"schema\": 1, \"games\": [], \"commit\": {}}}",
        ] {
            let body = try object(ProfileAgentAdapter.handle(Data(request.utf8), store: store))
            #expect(body["ok"] as? Bool == false)
        }
    }

    @Test("Invalid numeric types and conflicting policies reject with diagnostics")
    func invalidValues() throws {
        let (store, _) = try makeStore()
        let floatAppID = try object(ProfileAgentAdapter.handle(
            Data("{\"kind\": \"preview\", \"proposed\": {\"schema\": 1, \"games\": [{\"appid\": 1.0, \"runner\": \"winehq-staging-11.18\"}]}}".utf8),
            store: store))
        #expect(floatAppID["ok"] as? Bool == false)
        let dxvkAudio = try object(ProfileAgentAdapter.handle(
            Data("{\"kind\": \"preview\", \"proposed\": {\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\", \"optimize\": {\"renderer\": \"dxvk\"}, \"audio\": {\"dll\": \"xaudio2_7\", \"policy\": \"native-then-builtin\"}}]}}".utf8),
            store: store))
        #expect(dxvkAudio["ok"] as? Bool == false)
        #expect((dxvkAudio["error"] as? String)?.contains("audio policy requires a dxmt optimize entry") == true)
        let badAudio = try object(ProfileAgentAdapter.handle(
            Data("{\"kind\": \"preview\", \"proposed\": {\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\", \"audio\": {\"dll\": \"xaudio2_7\", \"policy\": \"bogus\"}}]}}".utf8),
            store: store))
        #expect(badAudio["ok"] as? Bool == false)
    }

    @Test("Repeated preview and rollback against populated backups leave bytes unchanged")
    func repeated() throws {
        let (store, dir) = try makeStore()
        let backups = dir.appendingPathComponent("backups")
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        let id = Digest.sha256(of: Self.empty)
        try Self.empty.write(to: backups.appendingPathComponent("profiles-\(id).json"))
        let previewRequest = Data("{\"kind\": \"preview\", \"proposed\": {\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}}".utf8)
        let rollbackRequest = Data("{\"kind\": \"rollback\", \"backupId\": \"\(id)\"}".utf8)
        let firstPreview = ProfileAgentAdapter.handle(previewRequest, store: store)
        let firstRollback = ProfileAgentAdapter.handle(rollbackRequest, store: store)
        for _ in 0..<2 {
            _ = ProfileAgentAdapter.handle(previewRequest, store: store)
            _ = ProfileAgentAdapter.handle(rollbackRequest, store: store)
        }
        #expect(try object(firstPreview)["ok"] as? Bool == true)
        #expect(try object(firstRollback)["ok"] as? Bool == true)
        #expect(ProfileAgentAdapter.handle(previewRequest, store: store) == firstPreview)
        #expect(ProfileAgentAdapter.handle(rollbackRequest, store: store) == firstRollback)
        #expect(try store.current() == Self.empty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: backups.path) == ["profiles-\(id).json"])
        #expect(try Data(contentsOf: backups.appendingPathComponent("profiles-\(id).json")) == Self.empty)
        // absent-backup case still rejects
        let absent = try object(ProfileAgentAdapter.handle(
            Data("{\"kind\": \"rollback\", \"backupId\": \"\(String(repeating: "f", count: 64))\"}".utf8),
            store: store))
        #expect(absent["ok"] as? Bool == false)
    }
}