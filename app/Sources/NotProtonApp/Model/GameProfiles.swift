import CoreFoundation
import Foundation

// Typed, immutable game profiles compiled from profiles/games.json.
// Allowlists live here (application code); the profile file only references them.
struct GameProfileAudio: Equatable, Sendable {
    let dll: String
    let policy: String
}

struct GameProfile: Equatable, Sendable {
    let appid: UInt32
    let runner: String
    let renderer: String?
    let legacyFallback: String?
    let audio: GameProfileAudio?
}

enum GameProfilesError: Error, Equatable {
    case invalid([String])
}

enum GameProfiles {
    // Trusted application-owned allowlists.
    static let allowRunners: Set<String> = ["winehq-staging-11.18"]
    static let allowRenderers: Set<String> = ["dxmt", "dxvk"]
    static let allowVariants: Set<String> = ["deathwing-dxmt-816090", "dow4-dxmt-2272360"]
    static let allowAudioDlls: Set<String> = ["xaudio2_7"]
    static let allowAudioPolicies: Set<String> = ["native-then-builtin"]

    private static let gameKeys: Set<String> = ["appid", "runner", "optimize", "legacyFallback", "audio"]
    private static let rootKeys: Set<String> = ["schema", "games"]
    private static let optimizeKeys: Set<String> = ["renderer"]
    private static let audioKeys: Set<String> = ["dll", "policy"]

    private static func isBool(_ value: Any) -> Bool {
        guard let n = value as? NSNumber else { return false }
        return CFGetTypeID(n) == CFBooleanGetTypeID()
    }

    /// Integer JSON numbers only: rejects doubles such as 1.0 or 8.1609e5
    /// that Foundation would otherwise bridge through integer casts.
    /// Shared integral-number guard for pre-canonicalization validation.
    static func requireIntegralNumbers(_ value: Any) throws {
        if let dict = value as? [String: Any] {
            for (key, child) in dict {
                if key == "schema" || key == "appid", let number = child as? NSNumber {
                    guard integerJSON(number) != nil else {
                        throw GameProfilesError.invalid(["\(key) must be an integer JSON value"])
                    }
                }
                try requireIntegralNumbers(child)
            }
        } else if let array = value as? [Any] {
            for child in array { try requireIntegralNumbers(child) }
        }
    }

    private static func integerJSON(_ value: Any) -> Int64? {
        guard let n = value as? NSNumber, !isBool(value) else { return nil }
        let type = String(cString: n.objCType)
        guard ["q", "i", "l", "s", "Q", "I", "L", "S"].contains(type) else { return nil }
        return n.int64Value
    }

    /// Parse and validate the whole document; any defect rejects it with
    /// field-specific diagnostics.
    static func parse(_ data: Data) throws -> [GameProfile] {
        guard let doc = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw GameProfilesError.invalid(["document is not an object"])
        }
        var errs: [String] = []
        for key in doc.keys.sorted() where !rootKeys.contains(key) {
            errs.append("root: unknown key \(key)")
        }
        let schema = doc["schema"]
        guard let schemaInt = integerJSON(schema ?? NSNull()), schemaInt == 1 else {
            errs.append("schema must be the integer 1")
            throw GameProfilesError.invalid(errs)
        }
        if doc["defaults"] != nil {
            errs.append("global defaults must not force renderer for unlisted games")
        }
        guard let games = doc["games"] as? [Any] else {
            errs.append("games must be a list")
            throw GameProfilesError.invalid(errs)
        }
        var profiles: [GameProfile] = []
        var seen = Set<UInt32>()
        for (i, item) in games.enumerated() {
            guard let g = item as? [String: Any] else {
                errs.append("game \(i): not an object")
                continue
            }
            for key in g.keys.sorted() where !gameKeys.contains(key) {
                errs.append("game \(i): unknown key \(key)")
            }
            guard let appidAny = g["appid"], let appid64 = integerJSON(appidAny) else {
                errs.append("game \(i): appid must be an integer")
                continue
            }
            guard appid64 >= 1, appid64 <= UInt64(UInt32.max), let appid = UInt32(exactly: appid64) else {
                errs.append("game \(i): appid must be a positive UInt32")
                continue
            }
            if seen.contains(appid) {
                errs.append("game \(i): duplicate appid \(appid)")
                continue
            }
            seen.insert(appid)
            guard let runner = g["runner"] as? String, allowRunners.contains(runner) else {
                errs.append("game \(i): runner \(String(describing: g["runner"])) not a string or not allowlisted")
                continue
            }
            var renderer: String?
            if let opt = g["optimize"], !(opt is NSNull) {
                guard let optDict = opt as? [String: Any], optDict.keys.allSatisfy({ optimizeKeys.contains($0) }) else {
                    errs.append("game \(i): optimize keys invalid")
                    continue
                }
                guard let r = optDict["renderer"] as? String, allowRenderers.contains(r) else {
                    errs.append("game \(i): renderer \(String(describing: optDict["renderer"])) not a string or not allowlisted")
                    continue
                }
                renderer = r
            }
            var fallback: String?
            if let fb = g["legacyFallback"], !(fb is NSNull) {
                guard let fbStr = fb as? String, allowVariants.contains(fbStr) else {
                    errs.append("game \(i): legacyFallback \(String(describing: fb)) not a string or not allowlisted")
                    continue
                }
                if fbStr.contains("..") || fbStr.hasPrefix("/") {
                    errs.append("game \(i): legacyFallback must not traverse")
                    continue
                }
                if !fbStr.hasSuffix("-\(appid)") {
                    errs.append("game \(i): legacyFallback \(fbStr) does not belong to appid \(appid)")
                    continue
                }
                fallback = fbStr
            }
            var audio: GameProfileAudio?
            if let aud = g["audio"], !(aud is NSNull) {
                guard let audDict = aud as? [String: Any], audDict.keys.allSatisfy({ audioKeys.contains($0) }) else {
                    errs.append("game \(i): audio keys invalid")
                    continue
                }
                guard let dll = audDict["dll"] as? String, allowAudioDlls.contains(dll) else {
                    errs.append("game \(i): audio dll \(String(describing: audDict["dll"])) not a string or not allowlisted")
                    continue
                }
                guard let policy = audDict["policy"] as? String, allowAudioPolicies.contains(policy) else {
                    errs.append("game \(i): audio policy \(String(describing: audDict["policy"])) not a string or not allowlisted")
                    continue
                }
                if policy.isEmpty == false && renderer != "dxmt" {
                    errs.append("game \(i): audio policy requires a dxmt optimize entry")
                }
                audio = GameProfileAudio(dll: dll, policy: policy)
            }
            if fallback != nil && renderer != "dxmt" {
                errs.append("game \(i): legacyFallback requires a dxmt optimize entry")
            }
            if renderer != nil && renderer != "dxmt" && (fallback != nil || audio != nil) {
                errs.append("game \(i): \(renderer!) optimize cannot carry fallback or audio")
                continue
            }
            profiles.append(GameProfile(appid: appid, runner: runner, renderer: renderer,
                                        legacyFallback: fallback, audio: audio))
        }
        if !errs.isEmpty { throw GameProfilesError.invalid(errs) }
        return profiles
    }

    /// Unlisted AppIDs return no profile; unrelated games inherit nothing.
    static func profile(for appid: UInt32, in profiles: [GameProfile]) -> GameProfile? {
        profiles.first { $0.appid == appid }
    }
}