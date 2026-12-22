import Foundation

// Issue #3E: headless profile-edit request interface. Strict JSON requests
// for previewing proposed profiles or rollback previews by backup ID.
// Unknown fields, commands, filesystem paths and direct authorize/commit
// requests are rejected. Results are structured and deterministic; the
// interface never modifies stored documents and never manufactures approval.
enum ProfileEditRequestError: Error, Equatable {
    case unknownKind
    case unknownField(String)
    case missingField(String)
    case invalidBackupID
}

enum ProfileEditRequest {
    enum Kind: Equatable {
        case preview(Data)
        case rollbackPreview(String)
    }

    struct Result: Equatable {
        let beforeDigest: String
        let afterDigest: String
        let changes: [ProfileRowChange]
    }

    private static let previewKeys: Set<String> = ["kind", "proposed"]
    private static let rollbackKeys: Set<String> = ["kind", "backupId"]

    static func parse(_ data: Data) throws -> Kind {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ProfileEditRequestError.unknownField("root")
        }
        guard let kind = object["kind"] as? String else {
            throw ProfileEditRequestError.missingField("kind")
        }
        switch kind {
        case "preview":
            for key in object.keys.sorted() where !previewKeys.contains(key) {
                throw ProfileEditRequestError.unknownField(key)
            }
            guard let proposed = object["proposed"] else {
                throw ProfileEditRequestError.missingField("proposed")
            }
            guard JSONSerialization.isValidJSONObject(proposed) else {
                throw ProfileEditRequestError.unknownField("proposed")
            }
            // Validate the ORIGINAL proposed values before canonicalization;
            // re-serializing would coerce floats into valid integers.
            try GameProfiles.requireIntegralNumbers(proposed)
            let proposedData = try JSONSerialization.data(withJSONObject: proposed, options: [.sortedKeys])
            return .preview(proposedData)
        case "rollback":
            for key in object.keys.sorted() where !rollbackKeys.contains(key) {
                throw ProfileEditRequestError.unknownField(key)
            }
            guard let backupID = object["backupId"] as? String else {
                throw ProfileEditRequestError.missingField("backupId")
            }
            guard backupID.count == 64, backupID.allSatisfy({ $0.isHexDigit }) else {
                throw ProfileEditRequestError.invalidBackupID
            }
            return .rollbackPreview(backupID)
        default:
            throw ProfileEditRequestError.unknownKind
        }
    }

    /// Read-only handling: previews only, never writes and never approves.
    static func handle(_ request: Kind, store: ProfileStore) throws -> Result {
        let preview: ProfileEditPreview
        switch request {
        case .preview(let proposed):
            preview = try ProfileEditPreview.make(current: try store.current(), proposed: proposed)
        case .rollbackPreview(let backupID):
            preview = try ProfileRollback.preview(store: store, backupID: backupID)
        }
        return Result(beforeDigest: preview.beforeDigest,
                      afterDigest: preview.afterDigest,
                      changes: preview.changes)
    }
}