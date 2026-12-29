import Foundation

/// A JSON file (or data) whose top level is an object; nil when it is missing, unreadable or not an object.
func readJSONObject(_ url: URL) -> [String: Any]? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return readJSONObject(data)
}

func readJSONObject(_ data: Data) -> [String: Any]? {
    (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}

extension Data {
    /// Writes the data to a temporary file next to `url`, sets its permissions, then renames it over `url`: readers
    /// see the old file or the new one, never half of it, and never with other permissions. Keeps `url`'s
    /// permissions when it exists (unless `keepExisting` is false), else uses `permissions` (nil: the default).
    func writeAtomically(to url: URL, permissions: Int? = nil, keepExisting: Bool = true) throws {
        let fm = FileManager.default
        let existing = keepExisting ? (try? fm.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int : nil
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        try write(to: tmp)
        do {
            if let mode = existing ?? permissions { try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: tmp.path) }
            guard rename(tmp.path, url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
    }
}
