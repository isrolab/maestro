import Foundation

/// Writes this Mac's usage bar figures to iCloud Drive › Maestro › <computer>.json every minute, for the
/// iPhone and iPad app. Off with Settings › iPhone & iPad. Only figures and names (no code or prompts).
@MainActor
final class DashboardExport {
    static let shared = DashboardExport()
    static let defaultsKey = "shareWithDevices"

    static var enabled: Bool {
        UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true
    }

    /// iCloud Drive's folder on this Mac (exists when iCloud Drive is on).
    static let iCloudDrive = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    static var folder: URL { iCloudDrive.appendingPathComponent(DashboardSnapshot.folderName, isDirectory: true) }
    /// This Mac's name (MAESTRO_COMPUTER_NAME overrides it, for the documentation demo).
    static let computerName = ProcessInfo.processInfo.environment["MAESTRO_COMPUTER_NAME"] ?? Host.current().localizedName ?? "Mac"
    static var file: URL { folder.appendingPathComponent(DashboardSnapshot.fileName(for: computerName)) }

    static var iCloudDriveAvailable: Bool { FileManager.default.fileExists(atPath: iCloudDrive.path) }

    private(set) var lastWrite: Date?
    private(set) var lastError: String?
    private var timer: Timer?

    func start() {
        timer?.invalidate()
        // First write once the transcripts have been scanned.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { DashboardExport.shared.write() }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            MainActor.assumeIsolated { DashboardExport.shared.write() }
        }
    }

    func write() {
        guard Self.enabled, Self.iCloudDriveAvailable else { return }
        let snapshot = Self.make(AppModel.shared)
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try DashboardSnapshot.encoder.encode(snapshot).write(to: Self.file, options: .atomic)
            lastWrite = Date()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Removes this Mac's file (when sharing is turned off).
    func removeFile() {
        try? FileManager.default.removeItem(at: Self.file)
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
        if let week = plan.week, !week.hasReset,
           let f = plan.history.forecast(for: week, now: now, tokens: { usage.tokens(from: $0, to: $1) }) {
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
        s.topModels = st.byModel.prefix(5).map { .init(name: $0.name, tokens: $0.value) }
        s.topProjects = st.byProject.prefix(5).map { .init(name: $0.name, tokens: $0.value) }
        var perDay: [Date: Int] = [:]
        for p in st.daily { perDay[p.day, default: 0] += p.tokens }
        s.tokensPerDay = perDay.sorted { $0.key < $1.key }.map { .init(day: $0.key, tokens: $0.value) }
        let sys = model.system
        s.system = .init(cpu: sys.cpuFraction, load1: sys.load1, cores: sys.cores, memory: sys.memoryFraction,
                         usedMemory: sys.usedMemory, physicalMemory: sys.physicalMemory)
        s.instances = model.instances.filter { $0.status != .exited }.map {
            .init(name: $0.name, status: $0.status.label, project: ($0.cwd as NSString).lastPathComponent,
                  since: $0.statusSince, tokens: usage.totals(sessions: $0.sessionIDs).tokens)
        }
        return s
    }
}
