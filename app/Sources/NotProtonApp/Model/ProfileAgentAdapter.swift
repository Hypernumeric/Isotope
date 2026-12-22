import Foundation

// Issue #3N: local-agent preview interface. Headless JSON request/response
// adapter over the existing ProfileEditRequest interface. Returns
// deterministic structured changes, digests and validation errors; rejects
// approval, commit, activation and arbitrary filesystem operations; storage
// remains unchanged.
enum ProfileAgentAdapter {
    typealias Response = (data: Data, status: Int32)

    private static func failure(_ message: String) -> Response {
        let json = try? JSONSerialization.data(withJSONObject: ["ok": false, "error": message], options: [.sortedKeys])
        return (json ?? Data(#"{"ok":false,"error":"encoding"}"#.utf8), 1)
    }

    static func command(_ arguments: [String], input: FileHandle, store: ProfileStore) -> Response {
        guard arguments == ["--profile-preview"] else { return failure("unexpectedArguments") }
        let limit = 1_048_576
        var data = Data()
        do {
            while let chunk = try input.read(upToCount: min(65536, limit + 1 - data.count)), !chunk.isEmpty {
                data.append(chunk)
                if data.count > limit { return failure("requestTooLarge") }
            }
        } catch { return failure("inputUnavailable") }
        return response(data, store: store)
    }

    /// Handles one request; never writes to storage.
    static func handle(_ request: Data, store: ProfileStore) -> Data {
        response(request, store: store).data
    }

    private static func response(_ request: Data, store: ProfileStore) -> Response {
        let kind: ProfileEditRequest.Kind
        do { kind = try ProfileEditRequest.parse(request) }
        catch let error as ProfileEditRequestError { return failure(String(describing: error)) }
        catch GameProfilesError.invalid(let reasons) { return failure(reasons.sorted().joined(separator: "; ")) }
        catch { return failure("invalidJSON") }
        do {
            let result = try ProfileEditRequest.handle(kind, store: store)
            let response: [String: Any] = [
                "ok": true,
                "beforeDigest": result.beforeDigest,
                "afterDigest": result.afterDigest,
                "changes": result.changes.map { change -> [String: Any] in
                    ["appID": change.appid, "kind": change.kind.rawValue,
                     "before": change.before as Any, "after": change.after as Any]
                },
            ]
            return (try JSONSerialization.data(withJSONObject: response, options: [.sortedKeys]), 0)
        } catch GameProfilesError.invalid(let reasons) {
            return failure(reasons.sorted().joined(separator: "; "))
        } catch let error as ProfileRollbackError {
            return failure(String(describing: error))
        } catch { return failure("profileUnavailable") }
    }
}
