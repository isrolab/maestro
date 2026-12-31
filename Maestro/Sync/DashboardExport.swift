import CryptoKit
import Foundation
import IOKit
import SystemConfiguration

/// Writes this Mac's usage bar figures to iCloud Drive › Maestro › <computer>-<id>.json every minute, for the
/// iPhone and iPad app. Off until turned on in Settings › iPhone & iPad (it holds your name and email); a Mac
/// that already wrote its file before this default existed keeps sharing. Only figures and names (no code or prompts):
/// see `sharedItems` for the exact list.
@MainActor @Observable
final class DashboardExport {
    static let shared = DashboardExport()
    static let defaultsKey = "shareWithDevices"

    static var enabled: Bool {
        UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? false
    }
    /// Every file name this Mac wrote (it changes when the Mac is renamed): all are removed when sharing stops.
    static let writtenKey = "shareWithDevicesFiles"

    /// iCloud Drive's folder on this Mac (exists when iCloud Drive is on).
    static let iCloudDrive = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    static var folder: URL { iCloudDrive.appendingPathComponent(DashboardSnapshot.folderName, isDirectory: true) }
    /// This Mac's name (MAESTRO_COMPUTER_NAME overrides it, to try things out).
    /// From the system configuration store (fast; `Host.current().localizedName` can block on the network).
    static let computerName: String = ProcessInfo.processInfo.environment["MAESTRO_COMPUTER_NAME"]
        ?? (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "Mac"
    /// Which Mac this is, whatever its name, also after the settings were copied to a new one: made from the hardware's
    /// id, which can't be read back from it.
    static let computerID: String = {
        let entry = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        defer { IOObjectRelease(entry) }
        let hardware = IORegistryEntryCreateCFProperty(entry, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String
        return id(hardware: hardware ?? computerName, override: ProcessInfo.processInfo.environment["MAESTRO_COMPUTER_NAME"])
    }()
    nonisolated static func id(hardware: String, override: String?) -> String {
        SHA256.hash(data: Data("maestro|\(hardware)|\(override ?? "")".utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
    static var fileName: String { DashboardSnapshot.fileName(for: computerName, id: computerID) }
    static var file: URL { folder.appendingPathComponent(fileName) }
    /// Its name before files had an id in it.
    private static var oldFileName: String { DashboardSnapshot.fileName(for: computerName) }

    static var iCloudDriveAvailable: Bool { FileManager.default.fileExists(atPath: iCloudDrive.path) }

    /// Last successful write, and the error of the last failed one (shown in Settings › iPhone & iPad).
    private(set) var lastWrite: Date?
    private(set) var lastError: String?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private weak var model: AppModel?

    /// What the file contains, as Settings describes it.
    static let sharedItems = [
        "Claude account: name, email, plan, signed in or not",
        "This Mac's name, and a code that tells it apart from your other Macs; its time zone",
        "Plan usage: session and week %, reset times, forecast, share per day",
        "Token totals (today, 5 h, 7 and 30 days, per day), output, cache hits, sessions, compactions, API errors",
        "Time Claude worked and waited today",
        "Top models and project folder names (folder name only) with their tokens over the last 7 days",
        "Running instances: name, status, project folder name, tokens",
        "CPU, memory and startup disk use",
    ]

    func start(model: AppModel) {
        self.model = model
        // Sharing used to be on by default: a Mac whose file is already there keeps it on.
        if UserDefaults.standard.object(forKey: Self.defaultsKey) == nil {
            UserDefaults.standard.set(FileManager.default.fileExists(atPath: Self.folder.appendingPathComponent(Self.oldFileName).path), forKey: Self.defaultsKey)
        }
        // A file of a version that didn't note its names yet.
        if Self.enabled, UserDefaults.standard.object(forKey: Self.writtenKey) == nil { Self.written = [Self.oldFileName] }
        timer?.invalidate()
        // First write once there is something to say.
        Task {
            for _ in 0..<60 where !Self.isReady(model) { try? await Task.sleep(for: .seconds(1)) }
            update()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
    }

    /// The transcripts have been read and the account is known: before, the file would say zero for everything.
    private static func isReady(_ model: AppModel) -> Bool {
        model.usage.lastScan != nil && (model.account.info != nil || model.account.error != nil)
    }

    /// Writes the file now, or removes it when sharing is off.
    func update() { sharing.settle() }

    @ObservationIgnored private lazy var sharing = SharingSwitch(
        isOn: { DashboardExport.enabled }, write: { [weak self] in await self?.write() }, remove: { [weak self] in await self?.removeFiles() })

    private static var written: [String] {
        get { UserDefaults.standard.stringArray(forKey: writtenKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: writtenKey) }
    }

    /// Encodes on the main thread, writes in the background (iCloud Drive may make the write wait).
    private func write() async {
        guard let model, Self.isReady(model) else { return }
        guard Self.iCloudDriveAvailable else { lastError = "iCloud Drive is off on this Mac."; return }
        let data: Data
        do { data = try DashboardSnapshot.encoder.encode(Self.make(Self.inputs(model))) }
        catch { lastError = error.localizedDescription; return }
        let folder = Self.folder, file = Self.file
        // Noted before writing: if the app quits halfway, turning sharing off still finds the file.
        if !Self.written.contains(file.lastPathComponent) { Self.written.append(file.lastPathComponent) }
        let error = await Task.detached(priority: .utility) { Self.coordinatedWrite(data, folder: folder, file: file) }.value
        lastError = error
        if let error { Log.files.error("Can't write the iPhone file: \(error, privacy: .public)") } else {
            lastWrite = Date()
            // The Mac was renamed, or the file had no id yet: the one before would count it twice.
            let before = Self.written.filter { $0 != file.lastPathComponent }
            if !before.isEmpty { Self.written = [file.lastPathComponent] + (await remove(before)).map(\.name) }
        }
    }

    /// Removes this Mac's files, under its current and earlier names. One that can't be removed stays noted, and is tried
    /// again every minute.
    private func removeFiles() async {
        let names = Self.written
        guard !names.isEmpty else { lastError = nil; return }
        lastWrite = nil
        guard Self.iCloudDriveAvailable else { lastError = "iCloud Drive is off on this Mac: the shared file is still in iCloud."; return }
        let failed = await remove(names)
        Self.written = failed.map(\.name)
        lastError = failed.first.map { "\($0.name) is still in iCloud Drive: \($0.error)" }
        if let lastError { Log.files.error("Can't remove the iPhone file: \(lastError, privacy: .public)") }
    }

    /// Returns the ones it couldn't remove.
    private func remove(_ names: [String]) async -> [(name: String, error: String)] {
        let folder = Self.folder
        return await Task.detached(priority: .utility) {
            names.compactMap { n in Self.coordinatedRemove(folder.appendingPathComponent(n)).map { (n, $0) } }
        }.value
    }

    /// Returns the error message; nil when the file is gone, or was already.
    nonisolated static func coordinatedRemove(_ file: URL) -> String? {
        var coordinatorError: NSError?
        var removeError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: file, options: .forDeleting, error: &coordinatorError) { url in
            do { try FileManager.default.removeItem(at: url) }
            catch CocoaError.fileNoSuchFile {}
            catch { removeError = error }
        }
        return (coordinatorError ?? removeError)?.localizedDescription
    }

    /// Writes through a file coordinator, as iCloud Drive expects (its daemon may be reading or uploading the file).
    /// Returns the error message, nil when written.
    nonisolated static func coordinatedWrite(_ data: Data, folder: URL, file: URL) -> String? {
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { return error.localizedDescription }
        var coordinatorError: NSError?
        var writeError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: file, options: .forReplacing,
                                                         error: &coordinatorError) { url in
            do { try data.writeAtomically(to: url) } catch { writeError = error }
        }
        return (coordinatorError ?? writeError)?.localizedDescription
    }

    /// Everything the file is made from, as plain values (so `make` is tested without the app).
    struct Inputs {
        struct Instance {
            var name: String
            var status: InstanceStatus
            /// Full path: only its folder name is exported.
            var cwd: String
            var since: Date
            var tokens: Int
        }
        var now: Date
        var computer: String
        var computerID: String?
        var timeZone: String? = TimeZone.current.identifier
        var account: DashboardSnapshot.Account?
        var planUpdatedAt: Date?
        var week: LimitWindow?
        var session: LimitWindow?
        var stats: UsageStats
        /// Tokens and calls since `stats.windowStart`.
        var sessionWindow: UsageTotals?
        var forecast: WeekForecast?
        var topShares: TopShares
        var system: DashboardSnapshot.System?
        var instances: [Instance]
    }

    static func inputs(_ model: AppModel, now: Date = Date()) -> Inputs {
        let usage = model.usage
        let st = usage.stats(project: nil)
        let account = model.account.info.map {
            DashboardSnapshot.Account(plan: model.account.planLabel, name: $0.name, email: $0.email, signedIn: $0.loggedIn)
        }
        let sys = model.system
        return Inputs(
            now: now, computer: computerName, computerID: computerID, account: account,
            planUpdatedAt: model.plan.updatedAt, week: model.plan.week, session: model.plan.session,
            stats: st, sessionWindow: st.windowStart.map { usage.totals(since: $0) },
            forecast: model.plan.weekForecast(usage: usage, now: now),
            // The same shares as the usage bar: the last 7 days.
            topShares: usage.topShares(since: now.addingTimeInterval(-7 * 86400)),
            system: .init(cpu: sys.cpuFraction, load1: sys.load1, cores: sys.cores, memory: sys.memoryFraction,
                          usedMemory: sys.usedMemory, physicalMemory: sys.physicalMemory,
                          disk: sys.diskTotal > 0 ? sys.diskFraction : nil, diskTotal: sys.diskTotal > 0 ? sys.diskTotal : nil),
            instances: model.instances.filter { $0.status != .exited }.map {
                .init(name: $0.name, status: $0.status, cwd: $0.cwd, since: $0.statusSince,
                      tokens: usage.totals(sessions: $0.sessionIDs).tokens)
            })
    }

    nonisolated static func make(_ i: Inputs) -> DashboardSnapshot {
        let st = i.stats
        func tok(_ t: UsageTotals) -> DashboardSnapshot.Tokens { .init(tokens: t.tokens, calls: t.messages) }
        func limit(_ w: LimitWindow?) -> DashboardSnapshot.Limit? {
            w.map { .init(usedPercent: $0.usedPercent, resetsAt: $0.resetsAt, length: $0.length) }
        }
        func folder(_ path: String) -> String { (path as NSString).lastPathComponent }

        var s = DashboardSnapshot(generatedAt: i.now, computer: i.computer,
                                  today: tok(st.today), last5h: tok(st.last5h), last7d: tok(st.last7d), last30d: tok(st.last30d))
        s.computerID = i.computerID
        s.timeZone = i.timeZone
        s.account = i.account
        s.planUpdatedAt = i.planUpdatedAt
        s.week = limit(i.week)
        s.session = limit(i.session)
        if let start = st.windowStart, let t = i.sessionWindow {
            s.sessionEstimate = .init(start: start, end: start.addingTimeInterval(5 * 3600), tokens: t.tokens, calls: t.messages)
        }
        if let f = i.forecast {
            s.forecast = .init(ratePerHour: f.ratePerHour, projectedAtReset: f.projectedAtReset, runsOutAt: f.runsOutAt)
            s.weekDays = f.days.map { .init(day: $0.day, percent: $0.percent, estimated: $0.estimated) }
        }
        s.workedToday = st.workedToday
        s.waitedToday = st.waitedToday
        s.outputToday = st.today.output
        s.cacheHitToday = st.today.cacheHitRate
        s.sessions = st.sessions.count
        s.activeSessions24h = st.sessions.filter { $0.last > i.now.addingTimeInterval(-86400) }.count
        s.compactions7d = st.compactions7d
        s.errors7d = st.errors7d
        s.errorsToday = st.errorsToday.count
        s.topPeriod = "last 7 days"
        s.topModels = i.topShares.models.prefix(5).map { .init(name: $0.name, tokens: $0.value) }
        s.topProjects = i.topShares.projects.prefix(5).map { .init(name: folder($0.name), tokens: $0.value) }
        var perDay: [Date: Int] = [:]
        for p in st.daily { perDay[p.day, default: 0] += p.tokens }
        s.tokensPerDay = perDay.sorted { $0.key < $1.key }.map { .init(day: $0.key, tokens: $0.value) }
        s.system = i.system
        s.instances = i.instances.map {
            .init(name: $0.name, status: $0.status.label, project: folder($0.cwd), since: $0.since, tokens: $0.tokens,
                  statusKey: $0.status.rawValue)
        }
        return s
    }
}
