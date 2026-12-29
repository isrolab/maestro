import Foundation

/// Writes this Mac's usage bar figures to iCloud Drive › Maestro › <computer>.json every minute, for the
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
    /// This Mac's name (MAESTRO_COMPUTER_NAME overrides it, for the documentation demo).
    static let computerName = ProcessInfo.processInfo.environment["MAESTRO_COMPUTER_NAME"] ?? Host.current().localizedName ?? "Mac"
    static var file: URL { folder.appendingPathComponent(DashboardSnapshot.fileName(for: computerName)) }

    static var iCloudDriveAvailable: Bool { FileManager.default.fileExists(atPath: iCloudDrive.path) }

    /// Last successful write, and the error of the last failed one (shown in Settings › iPhone & iPad).
    private(set) var lastWrite: Date?
    private(set) var lastError: String?
    @ObservationIgnored private var timer: Timer?

    /// What the file contains, as Settings describes it.
    static let sharedItems = [
        "Claude account: name, email, plan, signed in or not",
        "This Mac's name",
        "Plan usage: session and week %, reset times, forecast, share per day",
        "Token totals (today, 5 h, 7 and 30 days, per day), output, cache hits, sessions, compactions, API errors",
        "Time Claude worked and waited today",
        "Top models and project folder names (folder name only) with their tokens over the last 7 days",
        "Running instances: name, status, project folder name, tokens",
        "CPU, memory and startup disk use",
    ]

    func start() {
        // Sharing used to be on by default: a Mac whose file is already there keeps it on.
        if UserDefaults.standard.object(forKey: Self.defaultsKey) == nil {
            UserDefaults.standard.set(FileManager.default.fileExists(atPath: Self.file.path), forKey: Self.defaultsKey)
        }
        timer?.invalidate()
        // First write once the transcripts have been scanned.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { DashboardExport.shared.write() }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            MainActor.assumeIsolated { DashboardExport.shared.write() }
        }
    }

    func write() {
        guard Self.enabled else { return }
        guard Self.iCloudDriveAvailable else { lastError = "iCloud Drive is off on this Mac."; return }
        let snapshot = Self.make(AppModel.shared)
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try DashboardSnapshot.encoder.encode(snapshot).write(to: Self.file, options: .atomic)
            var written = UserDefaults.standard.stringArray(forKey: Self.writtenKey) ?? []
            if !written.contains(Self.file.lastPathComponent) {
                written.append(Self.file.lastPathComponent)
                UserDefaults.standard.set(written, forKey: Self.writtenKey)
            }
            lastWrite = Date()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Removes this Mac's files, under its current and earlier names (when sharing is turned off).
    func removeFile() {
        let names = Set((UserDefaults.standard.stringArray(forKey: Self.writtenKey) ?? []) + [Self.file.lastPathComponent])
        for n in names { try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(n)) }
        UserDefaults.standard.removeObject(forKey: Self.writtenKey)
    }

    static func make(_ model: AppModel, now: Date = Date()) -> DashboardSnapshot {
        let usage = model.usage
        let st = usage.stats(project: nil)
        let plan = model.plan
        func tok(_ t: UsageTotals) -> DashboardSnapshot.Tokens { .init(tokens: t.tokens, calls: t.messages) }
        func limit(_ w: LimitWindow?) -> DashboardSnapshot.Limit? {
            w.map { .init(usedPercent: $0.usedPercent, resetsAt: $0.resetsAt, length: $0.length) }
        }

        var s = DashboardSnapshot(generatedAt: now, computer: computerName,
                                  today: tok(st.today), last5h: tok(st.last5h), last7d: tok(st.last7d), last30d: tok(st.last30d))
        if let i = model.account.info {
            s.account = .init(plan: model.account.planLabel, name: i.name, email: i.email, signedIn: i.loggedIn)
        }
        s.planUpdatedAt = plan.updatedAt
        s.week = limit(plan.week)
        s.session = limit(plan.session)
        if let start = st.windowStart {
            let t = usage.totals(since: start)
            s.sessionEstimate = .init(start: start, end: start.addingTimeInterval(5 * 3600), tokens: t.tokens, calls: t.messages)
        }
        if let f = plan.weekForecast(usage: usage, now: now) {
            s.forecast = .init(ratePerHour: f.ratePerHour, projectedAtReset: f.projectedAtReset, runsOutAt: f.runsOutAt)
            s.weekDays = f.days.map { .init(day: $0.day, percent: $0.percent, estimated: $0.estimated) }
        }
        s.workedToday = st.workedToday
        s.waitedToday = st.waitedToday
        s.outputToday = st.today.output
        s.cacheHitToday = st.today.cacheHitRate
        s.sessions = st.sessions.count
        s.activeSessions24h = st.sessions.filter { $0.last > now.addingTimeInterval(-86400) }.count
        s.compactions7d = st.compactions7d
        s.errors7d = st.errors7d
        s.errorsToday = st.errorsToday.count
        // The same shares as the usage bar: the last 7 days.
        let shares = usage.topShares(since: now.addingTimeInterval(-7 * 86400))
        s.topPeriod = "last 7 days"
        s.topModels = shares.models.prefix(5).map { .init(name: $0.name, tokens: $0.value) }
        s.topProjects = shares.projects.prefix(5).map { .init(name: $0.name, tokens: $0.value) }
        var perDay: [Date: Int] = [:]
        for p in st.daily { perDay[p.day, default: 0] += p.tokens }
        s.tokensPerDay = perDay.sorted { $0.key < $1.key }.map { .init(day: $0.key, tokens: $0.value) }
        let sys = model.system
        s.system = .init(cpu: sys.cpuFraction, load1: sys.load1, cores: sys.cores, memory: sys.memoryFraction,
                         usedMemory: sys.usedMemory, physicalMemory: sys.physicalMemory,
                         disk: sys.diskTotal > 0 ? sys.diskFraction : nil, diskTotal: sys.diskTotal > 0 ? sys.diskTotal : nil)
        s.instances = model.instances.filter { $0.status != .exited }.map {
            .init(name: $0.name, status: $0.status.label, project: ($0.cwd as NSString).lastPathComponent,
                  since: $0.statusSince, tokens: usage.totals(sessions: $0.sessionIDs).tokens)
        }
        return s
    }
}
