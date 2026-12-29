import Foundation

/// The app's own JSON files (instances, activity, plan history, layouts): failures are logged, never silent,
/// and a file that exists but can't be read is set aside instead of being overwritten.
enum StoredFile {
    /// The decoded file; nil when it doesn't exist. A file that exists but doesn't decode is renamed
    /// `<name>.bad` (replacing an older one) so starting afresh doesn't destroy it.
    static func load<T: Decodable>(_ type: T.Type, from url: URL, decoder: JSONDecoder = JSONDecoder()) -> T? {
        let data: Data
        do { data = try Data(contentsOf: url) } catch {
            if FileManager.default.fileExists(atPath: url.path) {
                Log.files.error("Can't read \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
            return nil
        }
        do { return try decoder.decode(type, from: data) } catch {
            let bad = badURL(for: url)
            Log.files.error("\(url.lastPathComponent, privacy: .public) is unreadable (\(String(describing: error), privacy: .public)); kept as \(bad.lastPathComponent, privacy: .public)")
            let fm = FileManager.default
            try? fm.removeItem(at: bad)
            do { try fm.moveItem(at: url, to: bad) } catch {
                Log.files.error("Can't set \(url.lastPathComponent, privacy: .public) aside: \(error.localizedDescription, privacy: .public)")
            }
            return nil
        }
    }

    static func badURL(for url: URL) -> URL { url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".bad") }

    /// Encodes and writes atomically (creating the folder). False, and logged, when it failed.
    @discardableResult
    static func save<T: Encodable>(_ value: T, to url: URL, encoder: JSONEncoder = JSONEncoder()) -> Bool {
        do {
            let data = try encoder.encode(value)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.writeAtomically(to: url)
            return true
        } catch {
            Log.files.error("Can't write \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}
