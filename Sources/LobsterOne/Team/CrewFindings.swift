import Foundation

/// One thing a reviewer raised, as a line in its findings log.
nonisolated struct CrewFinding: Identifiable, Equatable, Sendable {
    enum Status: String, Sendable {
        /// Raised, waiting for the owner.
        case open
        /// The owner agreed it was real.
        case kept
        /// The owner disagreed; the reviewer should not raise it again.
        case dismissed
        /// Was kept, and the reviewer found it gone from the code. The one word a reviewer changes.
        case fixed
    }

    var status: Status
    /// As the reviewer wrote it, normally `yyyy-MM-dd`.
    let date: String
    let project: String
    /// `file:line`.
    let place: String
    let summary: String

    /// The line without its status, so keeping or dismissing a finding does not change which one it is.
    var id: String { [date, project, place, summary].joined(separator: " | ") }
}

/// The ledger: `ledger.md` in a reviewer's notebook folder, one line per finding.
///
///     - [open] 2026-11-19 | Robocog---Mac | Sources/App.swift:42 | The token is written to the debug log.
///
/// The reviewer adds lines; only the owner, through the app, changes a status. The reviewer
/// reads the log before a review, so a dismissed finding is not raised again.
nonisolated enum CrewFindings {
    /// Not "findings": Claude Code refuses a subagent's write to a file whose name contains that
    /// word ("Subagents should return findings as text, not write report files").
    static let fileName = "ledger.md"

    /// Beside the member's MEMORY.md. Works from the charter's location, so it needs no home directory.
    static func url(for member: TeamMember) -> URL {
        member.charterURL.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("agent-memory").appendingPathComponent(member.name).appendingPathComponent(fileName)
    }

    static func read(for member: TeamMember) -> [CrewFinding] {
        guard let text = try? String(contentsOf: url(for: member), encoding: .utf8) else { return [] }
        return parse(text)
    }

    static func parse(_ text: String) -> [CrewFinding] {
        text.split(whereSeparator: \.isNewline).compactMap { parse(line: String($0)) }
    }

    private static func parse(line: String) -> CrewFinding? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("- ["), let close = trimmed.firstIndex(of: "]") else { return nil }
        let word = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 3)..<close].lowercased()
        guard let status = CrewFinding.Status(rawValue: word) else { return nil }
        let parts = trimmed[trimmed.index(after: close)...].components(separatedBy: " | ").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 4, !parts[3].isEmpty else { return nil }
        return CrewFinding(status: status, date: parts[0], project: parts[1], place: parts[2],
                           summary: parts[3...].joined(separator: " | "))
    }

    /// The log with one finding's status changed; every other line is left exactly as it was.
    static func setting(_ status: CrewFinding.Status, for id: String, in text: String) -> String {
        var changed = false
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { line -> String in
            guard !changed, let finding = parse(line: String(line)), finding.id == id,
                  let open = line.range(of: "["), let close = line.range(of: "]") else { return String(line) }
            changed = true
            return line[..<open.upperBound] + status.rawValue + line[close.lowerBound...]
        }
        return lines.joined(separator: "\n")
    }

    /// The finding's line was not in the ledger: it changed, or went, since it was read.
    struct NotFound: LocalizedError {
        var errorDescription: String? { "The finding is no longer in the ledger as it was read." }
    }

    /// Marks a finding kept or dismissed in the member's log. Throws `NotFound` when no line
    /// matched, so a ruling is never reported as written when it was not.
    static func mark(_ status: CrewFinding.Status, finding id: String, for member: TeamMember) throws {
        let url = url(for: member)
        let text = try String(contentsOf: url, encoding: .utf8)
        guard parse(text).contains(where: { $0.id == id }) else { throw NotFound() }
        try setting(status, for: id, in: text).write(to: url, atomically: true, encoding: .utf8)
    }

    /// What a reviewer's charter says about the log.
    static func instructions(logPath: String) -> String {
        """
        Your ledger is \(logPath). After every job, add one line per finding, newest at the bottom, in exactly this form:
        - [open] YYYY-MM-DD | project folder name | file:line | the finding in one sentence
        The third part is one path and one line number: never a range, never two paths. Give the path alone when no single line applies, and a single hyphen (-) when the finding is about something missing. Never put " | " inside the first three parts. Log only what you would have changed: no praise, no summary, nothing you merely could not check. Create the file if it is not there. Add lines with Edit and never rewrite the file. Never remove a line, and never change the word in brackets but in one case: the owner marks each finding [kept] or [dismissed], and when a [kept] finding is no longer in the code, you change that [kept] to [fixed] and nothing else on the line. Read the ledger before you start. Do not add a finding that is already there as [open] or [kept]; if it is still in the code, say that it is still there. Do not raise again, in report or ledger, what was dismissed.
        """
    }
}

extension CrewFindings {
    /// Added to a scheduled job's prompt when the ledger holds kept findings for that folder, so
    /// the reviewer closes what was fixed. Older charters forbid any change in the brackets; this
    /// names the one change allowed.
    static func recheckRule(project: String, count: Int) -> String {
        let these = count == 1 ? "1 finding" : "\(count) findings"
        return "Before you finish: your ledger has \(these) for \(project) that the owner marked [kept], meaning they agreed it should be fixed. "
            + "Look at each one in the code as it is now. If the problem is gone, change [kept] to [fixed] on that line with Edit and change nothing else on it. "
            + "This is the only change to a bracketed word you may make. If it is still there, leave the line alone and say in your report that it is still there."
    }

    /// The ids that went from kept to fixed between two reads of a ledger.
    static func fixed(before: [CrewFinding], after: [CrewFinding]) -> Set<String> {
        let kept = Set(before.filter { $0.status == .kept }.map(\.id))
        return Set(after.filter { $0.status == .fixed && kept.contains($0.id) }.map(\.id))
    }
}

/// Findings the person handed to Claude Code to fix, with when. Kept in the app's own folder,
/// out of the crew's reach: the reviewer says when it is fixed, not this list.
nonisolated struct CrewHandoffs: Sendable {
    let url: URL

    init(supportDirectory: URL = CrewInstaller().supportDirectory) {
        url = supportDirectory.appendingPathComponent("handoffs.json")
    }

    func load() -> [String: Date] {
        guard let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode([String: Date].self, from: data) else { return [:] }
        return saved
    }

    func record(_ id: String, at date: Date = Date()) {
        var saved = load()
        saved[id] = date
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(saved) { try? data.write(to: url, options: .atomic) }
    }
}

/// Which findings came from a run the app started from the calendar. Those are the ones the app
/// asks about: nobody watched the run. A finding raised in a Claude Code session was read there.
///
/// Kept in the app's own folder, out of the crew's reach, one list of finding ids per member.
nonisolated struct CrewScheduledFindings: Sendable {
    let url: URL

    init(supportDirectory: URL) {
        url = supportDirectory.appendingPathComponent("scheduled-findings.json")
    }

    private func load() -> [String: [String]] {
        guard let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode([String: [String]].self, from: data) else { return [:] }
        return saved
    }

    func ids(for agent: String) -> Set<String> { Set(load()[agent] ?? []) }

    /// Notes what a run added. Ids no longer in the ledger are forgotten.
    func record(_ added: Set<String>, for agent: String, ledger: [CrewFinding]) {
        guard !added.isEmpty else { return }
        var saved = load()
        let present = Set(ledger.map(\.id))
        saved[agent] = Array(Set(saved[agent] ?? []).union(added).intersection(present)).sorted()
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(saved) { try? data.write(to: url, options: .atomic) }
    }
}

/// What a finding's opening brackets say, as reviewers write them:
/// "(0.6.1 recheck of line 4, suspected) An assignment value…". Read only for display; the line
/// in the ledger is never changed.
nonisolated struct CrewFindingRemark: Equatable, Sendable {
    /// "suspected", "by reading", "untested": how sure the reviewer was.
    var labels: [String] = []
    /// The ledger line this finding takes another look at.
    var recheck: Int?
    /// The version or commit it was looked at again in.
    var at: String?
    /// The sentence without the brackets.
    var text: String

    var isSuspected: Bool { labels.contains("suspected") }

    init(_ summary: String) {
        text = summary
        guard summary.hasPrefix("("), let close = summary.firstIndex(of: ")") else { return }
        let inside = summary[summary.index(after: summary.startIndex)..<close]
        for part in inside.components(separatedBy: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where !part.isEmpty {
            if let range = part.range(of: " recheck of line "), let line = Int(part[range.upperBound...]) {
                recheck = line
                let version = part[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                if !version.isEmpty { at = version }
            } else if part.hasPrefix("recheck of line "), let line = Int(part.dropFirst("recheck of line ".count)) {
                recheck = line
            } else if Self.isVersion(part) {
                at = part
            } else {
                labels.append(part.lowercased())
            }
        }
        let rest = summary[summary.index(after: close)...].trimmingCharacters(in: .whitespaces)
        guard !rest.isEmpty else { return }
        text = rest.prefix(1).uppercased() + rest.dropFirst()
    }

    /// "0.6.1" or a short commit such as "72a3c04".
    private static func isVersion(_ word: String) -> Bool {
        let digitsAndDots = !word.isEmpty && word.allSatisfy { $0.isNumber || $0 == "." } && word.contains(".")
        let commit = (7...12).contains(word.count) && word.allSatisfy(\.isHexDigit) && word.contains(where: \.isNumber)
        return digitsAndDots || commit
    }
}

/// Risks the owner accepted: findings dismissed with a reason, kept in the reviewer's notebook
/// folder as one more note, so the reviewer reads them before raising anything again. The
/// charter already tells it to: "record risks the owner has accepted (with the date and their reason)".
nonisolated enum CrewRisks {
    static let fileName = "accepted-risks.md"
    static let indexLine = "- [Accepted risks](\(fileName)) \u{2014} findings the owner dismissed, with the date and their reason; check before raising one again"
    /// Long enough for a sentence or two; the note is read on every run.
    static let reasonLimit = 300

    private static let header = """
    ---
    name: accepted-risks
    description: Findings the owner dismissed, with the date and their reason. Do not raise these again. Only the owner's reason is the owner's words; the rest is what the reviewer wrote.
    metadata:
      type: feedback
    ---

    """

    /// The reason on one line, trimmed to the limit; nil when nothing was said.
    static func cleaned(_ reason: String) -> String? {
        let words = reason.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        guard !words.isEmpty else { return nil }
        return words.count > reasonLimit ? String(words.prefix(reasonLimit - 1)) + "\u{2026}" : words
    }

    /// The reviewer's own words are quoted and capped, so they never read as the owner's ruling.
    static let summaryLimit = 400

    static func line(_ finding: CrewFinding, reason: String, on day: String) -> String {
        "- \(day) | \(finding.project) | \(finding.place) | Reviewer wrote: \"\(quoted(finding))\" | Owner\u{2019}s reason: \(reason)"
    }

    private static func quoted(_ finding: CrewFinding) -> String {
        let summary = finding.summary
        return summary.count > summaryLimit ? String(summary.prefix(summaryLimit - 1)) + "\u{2026}" : summary
    }

    /// The note without the risks recorded for this finding: it was reopened, so it may be raised again.
    static func removing(_ finding: CrewFinding, from note: String) -> String {
        let marker = " | \(finding.place) | Reviewer wrote: \"\(quoted(finding))\" | "
        return note.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .filter { !($0.hasPrefix("- ") && $0.contains(marker) && $0.contains(" | \(finding.project)\(marker)")) }
            .joined(separator: "\n")
    }

    /// Takes a reopened finding back out of the accepted risks, if it is there.
    static func forget(_ finding: CrewFinding, in folder: URL) throws {
        let url = folder.appendingPathComponent(fileName)
        guard let note = try? String(contentsOf: url, encoding: .utf8) else { return }
        let updated = removing(finding, from: note)
        if updated != note { try updated.write(to: url, atomically: true, encoding: .utf8) }
    }

    /// The note with one more risk, and the index with a line pointing at the note if it has none.
    static func adding(_ line: String, note: String?, index: String?) -> (note: String, index: String) {
        var note = note ?? header + "\n"
        if !note.isEmpty, !note.hasSuffix("\n") { note += "\n" }
        note += line + "\n"
        var index = index ?? ""
        if !index.contains("](\(fileName))") {
            // At the top, under any title: Claude Code loads only the start of a long index.
            var lines = index.isEmpty ? [] : index.components(separatedBy: "\n")
            let at = lines.first?.hasPrefix("# ") == true ? 1 : 0
            lines.insert(indexLine, at: at)
            index = lines.joined(separator: "\n")
            if !index.hasSuffix("\n") { index += "\n" }
        }
        return (note, index)
    }

    /// Writes the risk beside the ledger, in `folder`. Does nothing when no reason was given.
    static func record(_ finding: CrewFinding, reason: String, in folder: URL, now: Date = Date()) throws {
        guard let reason = cleaned(reason) else { return }
        let noteURL = folder.appendingPathComponent(fileName)
        let indexURL = folder.appendingPathComponent("MEMORY.md")
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: now)
        let day = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        let result = adding(line(finding, reason: reason, on: day),
                            note: try? String(contentsOf: noteURL, encoding: .utf8),
                            index: try? String(contentsOf: indexURL, encoding: .utf8))
        try result.note.write(to: noteURL, atomically: true, encoding: .utf8)
        try result.index.write(to: indexURL, atomically: true, encoding: .utf8)
    }
}
