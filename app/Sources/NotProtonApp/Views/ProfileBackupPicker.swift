import SwiftUI

// Issue #3L: backup selection component. Injected catalogue entries and a
// selection binding; newest-first with deterministic ID tie-break; displays
// modification date, profile count and shortened ID while preserving the
// complete identifier; invalidates selections whose entries disappear;
// selection never initiates rollback or approval.
struct ProfileBackupPicker: View {
    let entries: [ProfileBackupEntry]
    @Binding var selection: String?

    static func sorted(_ entries: [ProfileBackupEntry]) -> [ProfileBackupEntry] {
        entries.sorted {
            if $0.modified != $1.modified { return $0.modified > $1.modified }
            return $0.backupID < $1.backupID
        }
    }

    static func shortened(_ id: String) -> String {
        String(id.prefix(8))
    }

    /// Invalidates a selection whose entry is no longer present.
    static func invalidate(selection: Binding<String?>, entries: [ProfileBackupEntry]) {
        if let selected = selection.wrappedValue,
           !entries.contains(where: { $0.backupID == selected }) {
            selection.wrappedValue = nil
        }
    }

    var body: some View {
        Group {
            if entries.isEmpty {
                Text("No backups")
            } else {
                List(Self.sorted(entries), id: \.backupID, selection: $selection) { entry in
                    VStack(alignment: .leading) {
                        Text(entry.modified.formatted(date: .abbreviated, time: .shortened))
                        Text("\(entry.profileCount) \(entry.profileCount == 1 ? String(localized: "profile") : String(localized: "profiles")) · \(Self.shortened(entry.backupID))…")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .onChange(of: entries) { _, current in
            Self.invalidate(selection: $selection, entries: current)
        }
    }
}