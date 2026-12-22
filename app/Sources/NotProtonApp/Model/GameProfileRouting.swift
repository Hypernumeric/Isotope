import Foundation

// Compiles validated game profiles into deterministic launcher-safe routing
// records: AppID, runner ID, optimization ID, legacy fallback ID and audio
// policy ID, tab-separated, AppID-sorted. Absent optional fields are "-".
// Only trusted identifiers are emitted; never shell expressions, paths or raw
// overrides. The only public entry point takes raw Data and validates it
// through GameProfiles.parse, so unvalidated GameProfile values cannot reach
// the serializer.
enum GameProfileRouting {
    static let absent = "-"

    /// Throwing entry point: parses raw JSON, then serializes.
    static func compile(_ data: Data) throws -> String {
        try serialize(GameProfiles.parse(data))
    }

    private static func serialize(_ profiles: [GameProfile]) -> String {
        profiles
            .sorted { $0.appid < $1.appid }
            .map { profile in
                let optimization = profile.renderer ?? absent
                let fallback = profile.legacyFallback ?? absent
                let audio = profile.audio.map { "\($0.dll):\($0.policy)" } ?? absent
                return [String(profile.appid), profile.runner, optimization, fallback, audio]
                    .joined(separator: "\t")
            }
            .joined(separator: "\n")
    }
}