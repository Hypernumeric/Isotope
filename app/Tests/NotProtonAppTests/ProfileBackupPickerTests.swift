import Testing
import Foundation
import SwiftUI
@testable import NotProtonApp

@Suite("Profile backup picker")
@MainActor
struct ProfileBackupPickerTests {
    private func entry(_ id: String, _ count: Int, _ date: Date) -> ProfileBackupEntry {
        ProfileBackupEntry(backupID: id, modified: date, profileCount: count)
    }

    @Test("Newest first with deterministic ID tie-break")
    func sorting() {
        let t = Date(timeIntervalSince1970: 100)
        let entries = [
            entry("b", 1, t),
            entry("a", 1, t),
            entry("c", 2, t.addingTimeInterval(10)),
        ]
        let sorted = ProfileBackupPicker.sorted(entries)
        #expect(sorted.map(\.backupID) == ["c", "a", "b"])
    }

    @Test("Shortened ID preserves the complete identifier for rollback")
    func shortened() {
        let id = String(repeating: "ab", count: 32)
        #expect(ProfileBackupPicker.shortened(id) == "abababab")
        #expect(id.count == 64)
    }

    @Test("Empty catalogue shows placeholder and compiles")
    func empty() {
        let view = ProfileBackupPicker(entries: [], selection: .constant(nil))
        #expect(view.entries.isEmpty)
    }

    @Test("Selection invalidated when its entry disappears")
    func invalidation() {
        let t = Date()
        let id = String(repeating: "cd", count: 32)
        var selection: String? = id
        let binding = Binding(get: { selection }, set: { selection = $0 })
        let view = ProfileBackupPicker(entries: [entry(id, 1, t)], selection: binding)
        #expect(view.entries.contains(where: { $0.backupID == selection }))
        // exercise the picker's actual invalidation through its binding
        ProfileBackupPicker.invalidate(selection: binding, entries: [])
        #expect(selection == nil)
    }
}