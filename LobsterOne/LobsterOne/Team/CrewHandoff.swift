import AppKit
import Foundation

/// Where the person said a project is, by the name reviewers give it, for projects that are not
/// beside any job's folder. Kept in the app's own folder.
nonisolated struct CrewProjectPlaces: Sendable {
    let url: URL

    init(supportDirectory: URL = CrewInstaller().supportDirectory) {
        url = supportDirectory.appendingPathComponent("project-places.json")
    }

    func load() -> [String: String] {
        guard let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return saved
    }

    func remember(_ project: String, at folder: URL) {
        var saved = load()
        saved[project] = folder.path
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(saved) { try? data.write(to: url, options: .atomic) }
    }
}

/// Hands a finding the person ruled real to Claude Code: a session in the project's folder with
/// the finding as its first message, under the person's own permissions. The crew stays read-only;
/// fixing is done where the person can watch it.
nonisolated enum CrewHandoff {
    /// What Claude Code is asked. The reviewer's sentence is quoted as theirs, and the session is
    /// told to check it before it changes anything: a reviewer can be wrong.
    static func brief(_ finding: CrewFinding, reviewer: String) -> String {
        let place = finding.place == "-" ? "nothing in particular (it is about something missing)" : finding.place
        return """
        \(reviewer), a code reviewer, raised this in \(finding.project) on \(finding.date), and I agreed it should be fixed:

        "\(CrewFindingRemark(finding.summary).text)"

        Where: \(place)

        First check that it is still true in the code as it is now. If it is, fix it with the smallest change that does it, \
        add or update a test if the project has them, and tell me what you changed. If it is not true any more, tell me and change nothing. \
        \(reviewer) will look again on the next review and mark it fixed.
        """
    }

    /// The project's folder on this Mac, found the way a finding's file is: among the crew's job
    /// folders and their neighbours. Nil when it is not there.
    static func projectFolder(_ finding: CrewFinding, near folders: [String], remembered: [String: String] = [:],
                              fileManager: FileManager = .default) -> URL? {
        let project = finding.project
        guard !project.isEmpty, !project.contains("/"), project != ".", project != ".." else { return nil }
        if let path = remembered[project] {
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue { return URL(fileURLWithPath: path) }
        }
        for folder in folders {
            let base = URL(fileURLWithPath: folder)
            let candidate = base.lastPathComponent == project ? base : base.deletingLastPathComponent().appendingPathComponent(project)
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: candidate.path, isDirectory: &isDirectory), isDirectory.boolValue { return candidate }
        }
        return nil
    }

    /// A word for the shell, in single quotes, so no path or text is ever read as a command.
    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The script Terminal runs: go to the folder, read the brief from its file, start Claude Code
    /// with it. The brief never passes through the shell as code; the script and brief remove themselves.
    static func script(folder: URL, brief: URL, claude: String) -> String {
        """
        #!/bin/zsh
        cd -- \(quoted(folder.path)) || exit 1
        brief="$(cat -- \(quoted(brief.path)))"
        rm -f -- \(quoted(brief.path)) "$0"
        clear
        exec \(quoted(claude)) "$brief"
        """
    }

    enum Problem: LocalizedError {
        case noClaude, noFolder(String), couldNotOpen

        var errorDescription: String? {
            switch self {
            case .noClaude: "Claude Code wasn\u{2019}t found on this Mac."
            case .noFolder(let project): "LobsterOne can\u{2019}t find the \(project) folder on this Mac. Copy the brief and paste it into Claude Code there."
            case .couldNotOpen: "Terminal didn\u{2019}t open. Copy the brief and paste it into Claude Code."
            }
        }
    }

    /// Opens Terminal on a new Claude Code session with the brief. Writes two small files in the
    /// app's own folder; Terminal runs the script, which deletes both.
    static func start(_ finding: CrewFinding, reviewer: String, folder: URL?,
                      claude: String? = ClaudeCredentialService.resolveClaudeBinary(),
                      supportDirectory: URL = CrewInstaller().supportDirectory) throws {
        guard let claude else { throw Problem.noClaude }
        guard let folder else { throw Problem.noFolder(finding.project) }
        let directory = supportDirectory.appendingPathComponent("Handoffs")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = UUID().uuidString
        let briefURL = directory.appendingPathComponent("\(name).txt")
        let scriptURL = directory.appendingPathComponent("\(name).command")
        try brief(finding, reviewer: reviewer).write(to: briefURL, atomically: true, encoding: .utf8)
        try script(folder: folder, brief: briefURL, claude: claude).write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: briefURL.path)
        guard NSWorkspace.shared.open(scriptURL) else {
            try? FileManager.default.removeItem(at: scriptURL)
            try? FileManager.default.removeItem(at: briefURL)
            throw Problem.couldNotOpen
        }
    }
}
