import Testing
import Foundation
@testable import NotProtonApp

@Suite("Profile routing compiler")
struct GameProfileRoutingTests {
    private static var stagedData: Data {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "profiles/games.json")
        return try! Data(contentsOf: url)
    }

    private static func expectCompileReject(_ data: Data, containing fragment: String) {
        do {
            _ = try GameProfileRouting.compile(data)
            Issue.record("compiler accepted input lacking \(fragment)")
        } catch let GameProfilesError.invalid(errs) {
            #expect(errs.contains { $0.contains(fragment) }, "diagnostics \(errs) lack \(fragment)")
        } catch {
            Issue.record("wrong error \(error)")
        }
    }

    @Test("Output is deterministic and AppID-sorted")
    func deterministic() throws {
        let first = try GameProfileRouting.compile(Self.stagedData)
        let second = try GameProfileRouting.compile(Self.stagedData)
        #expect(first == second)
        // Shuffled game order must not change the output.
        var doc = try JSONSerialization.jsonObject(with: Self.stagedData) as! [String: Any]
        var games = doc["games"] as! [Any]
        games.reverse()
        doc["games"] = games
        let shuffled = try GameProfileRouting.compile(try JSONSerialization.data(withJSONObject: doc))
        #expect(shuffled == first)
        let appids = first.split(separator: "\n").map { String($0.split(separator: "\t")[0]) }
        #expect(appids == ["816090", "2272360"])
    }

    @Test("Both shipped profiles compile to trusted identifiers")
    func shippedProfiles() throws {
        let lines = try GameProfileRouting.compile(Self.stagedData).split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines[0] == "816090\twinehq-staging-11.18\tdxmt\tdeathwing-dxmt-816090\txaudio2_7:native-then-builtin")
        #expect(lines[1] == "2272360\twinehq-staging-11.18\tdxmt\tdow4-dxmt-2272360\t-")
    }

    @Test("Unrelated games and empty sets emit nothing")
    func emptyAndUnrelated() throws {
        let empty = try GameProfileRouting.compile(Data("{\"schema\": 1, \"games\": []}".utf8))
        #expect(empty == "")
        let profiles = try GameProfiles.parse(Self.stagedData)
        #expect(GameProfiles.profile(for: 12345, in: profiles) == nil)
        let minimal = try GameProfileRouting.compile(
            Data("{\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}".utf8))
        #expect(minimal == "1\twinehq-staging-11.18\t-\t-\t-")
    }

    @Test("Compiler rejects unknown identifiers and embedded delimiters")
    func boundaryRejections() throws {
        let unknownRunner = Data("""
        {"schema": 1, "games": [{"appid": 1, "runner": "winehq-staging-11.18\\t\\nx"}]}
        """.utf8)
        Self.expectCompileReject(unknownRunner, containing: "runner")
        let unknownVariant = Data("""
        {"schema": 1, "games": [{"appid": 1, "runner": "winehq-staging-11.18", "optimize": {"renderer": "dxmt"}, "legacyFallback": "mystery-1"}]}
        """.utf8)
        Self.expectCompileReject(unknownVariant, containing: "legacyFallback")
        let duplicate = Data("""
        {"schema": 1, "games": [{"appid": 7, "runner": "winehq-staging-11.18"}, {"appid": 7, "runner": "winehq-staging-11.18"}]}
        """.utf8)
        Self.expectCompileReject(duplicate, containing: "duplicate appid")
    }

    @Test("Invalid schema is rejected before compiling")
    func invalidRejected() {
        Self.expectCompileReject(Data("{\"schema\": 2, \"games\": []}".utf8), containing: "schema")
    }
}