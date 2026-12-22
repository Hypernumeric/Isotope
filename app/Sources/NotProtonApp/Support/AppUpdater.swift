import Foundation

/// Isotope updater isolation (Issue #4).
///
/// The inherited upstream NotNotProton Sparkle feed (SUFeedURL) and signing
/// key (SUPublicEDKey) were removed from app/Info.plist, so no automatic or
/// manual update check can run. Kept as a no-op seam so call sites stay
/// stable until Isotope has its own reviewed, signed feed.
@MainActor
final class AppUpdater {

    func check() {}
}