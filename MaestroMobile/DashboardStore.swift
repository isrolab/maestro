import Foundation
import Observation

/// Reads the files the Macs write to iCloud Drive › Maestro (one per computer) and merges them.
/// The folder is chosen once (Files picker); a bookmark keeps access across launches.
@MainActor @Observable
final class DashboardStore {
    private(set) var snapshots: [DashboardSnapshot] = []
    private(set) var folderName: String?
    private(set) var lastRead: Date?
    private(set) var error: String?
    private(set) var isLoading = false

    var hasFolder: Bool { folderName != nil }

    private static let bookmarkKey = "maestroFolderBookmark"
    private var folder: URL?

    init() {
        #if DEBUG
        // Simulator tests: `-folder <path>` reads a folder directly, without the picker.
        if let i = CommandLine.arguments.firstIndex(of: "-folder"), i + 1 < CommandLine.arguments.count {
            folder = URL(fileURLWithPath: CommandLine.arguments[i + 1], isDirectory: true)
            folderName = folder?.lastPathComponent
            return
        }
        #endif
        if let data = UserDefaults.standard.data(forKey: Self.bookmarkKey) {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale) {
                folder = url
                folderName = url.lastPathComponent
                if stale { saveBookmark(url) }
            }
        }
    }

    func choose(_ url: URL) {
        guard url.startAccessingSecurityScopedResource() else { error = "No access to that folder."; return }
        defer { url.stopAccessingSecurityScopedResource() }
        saveBookmark(url)
        folder = url
        folderName = url.lastPathComponent
        refresh()
    }

    func forget() {
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
        folder = nil
        folderName = nil
        snapshots = []
    }

    private func saveBookmark(_ url: URL) {
        if let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: Self.bookmarkKey)
        }
    }

    func refresh() {
        guard let folder, !isLoading else { return }
        isLoading = true
        Task.detached(priority: .userInitiated) {
            let result = Self.read(folder)
            await MainActor.run {
                self.isLoading = false
                self.lastRead = Date()
                switch result {
                case .success(let list):
                    self.error = list.isEmpty ? "No Mac has shared its usage yet. On the Mac: Maestro › Settings › iPhone & iPad." : nil
                    self.snapshots = list.sorted { $0.generatedAt > $1.generatedAt }
                case .failure(let e):
                    self.error = e.localizedDescription
                }
            }
        }
    }

    /// Reads every `*.json` in the folder. iCloud files not on the device yet are asked for, and show up
    /// at the next refresh.
    nonisolated private static func read(_ folder: URL) -> Result<[DashboardSnapshot], Error> {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        var list: [DashboardSnapshot] = []
        var failure: Error?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: [], error: nil) { dir in
            do {
                let names = try fm.contentsOfDirectory(atPath: dir.path)
                for name in names {
                    let url = dir.appendingPathComponent(name)
                    if name.hasPrefix("."), name.hasSuffix(".icloud") {
                        // Placeholder ".Mac-Studio.json.icloud": download the real file.
                        let real = dir.appendingPathComponent(String(name.dropFirst().dropLast(".icloud".count)))
                        try? fm.startDownloadingUbiquitousItem(at: real)
                        continue
                    }
                    guard name.hasSuffix(".json") else { continue }
                    try? fm.startDownloadingUbiquitousItem(at: url)
                    var readError: NSError?
                    NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &readError) { file in
                        // A Mac's file is a few KB: anything over 1 MB isn't one of them.
                        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                        guard size <= Self.maxFileSize else { return }
                        if let data = try? Data(contentsOf: file),
                           let s = try? DashboardSnapshot.decoder.decode(DashboardSnapshot.self, from: data) {
                            list.append(s)
                        }
                    }
                }
            } catch {
                failure = scoped ? error : NSError(domain: "Maestro", code: 1, userInfo: [NSLocalizedDescriptionKey:
                    "Access to the folder was lost: choose it again in Settings."])
            }
        }
        if let failure { return .failure(failure) }
        return .success(list)
    }

    nonisolated static let maxFileSize = 1024 * 1024

    // MARK: Merged figures

    /// Plan usage comes from the account: take the freshest reading of any computer.
    var planSource: DashboardSnapshot? {
        snapshots.filter { $0.planUpdatedAt != nil }.max { $0.planUpdatedAt! < $1.planUpdatedAt! } ?? snapshots.first
    }

    var account: DashboardSnapshot.Account? { snapshots.compactMap(\.account).first }

    func sum(_ key: KeyPath<DashboardSnapshot, DashboardSnapshot.Tokens>) -> DashboardSnapshot.Tokens {
        snapshots.reduce(.zero) { .init(tokens: $0.tokens + $1[keyPath: key].tokens, calls: $0.calls + $1[keyPath: key].calls) }
    }

    func sum<T: AdditiveArithmetic>(_ key: KeyPath<DashboardSnapshot, T>) -> T {
        snapshots.reduce(.zero) { $0 + $1[keyPath: key] }
    }

    func merged(_ key: KeyPath<DashboardSnapshot, [DashboardSnapshot.Named]>, top n: Int = 5) -> [DashboardSnapshot.Named] {
        var d: [String: Double] = [:]
        for s in snapshots { for x in s[keyPath: key] { d[x.name, default: 0] += x.tokens } }
        return d.map { .init(name: $0.key, tokens: $0.value) }.sorted { $0.tokens > $1.tokens }.prefix(n).map { $0 }
    }

    /// Period of the top models and projects (files of older Mac versions: 30 days).
    var topPeriod: String { snapshots.first?.topPeriod ?? "30 days" }

    var tokensPerDay: [DashboardSnapshot.DayTokens] {
        var d: [Date: Int] = [:]
        for s in snapshots { for x in s.tokensPerDay { d[x.day, default: 0] += x.tokens } }
        return d.map { .init(day: $0.key, tokens: $0.value) }.sorted { $0.day < $1.day }
    }

    /// The current 5-hour window, estimated: the earliest window still open on any computer, with the
    /// tokens of every computer's open window.
    func sessionEstimate(now: Date = Date()) -> DashboardSnapshot.SessionEstimate? {
        let open = snapshots.compactMap(\.sessionEstimate).filter { $0.end > now }
        guard let first = open.min(by: { $0.start < $1.start }) else { return nil }
        return .init(start: first.start, end: first.end, tokens: open.reduce(0) { $0 + $1.tokens }, calls: open.reduce(0) { $0 + $1.calls })
    }
}
