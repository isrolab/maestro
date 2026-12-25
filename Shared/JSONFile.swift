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
    /// Writes the data to a temporary file next to `url`, then renames it over `url`: readers see the old file or
    /// the new one, never half of it. Keeps `url`'s permissions when it exists, else uses `permissions`.
    func writeAtomically(to url: URL, permissions: Int? = nil) throws {
        let fm = FileManager.default
        let keep = (try? fm.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int
        try write(to: url, options: .atomic)
        if let mode = keep ?? permissions { try? fm.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path) }
    }
}
