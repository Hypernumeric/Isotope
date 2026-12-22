import Testing
import Foundation
@testable import NotProtonApp

@Suite("Profile edit preview")
struct ProfileEditPreviewTests {
    private static let empty = Data("{\"schema\": 1, \"games\": []}".utf8)
    private static let one = Data("{\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}".utf8)
    private static let two = Data("{\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}, {\"appid\": 2, \"runner\": \"winehq-staging-11.18\"}]}".utf8)

    @Test("Additions, removals and modifications are typed and AppID-sorted")
    func typedChanges() throws {
        let preview = try ProfileEditPreview.make(current: Self.one, proposed: Self.two)
        #expect(preview.changes.map(\.appid) == [2])
        #expect(preview.changes.first?.kind == .added)
        let removed = try ProfileEditPreview.make(current: Self.two, proposed: Self.one)
        #expect(removed.changes.map(\.appid) == [2])
        #expect(removed.changes.first?.kind == .removed)
        let modified = try ProfileEditPreview.make(
            current: Data("{\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}".utf8),
            proposed: Data("{\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\", \"optimize\": {\"renderer\": \"dxmt\"}}]}".utf8))
        #expect(modified.changes.count == 1)
        #expect(modified.changes.first?.kind == .modified)
        #expect(modified.changes.first?.after?.contains("dxmt") == true)
    }

    @Test("Reordered equivalent documents produce no changes but different digests")
    func reordered() throws {
        let a = Data("{\"schema\": 1, \"games\": [{\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}, {\"appid\": 2, \"runner\": \"winehq-staging-11.18\"}]}".utf8)
        let b = Data("{\"schema\": 1, \"games\": [{\"appid\": 2, \"runner\": \"winehq-staging-11.18\"}, {\"appid\": 1, \"runner\": \"winehq-staging-11.18\"}]}".utf8)
        let preview = try ProfileEditPreview.make(current: a, proposed: b)
        #expect(preview.changes.isEmpty)
        #expect(preview.beforeDigest != preview.afterDigest)
    }

    @Test("Invalid input on either side is rejected")
    func invalidSides() throws {
        let bad = Data("{\"schema\": 2, \"games\": []}".utf8)
        do {
            _ = try ProfileEditPreview.make(current: bad, proposed: Self.empty)
            Issue.record("invalid current accepted")
        } catch let GameProfilesError.invalid(errs) {
            #expect(errs.contains { $0.contains("schema") })
        } catch { Issue.record("wrong error \(error)") }
        do {
            _ = try ProfileEditPreview.make(current: Self.empty, proposed: bad)
            Issue.record("invalid proposed accepted")
        } catch let GameProfilesError.invalid(errs) {
            #expect(errs.contains { $0.contains("schema") })
        } catch { Issue.record("wrong error \(error)") }
    }

    @Test("Mixed changes sort numerically with exact before/after rows")
    func mixedChanges() throws {
        let current = Data("""
        {"schema": 1, "games": [{"appid": 1, "runner": "winehq-staging-11.18"}, {"appid": 2, "runner": "winehq-staging-11.18"}]}
        """.utf8)
        let proposed = Data("""
        {"schema": 1, "games": [{"appid": 2, "runner": "winehq-staging-11.18", "optimize": {"renderer": "dxmt"}}, {"appid": 10, "runner": "winehq-staging-11.18"}]}
        """.utf8)
        let preview = try ProfileEditPreview.make(current: current, proposed: proposed)
        #expect(preview.changes.map(\.appid) == [1, 2, 10])
        #expect(preview.changes.map(\.kind) == [.removed, .modified, .added])
        #expect(preview.changes[0].before == "1\twinehq-staging-11.18\t-\t-\t-")
        #expect(preview.changes[0].after == nil)
        #expect(preview.changes[1].before == "2\twinehq-staging-11.18\t-\t-\t-")
        #expect(preview.changes[1].after == "2\twinehq-staging-11.18\tdxmt\t-\t-")
        #expect(preview.changes[2].before == nil)
        #expect(preview.changes[2].after == "10\twinehq-staging-11.18\t-\t-\t-")
    }

    @Test("Digests are exact-byte SHA-256 of the inputs")
    func digestAccuracy() throws {
        let preview = try ProfileEditPreview.make(current: Self.empty, proposed: Self.one)
        #expect(preview.beforeDigest == "7b181da56fbb1ccba52d0ead4a7cc7b14867ffb3ccb49420cb761a3b4cd8175a")
        #expect(preview.afterDigest == "656ced2657429eff64c92ef9cbc675e12060677379c77b8ae2e2b67bd7c994d8")
    }
}