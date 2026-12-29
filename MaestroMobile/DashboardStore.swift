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
                case .success(let read):
                    self.error = read.snapshots.isEmpty
                        ? (read.problems.first ?? "No Mac has shared its usage yet. On the Mac: Maestro › Settings › iPhone & iPad.")
                        : read.problems.isEmpty ? nil
                        : "\(read.problems.count) file\(read.problems.count == 1 ? "" : "s") couldn't be read: " + read.problems.joined(separator: "; ")
                    self.snapshots = read.snapshots.sorted { $0.generatedAt > $1.generatedAt }
                case .failure(let e):
                    self.error = e.localizedDescription
                }
            }
        }
    }

    struct ReadResult: Sendable {
        var snapshots: [DashboardSnapshot] = []
        /// Files that couldn't be read (the coordinator's error), by name.
        var problems: [String] = []
    }

    /// Reads every `*.json` in the folder. iCloud files not on the device yet are asked for, and show up
    /// at the next refresh. The folder is listed under one coordinated read, then each file is read under its own,
    /// one after the other (a coordinator is never used inside another one's block).
    nonisolated private static func read(_ folder: URL) -> Result<ReadResult, Error> {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        let coordinator = NSFileCoordinator()
        var files: [URL] = []
        var failure: Error?
        var folderError: NSError?
        coordinator.coordinate(readingItemAt: folder, options: [], error: &folderError) { dir in
            do {
                for name in try fm.contentsOfDirectory(atPath: dir.path) {
                    if name.hasPrefix("."), name.hasSuffix(".icloud") {
                        // Placeholder ".Mac-Studio.json.icloud": download the real file.
                        let real = dir.appendingPathComponent(String(name.dropFirst().dropLast(".icloud".count)))
                        try? fm.startDownloadingUbiquitousItem(at: real)
                        continue
                    }
                    guard name.hasSuffix(".json") else { continue }
                    files.append(folder.appendingPathComponent(name))
                }
            } catch {
                failure = scoped ? error : NSError(domain: "Maestro", code: 1, userInfo: [NSLocalizedDescriptionKey:
                    "Access to the folder was lost: choose it again in Settings."])
            }
        }
        if let folderError { return .failure(folderError) }
        if let failure { return .failure(failure) }

        var result = ReadResult()
        for url in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            try? fm.startDownloadingUbiquitousItem(at: url)
            var readError: NSError?
            coordinator.coordinate(readingItemAt: url, options: [], error: &readError) { file in
                // A Mac's file is a few KB: anything over 1 MB isn't one of them.
                let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                guard size <= Self.maxFileSize else { return }
                if let data = try? Data(contentsOf: file),
                   let s = try? DashboardSnapshot.decoder.decode(DashboardSnapshot.self, from: data) {
                    result.snapshots.append(s)
                }
            }
            if let readError { result.problems.append("\(url.lastPathComponent) (\(readError.localizedDescription))") }
        }
        return .success(result)
    }

    nonisolated static let maxFileSize = 1024 * 1024

    // MARK: Merged figures (Shared/DashboardMerge.swift)

    var planSource: DashboardSnapshot? { snapshots.planSource }
    var account: DashboardSnapshot.Account? { snapshots.account }
    var topPeriod: String { snapshots.topPeriod }
    var tokensPerDay: [DashboardSnapshot.DayTokens] { snapshots.tokensPerDay }

    func sum(_ key: KeyPath<DashboardSnapshot, DashboardSnapshot.Tokens>) -> DashboardSnapshot.Tokens { snapshots.sum(key) }
    func sum<T: AdditiveArithmetic>(_ key: KeyPath<DashboardSnapshot, T>) -> T { snapshots.sum(key) }
    func merged(_ key: KeyPath<DashboardSnapshot, [DashboardSnapshot.Named]>, top n: Int = 5) -> [DashboardSnapshot.Named] {
        snapshots.merged(key, top: n)
    }
    func sessionEstimate(now: Date = Date()) -> DashboardSnapshot.SessionEstimate? { snapshots.sessionEstimate(now: now) }
}
