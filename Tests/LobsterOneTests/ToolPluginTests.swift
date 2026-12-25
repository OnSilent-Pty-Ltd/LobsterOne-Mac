import Foundation
import Testing
@testable import LobsterOne

/// A stand-in for a tool's command line: answers by the first arguments, and keeps what it was asked.
private final class FakeCommand: @unchecked Sendable {
    var answers: [String: ToolPlugin.Output] = [:]
    private(set) var calls: [[String]] = []
    private let lock = NSLock()

    func run(_ arguments: [String]) -> ToolPlugin.Output? {
        lock.lock()
        defer { lock.unlock() }
        calls.append(arguments)
        // The longest matching start wins, so "plugin install … --approve" can differ from "plugin install".
        let joined = arguments.joined(separator: " ")
        if joined.contains("--approve"), let approved = answers["approve"] { return approved }
        return answers[arguments.prefix(2).joined(separator: " ")]
    }
}

private struct Fixture {
    let root: URL
    let command = FakeCommand()
    let plugin: ToolPlugin

    init(_ tool: ToolPlugin.Tool, carried: Bool = true) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("toolplugin-\(UUID().uuidString)")
        let bundled = root.appendingPathComponent("app/Plugins/\(tool.title)")
        try FileManager.default.createDirectory(at: bundled.appendingPathComponent("src"), withIntermediateDirectories: true)
        try "one".write(to: bundled.appendingPathComponent("src/panel.tsx"), atomically: true, encoding: .utf8)
        var plugin = ToolPlugin(tool: tool, command: URL(fileURLWithPath: "/nowhere/\(tool.rawValue)"),
                                bundled: carried ? bundled : nil,
                                staged: root.appendingPathComponent("support/Plugins/\(tool.title)"))
        let command = command
        plugin.run = { _, arguments in command.run(arguments) }
        self.plugin = plugin
    }

    func paseoList(path: String?) -> ToolPlugin.Output {
        let entry = path.map { #"[{"id":"lobsterone","path":"\#($0)","status":"running"}]"# } ?? "[]"
        return ToolPlugin.Output(status: 0, text: entry)
    }

    func orcaList(reference: String?) -> ToolPlugin.Output {
        let mine = reference.map { #",{"pluginKey":"local.lobsterone","source":{"kind":"local-path","reference":"\#($0)"}}"# } ?? ""
        return ToolPlugin.Output(status: 0, text: #"{"ok":true,"result":{"plugins":[{"pluginKey":"stablyai.orca-theme"}\#(mine)]}}"#)
    }
}

private let approvalRequired = #"""
{"ok":false,"error":{"code":"approval_required","message":"local.lobsterone 0.1.0 needs approval before it can run.\nMore.","data":{"approvalFingerprint":"ap1-abc","grants":{"execution":"trusted-worker","executionDescription":"Runs its own code in a separate Node.js process on the Orca host.","capabilities":[]}}}}
"""#

@Suite struct ToolPluginTests {
    /// An app made here that claims a tool's bundle id, signed by nobody in particular.
    @Test(arguments: ToolPlugin.Tool.allCases) func anAppThatOnlyClaimsTheNameIsNotTheTool(tool: ToolPlugin.Tool) throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("toolplugin-\(UUID().uuidString)/\(tool.title).app")
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        let macOS = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: macOS.appendingPathComponent(tool.title))
        let info = ["CFBundleIdentifier": tool.bundleIdentifier, "CFBundleExecutable": tool.title, "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        #expect(!ToolPlugin.isSigned(app, as: tool.requirement))

        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["--force", "--sign", "-", app.path]
        sign.standardError = FileHandle.nullDevice
        try sign.run()
        sign.waitUntilExit()
        #expect(sign.terminationStatus == 0)
        // The signature is whole and carries the right name; only the maker is wrong.
        #expect(ToolPlugin.isSigned(app, as: "identifier \"\(tool.bundleIdentifier)\""))
        #expect(!ToolPlugin.isSigned(app, as: tool.requirement))
    }

    @Test func aWholeSignatureFromTheRightMakerPasses() {
        let calculator = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        #expect(ToolPlugin.isSigned(calculator, as: "anchor apple and identifier \"com.apple.calculator\""))
        #expect(!ToolPlugin.isSigned(calculator, as: ToolPlugin.Tool.paseo.requirement))
    }

    /// The real apps, on a Mac that has them.
    @Test(arguments: ToolPlugin.Tool.allCases) func theReleasedAppIsTheTool(tool: ToolPlugin.Tool) {
        let app = URL(fileURLWithPath: "/Applications/\(tool.title).app")
        guard FileManager.default.fileExists(atPath: app.path) else { return }
        #expect(ToolPlugin.isSigned(app, as: tool.requirement))
    }

    @Test func aToolThatDoesNotAnswerIsNotRunning() throws {
        let fixture = try Fixture(.paseo)
        #expect(fixture.plugin.status() == .notRunning)
        fixture.command.answers["plugin ls"] = ToolPlugin.Output(status: 1, text: "")
        #expect(fixture.plugin.status() == .notRunning)
    }

    @Test func paseoStatusFollowsWhereThePluginCameFrom() throws {
        let fixture = try Fixture(.paseo)
        fixture.command.answers["plugin ls"] = fixture.paseoList(path: nil)
        #expect(fixture.plugin.status() == .notInstalled)

        fixture.command.answers["plugin ls"] = fixture.paseoList(path: "/Users/someone/dev/plugin")
        #expect(fixture.plugin.status() == .installedElsewhere)

        try fixture.plugin.stage()
        fixture.command.answers["plugin ls"] = fixture.paseoList(path: fixture.plugin.staged.path)
        #expect(fixture.plugin.status() == .installed(current: true))
    }

    @Test func anInstalledCopyOlderThanTheAppsIsNotCurrent() throws {
        let fixture = try Fixture(.orca)
        try fixture.plugin.stage()
        fixture.command.answers["plugin list"] = fixture.orcaList(reference: fixture.plugin.staged.path)
        #expect(fixture.plugin.status() == .installed(current: true))

        try "two".write(to: fixture.plugin.bundled!.appendingPathComponent("src/panel.tsx"), atomically: true, encoding: .utf8)
        #expect(fixture.plugin.status() == .installed(current: false))

        fixture.command.answers["plugin list"] = fixture.orcaList(reference: nil)
        #expect(fixture.plugin.status() == .notInstalled)
    }

    @Test func stagingReplacesTheWholeCopy() throws {
        let fixture = try Fixture(.orca)
        try fixture.plugin.stage()
        let stale = fixture.plugin.staged.appendingPathComponent("stale.txt")
        try "old".write(to: stale, atomically: true, encoding: .utf8)
        try fixture.plugin.stage()
        #expect(!FileManager.default.fileExists(atPath: stale.path))
        #expect(try String(contentsOf: fixture.plugin.staged.appendingPathComponent("src/panel.tsx"), encoding: .utf8) == "one")
    }

    @Test func aBuildWithoutThePluginSaysSo() throws {
        let fixture = try Fixture(.paseo, carried: false)
        #expect(throws: ToolPlugin.Failure.notBundled) { try fixture.plugin.prepare() }
    }

    @Test func paseoIsInstalledOnlyAfterTheQuestion() throws {
        let fixture = try Fixture(.paseo)
        fixture.command.answers["plugin ls"] = fixture.paseoList(path: nil)
        fixture.command.answers["plugin install"] = ToolPlugin.Output(status: 0, text: "{}")

        let consent = try #require(try fixture.plugin.prepare())
        #expect(consent.fingerprint == nil)
        #expect(consent.text.contains("your account's access"))
        #expect(fixture.command.calls.isEmpty)

        try fixture.plugin.install(consent)
        #expect(fixture.command.calls.last == ["plugin", "install", fixture.plugin.staged.path, "--json"])
    }

    @Test func paseoSaysWhyAnInstallFailed() throws {
        let fixture = try Fixture(.paseo)
        fixture.command.answers["plugin ls"] = fixture.paseoList(path: nil)
        // As Paseo prints it: a note for people, then the error as JSON, both on standard error.
        let errors = """
            Trusting plugin code: server code runs unsandboxed on the daemon host.
            {
              "error": {
                "code": "handler_error",
                "userMessage": "Request failed: The daemon cannot read that folder",
                "message": "Request failed: The daemon cannot read that folder requestType=plugin.source.install.request"
              }
            }
            """
        fixture.command.answers["plugin install"] = ToolPlugin.Output(status: 1, text: "", errors: errors)
        let consent = try #require(try fixture.plugin.prepare())
        #expect(throws: ToolPlugin.Failure.refused("The daemon cannot read that folder")) { try fixture.plugin.install(consent) }

        fixture.command.answers["plugin install"] = ToolPlugin.Output(status: 1, text: "", errors: "")
        #expect(throws: ToolPlugin.Failure.refused("Paseo could not do that and did not say why.")) { try fixture.plugin.install(consent) }
    }

    @Test func paseoDropsAnEntryFromAnotherFolderBeforeInstalling() throws {
        let fixture = try Fixture(.paseo)
        fixture.command.answers["plugin ls"] = fixture.paseoList(path: "/Users/someone/dev/plugin")
        fixture.command.answers["plugin install"] = ToolPlugin.Output(status: 0, text: "{}")
        let consent = try #require(try fixture.plugin.prepare())
        try fixture.plugin.install(consent)
        #expect(fixture.command.calls.suffix(2) == [["plugin", "remove", "lobsterone", "--json"],
                                                    ["plugin", "install", fixture.plugin.staged.path, "--json"]])
    }

    @Test func orcaIsAskedFirstAndInstalledWithItsOwnFingerprint() throws {
        let fixture = try Fixture(.orca)
        fixture.command.answers["plugin install"] = ToolPlugin.Output(status: 3, text: approvalRequired)
        fixture.command.answers["approve"] = ToolPlugin.Output(status: 0, text: #"{"ok":true,"result":{}}"#)

        let consent = try #require(try fixture.plugin.prepare())
        #expect(consent.fingerprint == "ap1-abc")
        #expect(consent.text == "Orca says: Runs its own code in a separate Node.js process on the Orca host. It asks Orca for no other access.")
        #expect(fixture.command.calls == [["plugin", "install", fixture.plugin.staged.path, "--json"]])

        try fixture.plugin.install(consent)
        #expect(fixture.command.calls.last == ["plugin", "install", fixture.plugin.staged.path, "--json", "--approve", "ap1-abc"])
    }

    @Test func orcaFailuresReadAsSomethingToDo() throws {
        let fixture = try Fixture(.orca)
        #expect(throws: ToolPlugin.Failure.notRunning(.orca)) { try fixture.plugin.prepare() }

        fixture.command.answers["plugin install"] = ToolPlugin.Output(status: 1, text: #"{"ok":false,"error":{"code":"runtime_unavailable","message":"Could not read Orca runtime metadata."}}"#)
        #expect(throws: ToolPlugin.Failure.notRunning(.orca)) { try fixture.plugin.prepare() }

        fixture.command.answers["plugin install"] = ToolPlugin.Output(status: 2, text: #"{"ok":false,"error":{"code":"plugin_invalid","message":"The manifest is invalid.\nDetails follow."}}"#)
        #expect(throws: ToolPlugin.Failure.refused("The manifest is invalid.")) { try fixture.plugin.prepare() }
    }

    @Test func removingTakesTheStagedCopyToo() throws {
        let fixture = try Fixture(.orca)
        try fixture.plugin.stage()
        fixture.command.answers["plugin uninstall"] = ToolPlugin.Output(status: 0, text: #"{"ok":true,"result":{"removed":true}}"#)
        try fixture.plugin.remove()
        #expect(fixture.command.calls == [["plugin", "uninstall", "local.lobsterone", "--json"]])
        #expect(!FileManager.default.fileExists(atPath: fixture.plugin.staged.path))
    }

    @Test func onlyAnOutdatedPaseoPluginUpdatesByItself() throws {
        let paseo = try Fixture(.paseo)
        try paseo.plugin.stage()
        paseo.command.answers["plugin ls"] = paseo.paseoList(path: paseo.plugin.staged.path)
        paseo.plugin.updateIfOutdated()
        #expect(!paseo.command.calls.contains { $0.contains("reload") })

        try "two".write(to: paseo.plugin.bundled!.appendingPathComponent("src/panel.tsx"), atomically: true, encoding: .utf8)
        paseo.plugin.updateIfOutdated()
        #expect(paseo.command.calls.last == ["plugin", "reload", "lobsterone"])
        #expect(try String(contentsOf: paseo.plugin.staged.appendingPathComponent("src/panel.tsx"), encoding: .utf8) == "two")

        let orca = try Fixture(.orca)
        try orca.plugin.stage()
        try "two".write(to: orca.plugin.bundled!.appendingPathComponent("src/panel.tsx"), atomically: true, encoding: .utf8)
        orca.command.answers["plugin list"] = orca.orcaList(reference: orca.plugin.staged.path)
        orca.plugin.updateIfOutdated()
        #expect(orca.command.calls.isEmpty)
    }

    @Test func eachRowSaysWhatIsTrue() {
        let row = { ToolPluginsSection.detail(.init(tool: .orca, status: $0)) }
        #expect(row(.notInstalled) == ToolPlugin.Tool.orca.summary)
        #expect(row(.notRunning) == "Orca is closed. Open it to install LobsterOne's plugin or to check on it.")
        #expect(row(.installed(current: false)).contains("newer version"))
    }
}
