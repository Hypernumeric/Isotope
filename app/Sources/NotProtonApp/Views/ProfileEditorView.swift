import SwiftUI

// Issue #3I: profile editor container. Embeds the review component with an
// injected model; supports JSON proposals and rollback by backup ID;
// invalidates pending reviews when input changes; separates editing,
// preview and confirmation; scrollable. Presentation only.
struct ProfileEditorView: View {
    @Bindable var model: ProfileReviewModel
    @State private var proposalJSON = ""
    @State private var backupID = ""
    @State private var activationDocument: Data?
    private let session: ProfileEditorSession?
    private var backups: [ProfileBackupEntry] { session?.entries ?? [] }
    var review: ProfileReviewView { ProfileReviewView(model: model, session: session) }

    init(model: ProfileReviewModel) {
        self.model = model
        session = nil
    }

    init(session: ProfileEditorSession) {
        self.model = session.reviewModel
        self.session = session
        _proposalJSON = State(initialValue: String(decoding: session.document ?? Data(), as: UTF8.self))
    }

    private var selectedBackup: Binding<String?> {
        Binding(get: { backups.contains { $0.backupID == backupID } ? backupID : nil },
                set: { backupID = $0 ?? "" })
    }

    /// Builds a preview request from edited JSON; nil when unparseable.
    static func previewRequest(_ json: String) -> Data? {
        guard let data = json.data(using: .utf8),
              (try? JSONSerialization.jsonObject(with: data)) != nil else { return nil }
        return Data("{\"kind\": \"preview\", \"proposed\": \(json)}".utf8)
    }

    /// Builds a rollback request from a 64-hex backup ID; nil otherwise.
    static func rollbackRequest(_ id: String) -> Data? {
        guard id.count == 64, id.allSatisfy({ $0.isHexDigit }) else { return nil }
        return Data("{\"kind\": \"rollback\", \"backupId\": \"\(id)\"}".utf8)
    }

    /// Testable input-change invalidation used by both editor bindings.
    static func inputChanged(model: ProfileReviewModel) {
        model.resetDraftFeedback()
    }

    enum Input { case proposal(String), rollback(String) }

    static func preview(_ input: Input, model: ProfileReviewModel) {
        let request: Data?
        let message: String
        switch input {
        case .proposal(let text):
            request = previewRequest(text)
            message = String(localized: "Invalid proposal JSON")
        case .rollback(let id):
            request = rollbackRequest(id)
            message = String(localized: "Backup ID must be 64 hex characters")
        }
        guard let request else {
            model.resetDraftFeedback(error: message)
            return
        }
        model.submit(request)
    }

    static func title(_ id: UInt32) -> String {
        switch id {
        case 816090: "Space Hulk: Deathwing – Enhanced Edition"
        case 2272360: "Dawn of War IV"
        default: String(localized: "Steam App \(String(id))")
        }
    }

    @ViewBuilder private func savedGames(_ saved: Data, session: ProfileEditorSession) -> some View {
        if let games = try? GameProfiles.parse(saved), !games.isEmpty {
            GroupBox("Saved game settings") {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(games, id: \.appid) { game in
                        if game.appid != games.first?.appid { Divider() }
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(Self.title(game.appid)).fontWeight(.medium)
                                let runner = game.runner == "winehq-staging-11.18" ? "WineHQ Staging 11.18" : game.runner
                                let graphics = game.renderer?.uppercased() ?? String(localized: "No graphics override")
                                let audio = game.audio == nil ? String(localized: "Default audio") : String(localized: "XAudio 2.7 fix")
                                Text("\(runner) · \(graphics) · \(audio)")
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer()
                            let canRestore = session.canRestoreBundled(game)
                            Menu("Edit") {
                                if game.renderer != nil {
                                    Button("Preview removing game optimizations") {
                                        session.previewGame(game.appid, saved: saved, restore: false)
                                    }
                                }
                                if canRestore {
                                    Button("Preview bundled settings") {
                                        session.previewGame(game.appid, saved: saved, restore: true)
                                    }
                                }
                            }
                            .fixedSize()
                            .disabled((!canRestore && game.renderer == nil) || model.pendingReviewID != nil || Data(proposalJSON.utf8) != saved || !backupID.isEmpty)
                        }
                    }
                }.padding(6)
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Profiles") .font(.title2.bold())
                Text("Saving a profile does not change the active Steam launcher.")
                    .foregroundStyle(.secondary)
                if let session, let saved = session.document {
                    savedGames(saved, session: session)
                    if !session.launcherReady {
                        Label {
                            Text("To activate profiles, set up or repair WineHQ in Home, then reopen Profiles.")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                    } else {
                        Text(session.routingMatchesSaved ? "Active routing matches the saved profile." :
                             (session.hasActiveRouting ? "Active routing differs from the saved profile." : "Using bundled defaults."))
                    }
                    if let error = session.activationError { Text(error).foregroundStyle(.red) }
                    Button("Activate saved profile") { activationDocument = saved }
                        .disabled(!session.launcherReady || session.routingMatchesSaved || model.pendingReviewID != nil ||
                                  Data(proposalJSON.utf8) != saved || !backupID.isEmpty)
                        .confirmationDialog("Activate saved profile?", isPresented: Binding(
                            get: { activationDocument != nil },
                            set: { if !$0 { activationDocument = nil } }
                        ), titleVisibility: .visible, presenting: activationDocument) { captured in
                            Button("Activate") { session.activate(displayed: captured, approved: true) }
                                .disabled(!session.launcherReady)
                            Button("Cancel", role: .cancel) {}
                        } message: { _ in
                            Text("Replace routing for future Steam launches using this version of the launcher. Running games are unaffected.")
                        }
                }
                DisclosureGroup("Advanced editing and rollback") {
                    GroupBox("Proposal JSON") {
                        TextEditor(text: $proposalJSON)
                            .font(.system(.body, design: .monospaced))
                            .frame(minHeight: 120)
                            .onChange(of: proposalJSON) { _, _ in
                                Self.inputChanged(model: model)
                            }
                    }
                    GroupBox("Rollback backup") {
                        ProfileBackupPicker(entries: backups, selection: selectedBackup)
                            .frame(height: backups.isEmpty ? 24 : 108)
                            .onChange(of: backups) { previous, current in
                                if previous.contains(where: { $0.backupID == backupID }),
                                   !current.contains(where: { $0.backupID == backupID }) {
                                    backupID = ""
                                }
                            }
                        TextField("64-hex SHA-256", text: $backupID)
                            .onChange(of: backupID) { _, _ in
                                Self.inputChanged(model: model)
                            }
                    }
                    // Preview
                    HStack {
                        Button("Preview proposal") {
                            Self.preview(.proposal(proposalJSON), model: model)
                        }
                        .disabled(proposalJSON.isEmpty)
                        Button("Preview rollback") {
                            Self.preview(.rollback(backupID), model: model)
                        }
                        .disabled(backupID.isEmpty)
                    }
                }
                // Confirmation lives inside the embedded review component.
                if model.pendingReviewID != nil || !model.validationErrors.isEmpty || model.saveOutcome != nil {
                    review
                }
            }
            .padding()
        }
    }
}