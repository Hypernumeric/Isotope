import SwiftUI

// Issue #3H: SwiftUI profile review component. Presentation only; the view
// consumes the injected presentation model and never touches storage,
// activation or the main application. The confirmation dialog captures the
// review ID that opened it; a replacement review never redirects it.
struct ProfileReviewView: View {
    @Bindable var model: ProfileReviewModel
    var session: ProfileEditorSession? = nil
    func confirm(_ id: UUID, approved: Bool) {
        let consent = ProfileReviewModel.Consent(reviewID: id, approved: approved)
        if let session { session.confirm(reviewID: id, consent: consent) }
        else { model.confirm(reviewID: id, consent: consent) }
    }
    @State private var confirming = false
    @State private var dialogReviewID: UUID?

    /// Saving requires at least one reviewed change.
    static func canSave(_ changes: [ProfileRowChange]) -> Bool { !changes.isEmpty }

    /// Labelled, readable rendering of one routing record.
    static func format(_ row: String) -> String {
        let fields = row.split(separator: "\t", omittingEmptySubsequences: false)
        func value(_ index: Int) -> String {
            index < fields.count && fields[index] != "-" ? String(fields[index]) : "—"
        }
        return String(localized: "Runner: \(value(1)) · Renderer: \(value(2)) · Fallback: \(value(3)) · Audio: \(value(4))")
    }

    private func changeLabel(_ change: ProfileRowChange) -> String {
        switch change.kind {
        case .added:
            return String(localized: "Added AppID \(change.appid)\n\(Self.format(change.after ?? ""))")
        case .removed:
            return String(localized: "Removed AppID \(change.appid)\n\(Self.format(change.before ?? ""))")
        case .modified:
            return String(localized: "Modified AppID \(change.appid)\nBefore: \(Self.format(change.before ?? ""))\nAfter: \(Self.format(change.after ?? ""))")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.validationErrors.isEmpty == false {
                ForEach(model.validationErrors, id: \.self) { error in
                    Text(error).foregroundStyle(.red)
                }
            }
            if model.changes.isEmpty {
                Text("No profile changes under review.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.changes, id: \.appid) { change in
                    Text(changeLabel(change))
                }
            }
            switch model.saveOutcome {
            case .savedNotActivated:
                Text("Saved — not activated").foregroundStyle(.green)
            case .failed(let message):
                Text("Save failed: \(message)").foregroundStyle(.red)
            case nil:
                EmptyView()
            }
            HStack {
                Button("Cancel review") {
                    if let id = model.pendingReviewID { model.cancel(reviewID: id) }
                }
                .disabled(model.pendingReviewID == nil)
                Button("Save profile") {
                    dialogReviewID = model.pendingReviewID
                    confirming = true
                }
                .disabled(!Self.canSave(model.changes) || model.pendingReviewID == nil)
            }
        }
        .confirmationDialog("Save profile changes?", isPresented: $confirming) {
            if let id = dialogReviewID {
                Button("Save") {
                    confirm(id, approved: true)
                }
                Button("Decline", role: .cancel) {
                    confirm(id, approved: false)
                }
            }
        } message: {
            Text("Saving stores the profile; it does not activate it.")
        }
    }
}