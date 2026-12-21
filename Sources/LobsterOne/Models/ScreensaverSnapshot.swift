import Foundation

/// What the menu bar app hands to the screensaver: a small file the app rewrites after each
/// poll and the screensaver reads. The screensaver runs inside Apple's sandboxed host, has no
/// credentials and makes no network calls, so this file is its only source of data.
///
/// Foundation only, on purpose: `ScreenSaver/build.sh` compiles this same file into the
/// screensaver so both sides share one definition of the format.
struct ScreensaverSnapshot: Codable, Equatable {
    /// Bump when a change would mislead an older reader. Readers ignore files they don't know.
    static let currentVersion = 1

    var version: Int = ScreensaverSnapshot.currentVersion
    /// When the app last heard from the backend (or last failed to, if `isOffline`).
    var updatedAt: Date
    /// Same figure as the menu bar.
    var tokens: Int
    var percentUsed: Double
    /// False when `percentUsed` is the backend's estimate, shown with a "~" in the app.
    var isRealQuota: Bool
    var plan: String
    var isOffline: Bool
    /// Recent burn rate as of `updatedAt`. Only as fresh as the app's last poll.
    var tokensPerMinute: Double
    /// End of the current 5-hour window, when known.
    var resetsAt: Date?
    /// Oldest to newest, as the server ordered them. No cost figures: a screensaver is
    /// visible to anyone walking past.
    var sevenDay: [Day]
    /// Rain alone, or rain with the leaderboard. Nil in files from before there was a choice.
    var style: ScreensaverStyle?
    /// Today's first board, for screensavers from before `leaderboards`. Only while the
    /// leaderboard is on.
    var leaderboard: Leaderboard?
    /// Today's boards the screensaver cycles through: lines, PRs, active time. Only while the
    /// leaderboard is on.
    var leaderboards: [Leaderboard]?
    /// Whether the rain turns to snow. Nil means automatic.
    var snow: ScreensaverSnow?

    struct Day: Codable, Equatable {
        var date: String   // "yyyy-MM-dd"
        var tokens: Int
    }

    struct Leaderboard: Codable, Equatable {
        /// What is ranked, for the heading, e.g. "lines shipped".
        var metric: String
        /// The backend's name for it: "lines_net", "prs" or "active_seconds". Nil in files
        /// from before there were several boards, which only had lines.
        var key: String?
        var fetchedAt: Date
        var yourRank: Int?
        var yourValue: Double?
        var totalUsers: Int
        /// The top of the board, plus your row when you are further down.
        var entries: [Entry]

        struct Entry: Codable, Equatable {
            var rank: Int
            var name: String
            var value: Double
            var isYou: Bool
        }
    }

    // MARK: - File

    /// `~/Library/Application Support/LobsterOne/screensaver.json`. Takes the home directory
    /// explicitly because inside the screensaver host `NSHomeDirectory()` is a container.
    static func fileURL(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/LobsterOne/screensaver.json")
    }

    /// The user's real home directory, sandboxed or not.
    static var realHome: URL {
        if let dir = getpwuid(getuid())?.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(self)
    }

    /// Nil for anything unreadable or written by a newer format.
    static func decode(_ data: Data) -> ScreensaverSnapshot? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(ScreensaverSnapshot.self, from: data),
              snapshot.version == currentVersion else { return nil }
        return snapshot
    }
}

/// The screensaver is the token rain; the one choice is whether today's leaderboard stands on
/// it. Chosen in the app, carried to the saver in the snapshot.
enum ScreensaverStyle: String, Codable, CaseIterable {
    // Raw values are what the snapshot and the app's defaults store, so never rename them.
    // "den" and "dashboard" were designs until December 2026; they read as the rain.
    case matrix, leaderboard

    /// What a new user gets, and what a snapshot without a style means.
    static let standard: ScreensaverStyle = .matrix

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ScreensaverStyle(rawValue: raw) ?? .standard
    }

    var showsLeaderboard: Bool { self == .leaderboard }

    var title: String {
        switch self {
        case .matrix: "Token rain"
        case .leaderboard: "Rain and leaderboard"
        }
    }

    var summary: String {
        switch self {
        case .matrix: "Each response falls as a column of light; colour tells answers, tool calls and edits apart."
        case .leaderboard: "The rain, with today's board on a departure sign: lines, PRs and active time in turn."
        }
    }
}

/// Snow in place of the rain: on its own through the holidays, or always, or never.
enum ScreensaverSnow: String, Codable, CaseIterable {
    case auto, on, off

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ScreensaverSnow(rawValue: raw) ?? .auto
    }

    /// 1 December to 6 January, in the Mac's own calendar and time zone.
    static func isSeason(_ date: Date, calendar: Calendar = .current) -> Bool {
        let parts = calendar.dateComponents([.month, .day], from: date)
        return parts.month == 12 || (parts.month == 1 && (parts.day ?? 99) <= 6)
    }

    func isSnowing(at date: Date, calendar: Calendar = .current) -> Bool {
        switch self {
        case .on: true
        case .off: false
        case .auto: Self.isSeason(date, calendar: calendar)
        }
    }

    var title: String {
        switch self {
        case .auto: "Auto"
        case .on: "On"
        case .off: "Off"
        }
    }
}
