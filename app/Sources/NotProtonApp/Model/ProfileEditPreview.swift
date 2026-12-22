import Foundation

// Reusable app model for Issue #3A: validates and compiles a current and a
// proposed profiles document, retaining exact-byte SHA-256 digests and typed
// before/after row changes sorted by AppID. No persistence, consent or UI.
struct ProfileRowChange: Equatable, Sendable {
    enum Kind: String, Sendable { case added, removed, modified }
    let appid: UInt32
    let kind: Kind
    let before: String?
    let after: String?
}

struct ProfileEditPreview: Equatable, Sendable {
    let beforeDigest: String
    let afterDigest: String
    let changes: [ProfileRowChange]

    /// Rows keyed by AppID, produced by the validated compiler only.
    private static func rows(from data: Data) throws -> [UInt32: String] {
        let compiled = try GameProfileRouting.compile(data)
        var out: [UInt32: String] = [:]
        for line in compiled.split(separator: "\n") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 5, let appid = UInt32(fields[0]), out[appid] == nil else {
                throw GameProfilesError.invalid(["Invalid compiled profile row"])
            }
            out[appid] = String(line)
        }
        return out
    }

    static func make(current: Data, proposed: Data) throws -> ProfileEditPreview {
        let beforeRows = try Self.rows(from: current)
        let afterRows = try Self.rows(from: proposed)
        var changes: [ProfileRowChange] = []
        for appid in Set(beforeRows.keys).union(Set(afterRows.keys)).sorted() {
            switch (beforeRows[appid], afterRows[appid]) {
            case (nil, let after?):
                changes.append(ProfileRowChange(appid: appid, kind: .added, before: nil, after: after))
            case (let before?, nil):
                changes.append(ProfileRowChange(appid: appid, kind: .removed, before: before, after: nil))
            case (let before?, let after?) where before != after:
                changes.append(ProfileRowChange(appid: appid, kind: .modified, before: before, after: after))
            default:
                break
            }
        }
        return ProfileEditPreview(beforeDigest: Digest.sha256(of: current),
                                  afterDigest: Digest.sha256(of: proposed),
                                  changes: changes)
    }
}