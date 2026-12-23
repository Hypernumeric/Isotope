import Foundation
import Observation

// Issue #3M: profile editor session model. Injected storage and bundled
// defaults; bootstraps through ProfileBootstrap; loads the current document,
// review model and backup catalogue; refreshes after successful saves or
// rollbacks; surfaces initialization and refresh failures without silently
// resetting user data. Activation requires separate confirmation.
@MainActor
@Observable
final class ProfileEditorSession {
    private var bundledGames: [GameProfile] = []
    private(set) var document: Data?
    private(set) var entries: [ProfileBackupEntry] = []
    private(set) var lastError: String?
    private(set) var activationError: String?
    private(set) var routingMatchesSaved = false
    private(set) var hasActiveRouting = false
    private(set) var launcherReady = false

    func activate(displayed: Data, approved: Bool) {
        guard approved else { return }
        guard lastError == nil, reviewModel.pendingReviewID == nil, displayed == document else {
            activationError = String(localized: "Review the saved profile again before activating it.")
            return
        }
        refreshLauncherStatus()
        guard launcherReady else {
            activationError = String(localized: "Launcher setup is incomplete. Check Home and try again.")
            return
        }
        do {
            let token = try ProfileActivationAuthorization.issue(saved: displayed, approved: approved)
            try store.activate(approval: token)
            reviewModel.resetDraftFeedback()
            refresh()
        } catch {
            refresh()
            activationError = String(localized: "Could not activate the saved profile. Check the saved settings and try again. (\(String(describing: error)))")
        }
    }

    let reviewModel: ProfileReviewModel
    let store: ProfileStore
    let bundledDefault: URL
    let launcherFiles: () -> [DeploymentContent.File]

    init(
        store: ProfileStore, bundledDefault: URL,
        launcherFiles: @escaping () -> [DeploymentContent.File] = { [] }
    ) {
        self.store = store
        self.bundledDefault = bundledDefault
        self.launcherFiles = launcherFiles
        self.reviewModel = ProfileReviewModel(coordinator: ProfileReviewCoordinator(store: store))
    }

    static func packaged(
        payload: URL? = try? InstallPayload.root(), support: URL = SupportPaths.support,
        compatTools: URL = SupportPaths.Steam.compatTools
    ) -> ProfileEditorSession? {
        guard let payload else { return nil }
        return ProfileEditorSession(store: ProfileStore(directory: support.appending(path: "profiles")),
                                    bundledDefault: payload.appending(path: "games.json")) {
            // The clone inventory alone is not registration. Steam reads the tools
            // file on startup; it must still describe those exact consumers.
            let list = support.appending(path: "tools")
            var info = stat()
            guard lstat(list.path(percentEncoded: false), &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return [] }
            let tools = CompatToolList.installed(runners: support.appending(path: "runners"), file: list)
            let eligible = tools.filter { GameProfiles.allowRunners.contains($0.build) }
            guard (try? Data(contentsOf: list)) == Data(CompatToolList.contents(tools).utf8),
                  (try? DeploymentContent.checkLaunchers(eligible, in: compatTools)) != nil else { return [] }
            return eligible.map {
                DeploymentContent.File(source: payload.appending(path: "run"),
                                       destination: compatTools.appending(path: "\($0.name)/run"),
                                       name: "\($0.name)/run", executable: true)
            }
        }
    }

    /// Bootstraps and loads; failures surface without resetting user data.
    func start() {
        do {
            try ProfileBootstrap(store: store, bundledDefault: bundledDefault).initialize()
            refresh()
        } catch {
            lastError = String(localized: "initialization: \(String(describing: error))")
            refreshLauncherStatus()
        }
    }

    /// Reloads document and catalogue together; publishes only when both
    /// succeed and the document validates. Failures preserve the last valid
    /// snapshot, surface the error and invalidate pending reviews.
    func refresh() {
        do {
            let bytes = try store.current()
            let routing = Data(try GameProfileRouting.compile(bytes).utf8)
            let active = try store.activeRouting()
            let catalogue = try ProfileBackupCatalog.entries(store: store)
            if let previous = document, previous != bytes {
                invalidatePending()
            }
            activationError = nil
            hasActiveRouting = active != nil
            routingMatchesSaved = active == routing
            bundledGames = (try? GameProfiles.parse(Data(contentsOf: bundledDefault))) ?? []
            document = bytes
            entries = catalogue
            lastError = nil
        } catch {
            lastError = String(localized: "refresh: \(String(describing: error))")
            invalidatePending()
        }
        refreshLauncherStatus()
    }

    private func refreshLauncherStatus() {
        let files = launcherFiles()
        guard !files.isEmpty else {
            launcherReady = false
            return
        }
        do {
            launcherReady = try files.allSatisfy { try $0.matches() }
        } catch {
            launcherReady = false
        }
    }

    private func invalidatePending() {
        if let id = reviewModel.pendingReviewID {
            reviewModel.cancel(reviewID: id)
        }
    }

    func canRestoreBundled(_ game: GameProfile) -> Bool {
        guard let bundled = GameProfiles.profile(for: game.appid, in: bundledGames) else { return false }
        return bundled != game
    }

    /// Change only the selected game's optimizations. Save and activation remain separate decisions.
    func previewGame(_ id: UInt32, saved: Data, restore: Bool) {
        guard reviewModel.pendingReviewID == nil else { return }
        do {
            guard lastError == nil, saved == document, try store.current() == saved else {
                reviewModel.resetDraftFeedback(error: String(localized: "Profiles changed. Reopen Profiles before editing."))
                return
            }
            func rows(_ bytes: Data) throws -> [[String: Any]] {
                _ = try GameProfiles.parse(bytes)
                guard let object = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                      let games = object["games"] as? [[String: Any]] else { throw CocoaError(.fileReadCorruptFile) }
                return games
            }
            var games = try rows(saved)
            guard let index = games.firstIndex(where: { $0["appid"] as? UInt32 == id }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            if restore {
                let defaults = try rows(Data(contentsOf: bundledDefault))
                guard let game = defaults.first(where: { $0["appid"] as? UInt32 == id }) else {
                    reviewModel.resetDraftFeedback(error: String(localized: "No bundled settings for this game."))
                    return
                }
                games[index] = game
            } else {
                for key in ["optimize", "audio", "legacyFallback"] { games[index].removeValue(forKey: key) }
            }
            let proposal: [String: Any] = ["schema": 1, "games": games]
            let bytes = try JSONSerialization.data(withJSONObject: proposal, options: .sortedKeys)
            let expected = try ProfileEditPreview.make(current: saved, proposed: bytes)
            guard expected.changes.map(\.appid) == [id] else {
                reviewModel.resetDraftFeedback(error: String(localized: "These settings are already saved."))
                return
            }
            submit(try JSONSerialization.data(withJSONObject: ["kind": "preview", "proposed": proposal]))
            if reviewModel.pendingReviewID != nil && reviewModel.changes != expected.changes {
                reviewModel.resetDraftFeedback(error: String(localized: "Profiles changed. Reopen Profiles before editing."))
            }
        } catch {
            reviewModel.resetDraftFeedback(error: String(localized: "Could not read these settings. Reopen Profiles and try again."))
        }
    }

    /// Submits a request; refreshes on success. Never activates settings.
    func submit(_ request: Data) {
        reviewModel.submit(request)
    }

    /// Confirms a pending review and refreshes document and catalogue.
    func confirm(reviewID: UUID, consent: ProfileReviewModel.Consent) {
        reviewModel.confirm(reviewID: reviewID, consent: consent)
        if reviewModel.saveOutcome == .savedNotActivated {
            refresh()
        }
    }
}