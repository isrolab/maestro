import Foundation

/// What a Mac running Maestro shares with the iPhone and iPad app: the usage bar's figures, written every
/// minute to iCloud Drive › Maestro › <computer>-<id>.json. Compiled into both apps (Mac writes, iOS reads).
/// Only figures and names: no code, prompts or conversations.
struct DashboardSnapshot: Codable, Equatable {
    /// Goes up only when an earlier app would misread the file; a new optional field doesn't need it.
    static let currentVersion = 1
    static let folderName = "Maestro"

    var version = DashboardSnapshot.currentVersion
    var generatedAt: Date
    var computer: String
    /// Which Mac it is, whatever its name (nil in files of versions before 2026-12-31).
    var computerID: String?

    /// The Mac's time zone: its days start at its own midnight (nil in files of versions before 2026-12-31).
    var timeZone: String?

    /// Tells the Macs apart in a list.
    var key: String { computerID ?? computer }

    var account: Account?
    /// Plan usage reported by Claude Code (the same for every computer of the account).
    var planUpdatedAt: Date?
    var week: Limit?
    var session: Limit?
    /// The current 5-hour window estimated from this Mac's activity, when the plan reports no session limit.
    var sessionEstimate: SessionEstimate?
    var forecast: Forecast?
    var weekDays: [DayShare] = []

    var workedToday: Double = 0
    var waitedToday: Double = 0
    var today: Tokens
    var last5h: Tokens
    var last7d: Tokens
    var last30d: Tokens
    var outputToday = 0
    var cacheHitToday: Double = 0
    var sessions = 0
    var activeSessions24h = 0
    var compactions7d = 0
    var errors7d = 0
    var errorsToday = 0
    /// Period of `topModels` and `topProjects`: "last 7 days" (older versions: "this week" or "7 days"; nil: 30 days).
    var topPeriod: String?
    var topModels: [Named] = []
    var topProjects: [Named] = []
    var tokensPerDay: [DayTokens] = []
    var system: System?
    var instances: [Instance] = []

    struct Account: Codable, Equatable {
        var plan: String
        var name: String
        var email: String
        var signedIn: Bool
    }

    struct Limit: Codable, Equatable {
        var usedPercent: Double
        var resetsAt: Date
        var length: TimeInterval
        var start: Date { resetsAt.addingTimeInterval(-length) }
        func elapsedFraction(at now: Date = Date()) -> Double { min(1, max(0, now.timeIntervalSince(start) / length)) }
        func hasReset(at now: Date = Date()) -> Bool { now >= resetsAt }
    }

    struct SessionEstimate: Codable, Equatable {
        var start: Date
        var end: Date
        var tokens: Int
        var calls: Int
    }

    struct Forecast: Codable, Equatable {
        var ratePerHour: Double
        var projectedAtReset: Double
        var runsOutAt: Date?
    }

    struct DayShare: Codable, Equatable {
        var day: Date
        var percent: Double?
        var estimated: Bool
    }

    struct Tokens: Codable, Equatable {
        var tokens: Int
        var calls: Int
        static let zero = Tokens(tokens: 0, calls: 0)
    }

    struct Named: Codable, Equatable {
        var name: String
        var tokens: Double
    }

    struct DayTokens: Codable, Equatable {
        var day: Date
        var tokens: Int
    }

    struct System: Codable, Equatable {
        var cpu: Double
        var load1: Double
        var cores: Int
        var memory: Double
        var usedMemory: UInt64
        var physicalMemory: UInt64
        /// Startup disk used, 0…1, and its size (nil in files of older versions).
        var disk: Double?
        var diskTotal: UInt64?
    }

    struct Instance: Codable, Equatable {
        var name: String
        /// As the Mac shows it ("Working", "Waiting for you"…); kept for iOS versions before `statusKey`.
        var status: String
        var project: String
        var since: Date
        var tokens: Int
        /// Stable status: starting, working, waiting, idle, shell (nil in files of older Macs).
        var statusKey: String? = nil

        /// `statusKey`, or for an older Mac's file, worked out from the label.
        var kind: String {
            if let statusKey { return statusKey }
            switch status {
            case "Working": return "working"
            case "Waiting for you": return "waiting"
            case "Starting": return "starting"
            case "Idle": return "idle"
            default: return status.lowercased()
            }
        }
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// Why a file in the folder isn't shown.
    enum Problem: Error, Equatable {
        /// Written by a later version of Maestro whose files this app doesn't know.
        case newer
        case notOurs

        func message(file: String) -> String {
            switch self {
            case .newer: "\(file) comes from a newer version of Maestro: update this app."
            case .notOurs: "\(file) isn't a Maestro file, or is damaged."
            }
        }
    }

    /// Reads one file. The version first: a later one may be unreadable here, or mean something else.
    static func read(_ data: Data) throws(Problem) -> DashboardSnapshot {
        struct Version: Decodable { var version: Int }
        // A Mac's file is a few KB.
        guard data.count <= maxFileSize, let v = try? decoder.decode(Version.self, from: data) else { throw .notOurs }
        if v.version > currentVersion { throw .newer }
        guard let s = try? decoder.decode(DashboardSnapshot.self, from: data) else { throw .notOurs }
        return s
    }
    static let maxFileSize = 1024 * 1024

    /// File name for a computer: its name with only safe characters, and the start of its id: two Macs can have one name.
    static func fileName(for computer: String, id: String? = nil) -> String {
        let safe = computer.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "-" }
        return String(safe).trimmingCharacters(in: CharacterSet(charactersIn: "-")) + (id.map { "-\($0.prefix(8))" } ?? "") + ".json"
    }
}
