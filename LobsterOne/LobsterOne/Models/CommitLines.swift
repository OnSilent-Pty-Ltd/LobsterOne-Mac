import Foundation

/// Lines one commit adds and removes.
nonisolated struct LineCount: Codable, Equatable, Sendable {
    var added = 0
    var removed = 0
}

/// A commit in a repository, as `git log` lists it.
nonisolated struct ListedCommit: Equatable, Sendable {
    let hash: String
    let date: Date

    /// Every commit git can still reach, by branch, tag or reflog, oldest first. Merges are left
    /// out: their lines are in the commits they join.
    static func arguments(since: Date) -> [String] {
        ["log", "--all", "--reflog", "--no-merges", "--topo-order", "--reverse", "--no-show-signature", "--no-color",
         "--since=\(Int(since.timeIntervalSince1970))", "--format=%H %ct %ce"]
    }

    /// Without the commits GitHub makes when it merges a pull request: they repeat ones made here.
    static func parse(_ output: String) -> [ListedCommit] {
        output.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: " ", maxSplits: 2)
            guard fields.count == 3, fields[2] != "noreply@github.com", let seconds = TimeInterval(fields[1]) else { return nil }
            return ListedCommit(hash: String(fields[0]), date: Date(timeIntervalSince1970: seconds))
        }
    }
}

/// Reads git's reflog, the record a checkout keeps of where its HEAD has been.
nonisolated enum ReflogParser {
    /// The commits `git commit` made in this checkout, as opposed to ones that were pulled or merged.
    /// A line is `<old> <new> <name> <email> <seconds> <zone>\t<action>: <subject>`.
    static func commits(in text: String) -> Set<String> {
        Set(text.split(separator: "\n").compactMap { line in
            guard let tab = line.firstIndex(of: "\t"), line[line.index(after: tab)...].hasPrefix("commit") else { return nil }
            let fields = line[..<tab].split(separator: " ", maxSplits: 2)
            return fields.count == 3 ? String(fields[1]) : nil
        })
    }
}

/// What `git show` says about one commit.
nonisolated struct CommitChange: Equatable, Sendable {
    /// Who wrote it and when. An amended or rebased commit keeps both, so it is known as the same work.
    let author: String
    let parents: [String]
    let byClaude: Bool
    let lines: LineCount
}

nonisolated enum CommitChangeParser {
    /// `-M` counts a moved file's changes, not the whole file. The program switches keep git from
    /// running anything the repository names.
    static func arguments(hash: String) -> [String] {
        ["show", "--no-ext-diff", "--no-textconv", "--no-show-signature", "--no-color", "-M", "-z", "--raw", "--numstat",
         "--abbrev=64", "--format=%at%x02%ae%x02%P%x02%B%x02", hash]
    }

    static func parse(_ output: String) -> CommitChange? {
        let parts = output.split(separator: "\u{02}", maxSplits: 4, omittingEmptySubsequences: false)
        guard parts.count == 5 else { return nil }
        return CommitChange(author: "\(parts[0]) \(parts[1])", parents: parts[2].split(separator: " ").map(String.init),
                            byClaude: isByClaude(parts[3]), lines: lines(parts[4]))
    }

    /// Claude Code signs the commits it writes with a co-author line.
    static func isByClaude(_ message: some StringProtocol) -> Bool {
        message.split(whereSeparator: \.isNewline).contains { line in
            let line = line.trimmingCharacters(in: .whitespaces).lowercased()
            return line.hasPrefix("co-authored-by:") && (line.contains("claude") || line.contains("noreply@anthropic.com"))
        }
    }

    /// The `-z` lists: first `:<modes> <old> <new> <status>`, path (two for a move), then
    /// `added\tremoved\tpath` (for a move an empty path, then both).
    private static func lines(_ text: Substring) -> LineCount {
        let fields = text.split(separator: "\0", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .newlines) }
        var contents: [String: String] = [:]
        var seen: Set<String> = []
        var total = LineCount()
        var i = 0
        while i < fields.count {
            let field = fields[i]
            if field.hasPrefix(":") {
                let columns = field.split(separator: " ")
                guard columns.count == 5 else { i += 1; continue }
                let moved = columns[4].hasPrefix("R") || columns[4].hasPrefix("C")
                let path = i + (moved ? 2 : 1)
                if path < fields.count { contents[fields[path]] = "\(columns[2]) \(columns[3])" }
                i = path + 1
                continue
            }
            let columns = field.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard columns.count == 3 else { i += 1; continue }
            let moved = columns[2].isEmpty
            let path = moved ? (i + 2 < fields.count ? fields[i + 2] : "") : String(columns[2])
            i += moved ? 3 : 1
            // "-" for a binary file.
            guard let added = Int(columns[0]), let removed = Int(columns[1]), CountedFiles.counts(path, added: added) else { continue }
            // The same change to two copies of a file is one change.
            if let content = contents[path], !seen.insert(content).inserted { continue }
            total.added += added
            total.removed += removed
        }
        return total
    }
}

/// Which files are someone's work: not lockfiles, build output or data.
nonisolated enum CountedFiles {
    private static let locks: Set<String> = [
        "package-lock.json", "npm-shrinkwrap.json", "yarn.lock", "pnpm-lock.yaml", "bun.lock", "bun.lockb", "package.resolved",
        "podfile.lock", "cartfile.resolved", "cargo.lock", "poetry.lock", "uv.lock", "pipfile.lock", "gemfile.lock",
        "composer.lock", "go.sum", "flake.lock", "deno.lock",
    ]
    private static let folders: Set<String> = [
        "node_modules", "dist", "build", "vendor", "pods", ".next", "deriveddata", "generated", "__generated__", "__snapshots__",
    ]
    /// Matched anywhere after the first dot of the name, so `family.gedcom.txt` and `app.min.js` are caught.
    private static let extensions: Set<String> = [
        "min", "map", "snap", "svg", "pbxproj", "csv", "tsv", "jsonl", "ndjson", "geojson", "ged", "gedcom", "log",
    ]
    /// A JSON file that grows by more than this in one commit is data, not configuration.
    static let jsonLimit = 1000

    static func counts(_ path: String, added: Int) -> Bool {
        let parts = path.lowercased().split(separator: "/")
        guard let name = parts.last else { return false }
        if locks.contains(String(name)) || parts.dropLast().contains(where: { folders.contains(String($0)) }) { return false }
        let suffixes = name.split(separator: ".").dropFirst()
        if suffixes.contains(where: { extensions.contains(String($0)) }) { return false }
        return !(suffixes.last == "json" && added > jsonLimit)
    }
}

/// One commit's new lines, to send.
nonisolated struct CommitLinesDelta: Equatable, Sendable {
    let date: Date
    let lines: LineCount
}

nonisolated enum CommitLinesPayload {
    /// The backend stores this under Claude Code's own line count and sets Claude Code's figure from
    /// the same key aside. Only the time and the two numbers go.
    static let metric = "claude_code.commit_lines.count"

    static func build(_ deltas: [CommitLinesDelta]) -> [String: Any] {
        let points = deltas.flatMap { delta in
            [("added", delta.lines.added), ("removed", delta.lines.removed)].filter { $0.1 > 0 }.map { type, count -> [String: Any] in
                ["attributes": [["key": "type", "value": ["stringValue": type]]],
                 "timeUnixNano": String(Int64(delta.date.timeIntervalSince1970) * 1_000_000_000),
                 "asInt": String(count)]
            }
        }
        let sum: [String: Any] = ["aggregationTemporality": 1, "isMonotonic": true, "dataPoints": points]
        return ["resourceMetrics": [[
            "resource": ["attributes": [["key": "service.name", "value": ["stringValue": "claude-code"]]]],
            "scopeMetrics": [["scope": ["name": "lobsterone.mac"], "metrics": [["name": metric, "sum": sum]]]],
        ]]]
    }
}
