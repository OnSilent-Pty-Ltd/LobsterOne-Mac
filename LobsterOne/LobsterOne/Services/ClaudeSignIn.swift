import AppKit
import Combine
import Foundation

/// Signs Claude Code back in when its login has ended or is about to. Runs `claude auth login`
/// in the background: the CLI opens claude.ai in the browser, the person clicks Authorize, and the
/// CLI writes its own Keychain item. LobsterOne never touches the credentials itself.
@MainActor
final class ClaudeSignIn: ObservableObject {
    /// True while the CLI waits for the person to authorize in the browser.
    @Published private(set) var isWaiting = false

    /// How long the CLI may wait for the browser. Closing the tab tells it nothing, so this is
    /// what ends a sign-in that was walked away from.
    static let timeout: TimeInterval = 5 * 60

    /// Called when a sign-in ends, however it went, so the app can re-read and re-poll.
    var onFinished: () -> Void = {}

    func start() {
        guard !isWaiting else { return }
        guard let claudePath = ClaudeCredentialService.resolveClaudeBinary() else {
            DebugLog.shared.log("Claude sign-in: claude CLI not found, opening Terminal with claude /login")
            Self.openTerminalLogin()
            return
        }
        isWaiting = true
        let shownPath = claudePath.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        DebugLog.shared.log("Claude sign-in: running \(shownPath) auth login, waiting for the browser")
        Task {
            let outcome = await ClaudeCredentialService.runClaudeRefresh(
                claudePath: claudePath, arguments: ["auth", "login", "--claudeai"], timeout: Self.timeout)
            let took = String(format: "%.0fs", outcome.duration)
            if let launchError = outcome.launchError {
                DebugLog.shared.log("Claude sign-in failed: could not start claude (\(launchError))")
            } else if outcome.timedOut || outcome.duration >= Self.timeout {
                DebugLog.shared.log("Claude sign-in: not authorized within \(Int(Self.timeout / 60)) min, stopped")
            } else if outcome.exitCode != 0 {
                DebugLog.shared.log("Claude sign-in failed: claude exited with code \(outcome.exitCode) after \(took). Output: \(Self.withoutLinks(outcome.outputTail))")
            } else {
                DebugLog.shared.log("Claude sign-in finished in \(took)")
            }
            isWaiting = false
            onFinished()
        }
    }

    /// The login output carries the sign-in link with its one-time state; keep it out of the log.
    nonisolated static func withoutLinks(_ text: String) -> String {
        text.replacingOccurrences(of: #"https?://\S+"#, with: "<link>", options: .regularExpression)
    }

    /// No claude binary where a GUI app can see it: let the person's own shell find it. Terminal
    /// runs a one-line script from the temp folder, which deletes itself first.
    private static func openTerminalLogin() {
        let script = FileManager.default.temporaryDirectory
            .appendingPathComponent("lobsterone-claude-login-\(UUID().uuidString).command")
        let body = """
        #!/bin/zsh -il
        rm -f -- "$0"
        claude /login
        """
        do {
            try body.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        } catch {
            DebugLog.shared.log("Claude sign-in: could not write the Terminal script (\(error.localizedDescription))")
            return
        }
        if !NSWorkspace.shared.open(script) {
            try? FileManager.default.removeItem(at: script)
            DebugLog.shared.log("Claude sign-in: Terminal did not open")
        }
    }
}
