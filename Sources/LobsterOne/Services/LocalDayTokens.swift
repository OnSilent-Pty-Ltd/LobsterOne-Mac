import Foundation

/// Today's tokens counted from this Mac's own Claude Code and Codex logs, for the screensaver
/// when nobody is signed in. Nothing leaves the Mac. Signed in, the figure comes from the
/// account instead, which also knows about other machines and other tools.
@MainActor
final class LocalDayTokens {
    /// A full count, so a new day starts at nothing and anything missed is picked up. Well
    /// inside `SaverStage.staleAfter`.
    private static let recountEvery: TimeInterval = 10 * 60

    private let home: URL
    private let onChange: (Int) -> Void
    private var timer: Timer?
    private var counting: Task<Void, Never>?
    private var total: Int?

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser, onChange: @escaping (Int) -> Void) {
        self.home = home
        self.onChange = onChange
    }

    func start() {
        guard timer == nil else { return }
        recount()
        let timer = Timer(timeInterval: Self.recountEvery, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.recount() }
        }
        timer.tolerance = 30
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        counting?.cancel()
        counting = nil
        total = nil
    }

    /// A response just landed: the figure moves with it rather than at the next count.
    func add(_ tokens: Int) {
        guard timer != nil, let total else { return }
        self.total = total + tokens
        onChange(total + tokens)
    }

    private func recount() {
        guard counting == nil else { return }
        let home = home
        counting = Task { [weak self] in
            let counted = await Task.detached(priority: .utility) { Self.count(home: home) }.value
            guard let self, !Task.isCancelled else { return }
            self.counting = nil
            self.total = counted
            self.onChange(counted)
        }
    }

    /// Input plus output since midnight, as `ActivityEvent` counts them. A response is written
    /// as several lines, and again when a session is resumed or forked, so each counts once.
    nonisolated static func count(home: URL, now: Date = Date(), calendar: Calendar = .current) -> Int {
        let midnight = calendar.startOfDay(for: now)
        // Both tools stamp lines in UTC ("2026-12-22T04:31:15.123Z"), which sorts as text.
        let sinceStamp = String(ISO8601DateFormatter().string(from: midnight).dropLast())
        var responses: [String: Int] = [:]

        for folder in [".claude/projects", ".codex/sessions"] {
            guard let walker = FileManager.default.enumerator(
                at: home.appendingPathComponent(folder), includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            for case let url as URL in walker where url.pathExtension == "jsonl" {
                // A log last written yesterday has nothing from today.
                guard let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                      modified >= midnight,
                      let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { continue }
                for line in usageLines(in: data) {
                    autoreleasepool {
                        var seen = RecentSet(capacity: 1)
                        guard let event = ActivityEvent.parse(line: line, seenClaudeMessages: &seen),
                              let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                              let stamp = object["timestamp"] as? String,
                              stamp >= sinceStamp else { return }
                        let id = (object["message"] as? [String: Any])?["id"] as? String ?? "\(stamp) \(event.tokens)"
                        responses[id] = max(responses[id] ?? 0, event.tokens)
                    }
                }
            }
        }
        return responses.values.reduce(0, +)
    }

    /// The lines that mention usage. A busy day's logs run to hundreds of megabytes, nearly all
    /// of it prompts and tool output, so this skips through the raw bytes to the few that count.
    private nonisolated static func usageLines(in data: Data) -> [Data] {
        data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return [] }
            let newline = Int32(UInt8(ascii: "\n"))
            var lines: [Data] = []
            var start = 0
            while start < bytes.count {
                let rest = bytes.count - start
                let length = memchr(base + start, newline, rest).map { UnsafeRawPointer($0) - (base + start) } ?? rest
                if memmem(base + start, length, "usage", 5) != nil {
                    lines.append(Data(bytes: base + start, count: length))
                }
                start += length + 1
            }
            return lines
        }
    }
}
