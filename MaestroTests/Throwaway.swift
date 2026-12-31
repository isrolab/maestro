import Foundation

/// A folder for one test, removed with the suite's value that holds it, also when the test fails.
final class TempFolder: Sendable {
    let url: URL

    init(_ name: String) throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("maestro-\(name)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

/// Settings kept in memory. A real suite leaves an empty file in ~/Library/Preferences, even once its domain is removed.
/// The suite's name is fixed, so that a call not covered here can't reach the app's own settings.
final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]

    init() { super.init(suiteName: "maestro-tests")! }

    override func object(forKey key: String) -> Any? { values[key] }
    override func data(forKey key: String) -> Data? { values[key] as? Data }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values[key] = nil }
}
