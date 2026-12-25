import Foundation
import Testing
@testable import LobsterOne

struct AwakeSystemTests {
    private let early = Date(timeIntervalSince1970: 1_000)
    private let late = Date(timeIntervalSince1970: 2_000)

    private func assertion(_ type: String, trueType: String? = nil, level: Int = 255, start: Date? = nil) -> [String: Any] {
        var dict: [String: Any] = ["AssertType": type, "AssertLevel": level]
        if let trueType { dict["AssertionTrueType"] = trueType }
        if let start { dict["AssertStartWhen"] = start }
        return dict
    }

    @Test func keepsAppsThatStopSystemSleep() {
        let others = AwakeSystem.others(
            assertions: [
                10: [assertion("PreventUserIdleSystemSleep", start: early)],
                11: [assertion("NoIdleSleepAssertion", trueType: "PreventUserIdleSystemSleep", start: early)],
                12: [assertion("PreventSystemSleep", start: early)],
            ],
            apps: [10: .init(bundleID: "net.whatsapp.WhatsApp", name: "\u{200E}WhatsApp"),
                   11: .init(bundleID: "com.anthropic.claudefordesktop", name: "Claude"),
                   12: .init(bundleID: "com.example.Backup", name: "Backup")],
            ownPID: 1)
        #expect(others.map(\.name) == ["Backup", "Claude", "WhatsApp"])
        #expect(others.allSatisfy { $0.reason == "Asked the Mac not to sleep" })
        #expect(others.first?.id == "com.example.Backup")
    }

    @Test func ignoresDisplayOnlyAndReleasedAssertions() {
        let others = AwakeSystem.others(
            assertions: [
                10: [assertion("PreventUserIdleDisplaySleep", start: early)],
                11: [assertion("NoDisplaySleepAssertion", start: early)],
                12: [assertion("PreventUserIdleSystemSleep", level: 0, start: early)],
            ],
            apps: [10: .init(bundleID: "a", name: "A"), 11: .init(bundleID: "b", name: "B"), 12: .init(bundleID: "c", name: "C")],
            ownPID: 1)
        #expect(others.isEmpty)
    }

    @Test func earliestQualifyingStartWins() {
        let others = AwakeSystem.others(
            assertions: [10: [
                assertion("PreventUserIdleDisplaySleep", start: Date(timeIntervalSince1970: 1)),
                assertion("PreventUserIdleSystemSleep", start: late),
                assertion("PreventSystemSleep", start: early),
            ]],
            apps: [10: .init(bundleID: "a", name: "A")],
            ownPID: 1)
        #expect(others.count == 1)
        #expect(others.first?.since == early)
    }

    @Test func knownKeepAwakeAppsHaveASession() {
        let others = AwakeSystem.others(
            assertions: [10: [assertion("PreventUserIdleSystemSleep", start: early)]],
            apps: [10: .init(bundleID: "com.if.Amphetamine", name: "Amphetamine")],
            ownPID: 1)
        #expect(others == [AwakeOther(id: "com.if.Amphetamine", name: "Amphetamine", reason: "Session running", since: early)])
    }

    @Test func leavesOutItselfAndDaemons() {
        let others = AwakeSystem.others(
            assertions: [
                1: [assertion("PreventUserIdleSystemSleep", start: early)],
                2: [assertion("PreventUserIdleSystemSleep", start: early)],
                3: [assertion("PreventUserIdleSystemSleep", start: early)],
            ],
            apps: [1: .init(bundleID: "com.lobsterone.mac", name: "LobsterOne"), 3: .init(bundleID: nil, name: nil)],
            ownPID: 1)
        #expect(others.map(\.id) == ["pid-3"])
        #expect(others.first?.name == "pid-3")
    }

    @Test func findsClaudeCodeInstalls() {
        #expect(AwakeSystem.cliPrograms([("2.1.325", "/Users/me/.local/share/claude/versions/2.1.325")]) == ["cli.claude"])
        #expect(AwakeSystem.cliPrograms([("claude", "/opt/homebrew/Caskroom/claude-code/2.1.0/claude")]) == ["cli.claude"])
        #expect(AwakeSystem.cliPrograms([("claude", "/Users/me/Library/Application Support/Claude/claude-code/2.1.332/abc/claude.app/Contents/MacOS/claude")]) == ["cli.claude"])
    }

    @Test func findsCodex() {
        #expect(AwakeSystem.cliPrograms([("codex", "/Users/me/.codex/packages/standalone/releases/0.141.0-aarch64-apple-darwin/bin/codex")]) == ["cli.codex"])
        #expect(AwakeSystem.cliPrograms([
            ("codex", "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/codex/codex"),
            ("claude", "/usr/local/bin/claude"),
        ]) == ["cli.codex", "cli.claude"])
    }

    @Test func desktopAppIsNotTheCLI() {
        let desktop: [(name: String, path: String)] = [
            ("Claude", "/Applications/Claude.app/Contents/MacOS/Claude"),
            ("Claude Helper", "/Applications/Claude.app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper"),
            ("Claude Helper (Renderer)", "/Applications/Claude.app/Contents/Frameworks/Claude Helper (Renderer).app/Contents/MacOS/Claude Helper (Renderer)"),
            ("chrome-native-host", "/Applications/Claude.app/Contents/Helpers/chrome-native-host"),
            ("disclaimer", "/Applications/Claude.app/Contents/Helpers/disclaimer"),
            ("node", "/opt/homebrew/bin/node"),
        ]
        #expect(AwakeSystem.cliPrograms(desktop).isEmpty)
    }

    /// Only these are asked for their path, so every name a CLI goes by has to be among them.
    @Test func picksOutWhatCouldBeACLIByItsShortName() {
        #expect(["claude", "codex", "2.1.325"].allSatisfy(AwakeSystem.mayBeCLI))
        #expect(!["Claude", "Claude Helper", "node", "disclaimer", ""].contains(where: AwakeSystem.mayBeCLI))
    }

    @MainActor @Test func readsTheMacsOwnProcessList() {
        for candidate in AwakeSystem.cliCandidates() {
            #expect(AwakeSystem.mayBeCLI(candidate.name))
            #expect(candidate.path.hasPrefix("/"))
        }
        #expect(AwakeSystem.live.runningPrograms([]).isEmpty)
    }
}
