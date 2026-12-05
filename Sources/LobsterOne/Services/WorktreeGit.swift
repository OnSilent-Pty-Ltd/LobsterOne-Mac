import Foundation

/// Runs git for the worktree scanner, in checkouts the app did not make and cannot vouch for.
///
/// Git runs programs a repository's own config names. Two of those are switched off on every call:
/// `core.fsmonitor`, and hooks (by pointing `core.hooksPath` at nothing). The rest cannot be switched
/// off without knowing their names, so `refusal(in:)` looks for them first and the scanner leaves
/// such a checkout alone. This is the crew guard's rule (`CrewInstaller`), kept for the app's own calls.
nonisolated struct WorktreeGit: Sendable {
    struct Output: Equatable, Sendable {
        let status: Int32
        let text: String

        var ok: Bool { status == 0 }
        var line: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    let binary: URL

    /// Homebrew's git, else Apple's once the developer tools are installed. `/usr/bin/git` without
    /// them opens the system's install dialog, so it is not run before `xcode-select` says they exist.
    static func find(fileManager: FileManager = .default) -> WorktreeGit? {
        for path in ["/opt/homebrew/bin/git", "/usr/local/bin/git"] where fileManager.isExecutableFile(atPath: path) {
            return WorktreeGit(binary: URL(fileURLWithPath: path))
        }
        let select = Process()
        select.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        select.arguments = ["-p"]
        select.standardOutput = FileHandle.nullDevice
        select.standardError = FileHandle.nullDevice
        guard (try? select.run()) != nil else { return nil }
        select.waitUntilExit()
        guard select.terminationStatus == 0 else { return nil }
        return WorktreeGit(binary: URL(fileURLWithPath: "/usr/bin/git"))
    }

    /// Keys whose value is a program git would run, or a place it would fetch from, during status,
    /// a trial merge or a worktree removal.
    static let riskyKeys = #"^(diff\.external|diff\..*\.(command|textconv)|filter\..*\.(clean|smudge|process)|merge\..*\.driver|gpg\.|extensions\.partialclone|remote\..*\.(uploadpack|promisor)|core\.sshcommand|core\.gitproxy|protocol\.)"#

    /// Why git must not be run in this checkout; nil when it may. The person's global and system
    /// config are theirs and trusted; only what the repository itself sets counts.
    func refusal(in folder: String) -> String? {
        guard let found = run(["config", "--show-scope", "--get-regexp", Self.riskyKeys], in: folder), found.status <= 1 else {
            return "Its git config could not be read."
        }
        let own = found.text.split(whereSeparator: \.isNewline).contains { $0.hasPrefix("local\t") || $0.hasPrefix("worktree\t") }
        return own ? "Its own git config names a program git would run." : nil
    }

    /// nil when git could not be started or ran past `timeout`. `withErrors` adds what git said on
    /// stderr to the text, for a message to show the person.
    func run(_ arguments: [String], in folder: String, environment extra: [String: String] = [:],
             withErrors: Bool = false, timeout: TimeInterval = 30) -> Output? {
        let process = Process()
        process.executableURL = binary
        process.arguments = ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-C", folder] + arguments
        // A fresh environment: nothing inherited can point git at another repository or config.
        var environment = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": NSHomeDirectory(),
            "LC_ALL": "C",
            // Status must not rewrite the index of a checkout an agent may be working in.
            "GIT_OPTIONAL_LOCKS": "0",
            "GIT_TERMINAL_PROMPT": "0",
        ]
        environment.merge(extra) { _, new in new }
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = withErrors ? pipe : FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        deadline.cancel()
        guard process.terminationReason == .exit else { return nil }
        return Output(status: process.terminationStatus, text: String(decoding: data, as: UTF8.self))
    }
}
