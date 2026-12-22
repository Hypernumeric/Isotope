import SwiftUI

struct ProfilePane: View {
    let session: ProfileEditorSession

    var body: some View {
        VStack {
            if let error = session.lastError {
                Text(error).foregroundStyle(.red).textSelection(.enabled)
                Button("Retry") { load() }
            }
            if let document = session.document {
                ProfileEditorView(session: session)
                    .id(document)
                    .disabled(session.lastError != nil)
            }
        }
        .onAppear { load() }
        .onDisappear { session.reviewModel.resetDraftFeedback() }
    }

    private func load() {
        if session.document == nil { session.start() }
        else { session.refresh() }
    }
}
