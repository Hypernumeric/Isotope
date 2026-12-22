import SwiftUI

enum Pane: String, CaseIterable, Identifiable, Hashable {
    case status
    case prefixes
    case backups
    case profiles

    var id: String { rawValue }

    var label: String {
        switch self {
        case .profiles: String(localized: "Profiles")
        case .status: String(localized: "Home")
        case .prefixes: String(localized: "Prefixes")
        case .backups: String(localized: "Prefix Backups")
        }
    }

    var symbol: String {
        switch self {
        case .profiles: "slider.horizontal.3"
        case .status: "house"
        case .prefixes: "externaldrive"
        case .backups: "externaldrive.badge.timemachine"
        }
    }
}

struct RootView: View {

    @Environment(\.colorScheme) private var scheme
    @Binding var pane: Pane
    var profiles: ProfileEditorSession?

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                VStack(spacing: 4) {
                    ForEach(Pane.allCases) { item in
                        Button { pane = item } label: {
                            Label(item.label, systemImage: item.symbol)
                                .font(.body.weight(item == pane ? .semibold : .regular))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(item == pane ? Color.accentColor.opacity(0.2) : .clear,
                                            in: RoundedRectangle(cornerRadius: 10))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(item == pane ? .isSelected : [])
                    }
                }
                Spacer()
            }
            .padding(10)
            .foregroundStyle(scheme == .dark ? Color.white : Color.black)
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
        } detail: {
            switch pane {
            case .status: StatusView()
            case .prefixes: PrefixesView()
            case .backups: BackupsView()
            case .profiles:
                if let profiles {
                    ProfilePane(session: profiles)
                } else {
                    Text("Bundled profile defaults are unavailable.")
                }
            }
        }
    }
}