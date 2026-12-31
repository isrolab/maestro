import Foundation
import Observation
#if canImport(Maestro)
@testable import Maestro      // compiled into the Mac's tests too, where Shared/ is in the app
#endif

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
    @ObservationIgnored private var reading = Latest()
    @ObservationIgnored private let defaults: UserDefaults
    /// Opens the access the Files picker gave to a folder.
    @ObservationIgnored private let access: (URL) -> Bool
    @ObservationIgnored private let read: @Sendable (URL) -> Result<ReadResult, Error>

    /// The parameters are replaced in tests.
    init(defaults: UserDefaults = .standard, access: @escaping (URL) -> Bool = { $0.startAccessingSecurityScopedResource() },
         read: @escaping @Sendable (URL) -> Result<ReadResult, Error> = DashboardStore.read) {
        self.defaults = defaults
        self.access = access
        self.read = read
        #if DEBUG
        // Simulator tests: `-folder <path>` reads a folder directly, without the picker.
        if let i = CommandLine.arguments.firstIndex(of: "-folder"), i + 1 < CommandLine.arguments.count {
            folder = URL(fileURLWithPath: CommandLine.arguments[i + 1], isDirectory: true)
            folderName = folder?.lastPathComponent
            return
        }
        #endif
        if let data = defaults.data(forKey: Self.bookmarkKey) {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale) {
                folder = url
                folderName = url.lastPathComponent
                if stale { saveBookmark(url) }
            }
        }
    }

    func choose(_ url: URL) {
        guard access(url) else { error = "No access to that folder."; return }
        defer { url.stopAccessingSecurityScopedResource() }
        saveBookmark(url)
        folder = url
        folderName = url.lastPathComponent
        snapshots = []          // the other folder's
        isLoading = false
        refresh()
    }

    func forget() {
        _ = reading.begin()     // an answer still on its way must not bring the figures back
        isLoading = false
        error = nil
        lastRead = nil
        defaults.removeObject(forKey: Self.bookmarkKey)
        folder = nil
        folderName = nil
        snapshots = []
    }

    private func saveBookmark(_ url: URL) {
        if let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            defaults.set(data, forKey: Self.bookmarkKey)
        }
    }

    func refresh() {
        guard let folder, !isLoading else { return }
        isLoading = true
        let request = reading.begin()
        let read = read
        Task.detached(priority: .userInitiated) {
            let result = read(folder)
            await MainActor.run {
                guard self.reading.isLast(request) else { return }      // another folder meanwhile, or none
                self.isLoading = false
                self.lastRead = Date()
                switch result {
                case .success(let read):
                    self.error = read.snapshots.isEmpty && read.problems.isEmpty
                        ? "No Mac has shared its usage yet. On the Mac: Maestro › Settings › iPhone & iPad."
                        : read.problems.isEmpty ? nil : read.problems.joined(separator: "\n")
                    self.snapshots = read.snapshots.onePerMac.map { $0.withDays() }
                case .failure(let e):
                    self.error = e.localizedDescription
                }
            }
        }
    }

    struct ReadResult: Sendable {
        var snapshots: [DashboardSnapshot] = []
        /// One line per file that isn't shown: why.
        var problems: [String] = []
    }

    /// Reads every `*.json` in the folder. iCloud files not on the device yet are asked for, and show up
    /// at the next refresh. The folder is listed under one coordinated read, then each file is read under its own,
    /// one after the other (a coordinator is never used inside another one's block).
    nonisolated static func read(_ folder: URL) -> Result<ReadResult, Error> {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        let coordinator = NSFileCoordinator()
        var files: [URL] = [], downloading: [String] = []
        var failure: Error?
        var folderError: NSError?
        coordinator.coordinate(readingItemAt: folder, options: [], error: &folderError) { dir in
            do {
                for name in try fm.contentsOfDirectory(atPath: dir.path) {
                    if name.hasPrefix("."), name.hasSuffix(".icloud") {
                        // Placeholder ".Mac-Studio.json.icloud": download the real file.
                        let real = dir.appendingPathComponent(String(name.dropFirst().dropLast(".icloud".count)))
                        try? fm.startDownloadingUbiquitousItem(at: real)
                        if real.pathExtension == "json" { downloading.append("\(real.lastPathComponent) is still coming from iCloud.") }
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

        var result = ReadResult(problems: downloading)
        for url in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            try? fm.startDownloadingUbiquitousItem(at: url)
            var readError: NSError?
            coordinator.coordinate(readingItemAt: url, options: [], error: &readError) { file in
                let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                guard size <= DashboardSnapshot.maxFileSize, let data = try? Data(contentsOf: file) else {
                    result.problems.append(DashboardSnapshot.Problem.notOurs.message(file: url.lastPathComponent))
                    return
                }
                do throws(DashboardSnapshot.Problem) { result.snapshots.append(try DashboardSnapshot.read(data)) }
                catch { result.problems.append(error.message(file: url.lastPathComponent)) }
            }
            if let readError { result.problems.append("\(url.lastPathComponent) couldn't be read: \(readError.localizedDescription)") }
        }
        return .success(result)
    }

    // MARK: Merged figures (Shared/DashboardMerge.swift)

    var planSource: DashboardSnapshot? { snapshots.planSource }
    var session: DashboardSnapshot.Limit? { snapshots.session }
    var account: DashboardSnapshot.Account? { snapshots.account }
    var topPeriod: String { snapshots.topPeriod }
    var tokensPerDay: [DashboardSnapshot.DayTokens] { snapshots.tokensPerDay }

    /// The files as they count at `now` (a sleeping Mac's "today" may be over): what to add up.
    func current(at now: Date) -> [DashboardSnapshot] { snapshots.map { $0.current(at: now) } }
    func sessionEstimate(now: Date = Date()) -> DashboardSnapshot.SessionEstimate? { snapshots.sessionEstimate(now: now) }
}
