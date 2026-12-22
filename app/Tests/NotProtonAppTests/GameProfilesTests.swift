import Testing
import Foundation
@testable import NotProtonApp

@Suite("Game profile loader")
struct GameProfilesTests {
    private static var stagedData: Data {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // NotProtonAppTests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // app
            .deletingLastPathComponent()  // src
            .appending(path: "profiles/games.json")
        return try! Data(contentsOf: url)
    }

    private static func mutate(_ transform: (inout [String: Any]) -> Void) throws -> [GameProfile] {
        var doc = try JSONSerialization.jsonObject(with: stagedData) as! [String: Any]
        transform(&doc)
        let data = try JSONSerialization.data(withJSONObject: doc)
        return try GameProfiles.parse(data)
    }

    private static func expectReject(_ doc: [String: Any], containing fragment: String) {
        let data = try! JSONSerialization.data(withJSONObject: doc)
        do {
            _ = try GameProfiles.parse(data)
            Issue.record("expected rejection containing \(fragment)")
        } catch let GameProfilesError.invalid(errs) {
            #expect(errs.contains { $0.contains(fragment) }, "diagnostics \(errs) lack \(fragment)")
        } catch {
            Issue.record("wrong error \(error)")
        }
    }

    @Test("Staged profile parses with both games and typed fields")
    func stagedParses() throws {
        let profiles = try GameProfiles.parse(Self.stagedData)
        #expect(profiles.count == 2)
        let dw = try #require(GameProfiles.profile(for: 816090, in: profiles))
        #expect(dw.runner == "winehq-staging-11.18")
        #expect(dw.renderer == "dxmt")
        #expect(dw.legacyFallback == "deathwing-dxmt-816090")
        #expect(dw.audio == GameProfileAudio(dll: "xaudio2_7", policy: "native-then-builtin"))
        let dow = try #require(GameProfiles.profile(for: 2272360, in: profiles))
        #expect(dow.audio == nil)
    }

    @Test("Unrelated AppIDs return no profile")
    func unlistedNil() throws {
        let profiles = try GameProfiles.parse(Self.stagedData)
        #expect(GameProfiles.profile(for: 12345, in: profiles) == nil)
    }

    @Test("Duplicate appid rejected")
    func duplicate() throws {
        var doc = try JSONSerialization.jsonObject(with: Self.stagedData) as! [String: Any]
        var games = doc["games"] as! [Any]
        games.append(games[0])
        doc["games"] = games
        Self.expectReject(doc, containing: "duplicate appid")
    }

    @Test("Schema true and version 2 rejected")
    func schemaTypes() throws {
        var doc = try JSONSerialization.jsonObject(with: Self.stagedData) as! [String: Any]
        doc["schema"] = true
        Self.expectReject(doc, containing: "schema must be the integer 1")
        doc["schema"] = 2
        Self.expectReject(doc, containing: "schema must be the integer 1")
    }

    @Test("Root-level allow and cmd rejected")
    func rootKeys() throws {
        var doc = try JSONSerialization.jsonObject(with: Self.stagedData) as! [String: Any]
        doc["allow"] = ["x"]
        doc["cmd"] = "ls"
        Self.expectReject(doc, containing: "root: unknown key allow")
    }

    @Test("AppID zero rejected")
    func appidZero() throws {
        var doc = try JSONSerialization.jsonObject(with: Self.stagedData) as! [String: Any]
        var games = doc["games"] as! [Any]
        var g0 = games[0] as! [String: Any]
        g0["appid"] = 0
        games[0] = g0
        doc["games"] = games
        Self.expectReject(doc, containing: "positive UInt32")
    }

    @Test("Non-string nested fields give diagnostics")
    func nestedTypes() throws {
        var doc = try JSONSerialization.jsonObject(with: Self.stagedData) as! [String: Any]
        var games = doc["games"] as! [Any]
        var g0 = games[0] as! [String: Any]
        g0["runner"] = ["winehq-staging-11.18"]
        games[0] = g0
        doc["games"] = games
        Self.expectReject(doc, containing: "runner")
        var doc2 = try JSONSerialization.jsonObject(with: Self.stagedData) as! [String: Any]
        var games2 = doc2["games"] as! [Any]
        var g0b = games2[0] as! [String: Any]
        g0b["optimize"] = ["renderer": []]
        games2[0] = g0b
        doc2["games"] = games2
        Self.expectReject(doc2, containing: "renderer")
        var doc3 = try JSONSerialization.jsonObject(with: Self.stagedData) as! [String: Any]
        var games3 = doc3["games"] as! [Any]
        var g0c = games3[0] as! [String: Any]
        g0c["audio"] = ["dll": [], "policy": "native-then-builtin"]
        games3[0] = g0c
        doc3["games"] = games3
        Self.expectReject(doc3, containing: "audio dll")
        var doc4 = try JSONSerialization.jsonObject(with: Self.stagedData) as! [String: Any]
        var games4 = doc4["games"] as! [Any]
        var g0d = games4[0] as! [String: Any]
        g0d["audio"] = ["dll": "xaudio2_7", "policy": [:] as [String: Any]]
        games4[0] = g0d
        doc4["games"] = games4
        Self.expectReject(doc4, containing: "audio policy")
    }

    @Test("Fallback and audio require dxmt optimization")
    func policyCompat() throws {
        var doc = try JSONSerialization.jsonObject(with: Self.stagedData) as! [String: Any]
        var games = doc["games"] as! [Any]
        var g0 = games[0] as! [String: Any]
        g0["optimize"] = nil
        games[0] = g0
        doc["games"] = games
        Self.expectReject(doc, containing: "legacyFallback requires a dxmt")
        var doc2 = try JSONSerialization.jsonObject(with: Self.stagedData) as! [String: Any]
        var games2 = doc2["games"] as! [Any]
        var g0b = games2[0] as! [String: Any]
        g0b["optimize"] = ["renderer": "dxvk"]
        games2[0] = g0b
        doc2["games"] = games2
        Self.expectReject(doc2, containing: "cannot carry fallback or audio")
    }

    @Test("Integral floats are rejected as non-integer JSON")
    func integralFloats() throws {
        let base = "{\"schema\": 1.0, \"games\": []}"
        do {
            _ = try GameProfiles.parse(Data(base.utf8))
            Issue.record("schema 1.0 accepted")
        } catch let GameProfilesError.invalid(errs) {
            #expect(errs.contains { $0.contains("schema") })
        }
        let a = "{\"schema\": 1, \"games\": [{\"appid\": 816090.0, \"runner\": \"winehq-staging-11.18\", \"optimize\": {\"renderer\": \"dxmt\"}, \"legacyFallback\": \"deathwing-dxmt-816090\", \"audio\": {\"dll\": \"xaudio2_7\", \"policy\": \"native-then-builtin\"}}]}"
        do {
            _ = try GameProfiles.parse(Data(a.utf8))
            Issue.record("appid 816090.0 accepted")
        } catch let GameProfilesError.invalid(errs) {
            #expect(errs.contains { $0.contains("appid") })
        }
        let b = "{\"schema\": 1, \"games\": [{\"appid\": 8.1609e5, \"runner\": \"winehq-staging-11.18\", \"optimize\": {\"renderer\": \"dxmt\"}, \"legacyFallback\": \"deathwing-dxmt-816090\", \"audio\": {\"dll\": \"xaudio2_7\", \"policy\": \"native-then-builtin\"}}]}"
        do {
            _ = try GameProfiles.parse(Data(b.utf8))
            Issue.record("appid 8.1609e5 accepted")
        } catch let GameProfilesError.invalid(errs) {
            #expect(errs.contains { $0.contains("appid") })
        }
    }

    @Test("UInt32 boundaries preserved")
    func uint32Boundaries() throws {
        let maxDoc = "{\"schema\": 1, \"games\": [{\"appid\": 4294967295, \"runner\": \"winehq-staging-11.18\"}]}"
        let maxOk = try GameProfiles.parse(Data(maxDoc.utf8))
        #expect(maxOk.contains { $0.appid == 4294967295 })
        let overDoc = "{\"schema\": 1, \"games\": [{\"appid\": 4294967296, \"runner\": \"winehq-staging-11.18\"}]}"
        do {
            _ = try GameProfiles.parse(Data(overDoc.utf8))
            Issue.record("appid above UInt32 accepted")
        } catch let GameProfilesError.invalid(errs) {
            #expect(errs.contains { $0.contains("appid") })
        }
    }

    @Test("Foreign and unknown identifiers rejected")
    func identifiers() throws {
        var doc = try JSONSerialization.jsonObject(with: Self.stagedData) as! [String: Any]
        var games = doc["games"] as! [Any]
        var g0 = games[0] as! [String: Any]
        g0["legacyFallback"] = "dow4-dxmt-2272360"
        games[0] = g0
        doc["games"] = games
        Self.expectReject(doc, containing: "does not belong to appid")
        var doc2 = try JSONSerialization.jsonObject(with: Self.stagedData) as! [String: Any]
        var games2 = doc2["games"] as! [Any]
        var g0b = games2[0] as! [String: Any]
        g0b["legacyFallback"] = "../../etc/passwd"
        games2[0] = g0b
        doc2["games"] = games2
        Self.expectReject(doc2, containing: "legacyFallback")
        var doc3 = try JSONSerialization.jsonObject(with: Self.stagedData) as! [String: Any]
        var games3 = doc3["games"] as! [Any]
        var g0c = games3[0] as! [String: Any]
        g0c["runner"] = "winehq-staging-11.19"
        games3[0] = g0c
        doc3["games"] = games3
        Self.expectReject(doc3, containing: "not allowlisted")
        var doc4 = try JSONSerialization.jsonObject(with: Self.stagedData) as! [String: Any]
        var games4 = doc4["games"] as! [Any]
        var g0d = games4[0] as! [String: Any]
        g0d["cmd"] = "rm -rf /"
        games4[0] = g0d
        doc4["games"] = games4
        Self.expectReject(doc4, containing: "unknown key cmd")
    }
}