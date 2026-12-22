import Testing
import Foundation
@testable import NotProtonApp

@Suite("Profile agent adapter")
struct ProfileAgentAdapterTests {
    private static let empty = Data("{\"schema\": 1, \"games\": []}".utf8)

    private func makeStore() throws -> (ProfileStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("profile-agent-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Self.empty.write(to: dir.appendingPathComponent("games.json"))
        return (ProfileStore(directory: dir), dir)
    }

    private func object(_ data: Data) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    @Test("Preview returns deterministic changes and digests")
    func preview() throws {
        let (store, _) = try makeStore()
        let response = ProfileAgentAdapter.handle(
            Data("{\"kind\": \"preview\", \"proposed\": {\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}}".utf8),
            store: store)
        let body = try object(response)
        #expect(body["ok"] as? Bool == true)
        #expect((body["changes"] as? [[String: Any]])?.count == 1)
        #expect((body["beforeDigest"] as? String)?.count == 64)
        #expect((body["afterDigest"] as? String)?.count == 64)
        // deterministic: identical request yields identical bytes
        let again = ProfileAgentAdapter.handle(
            Data("{\"kind\": \"preview\", \"proposed\": {\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}}".utf8),
            store: store)
        #expect(again == response)
    }

    @Test("Approval, commit, activation and filesystem requests reject")
    func rejects() throws {
        let (store, _) = try makeStore()
        for request in [
            "{\"kind\": \"preview\", \"proposed\": {\"schema\": 1, \"games\": []}, \"approve\": true}",
            "{\"kind\": \"commit\"}",
            "{\"kind\": \"activate\"}",
            "{\"kind\": \"preview\", \"path\": \"/tmp/x\"}",
        ] {
            let body = try object(ProfileAgentAdapter.handle(Data(request.utf8), store: store))
            #expect(body["ok"] as? Bool == false)
        }
    }

    @Test("Storage remains unchanged after handling")
    func readOnly() throws {
        let (store, dir) = try makeStore()
        _ = ProfileAgentAdapter.handle(
            Data("{\"kind\": \"preview\", \"proposed\": {\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}}".utf8),
            store: store)
        #expect(try store.current() == Self.empty)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("backups").path))
    }
}