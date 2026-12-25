import AppKit
import Security

/// The LobsterOne plugin the app carries for Paseo and for Orca (`Plugins/` in the repository),
/// installed through that tool's own command line. Release builds carry both in
/// `Contents/Resources/Plugins`; local and SPM builds usually do not, and then none is offered.
///
/// Both tools run a plugin's code with the person's own access and want their say-so first.
/// Paseo takes the install command itself as that. Orca answers a first call with what it would
/// grant and a fingerprint, and installs only when called again with it. Either way Settings
/// shows what is being agreed to before anything is installed, and nothing here answers for them.
///
/// The tools are given a copy in Application Support, not the folder inside the app: an app
/// update replaces the bundle, and a plugin must not change under a tool that trusted it.
nonisolated struct ToolPlugin: Sendable {
    enum Tool: String, CaseIterable, Identifiable, Sendable {
        case paseo, orca

        var id: String { rawValue }

        var title: String {
            switch self {
            case .paseo: "Paseo"
            case .orca: "Orca"
            }
        }

        var bundleIdentifier: String {
            switch self {
            case .paseo: "sh.paseo.desktop"
            case .orca: "com.stablyai.orca"
            }
        }

        /// The Apple developer team that signs the app, read from the released copies on 2026-12-25.
        var teamIdentifier: String {
            switch self {
            case .paseo: "99ZMJMKU9Y"
            case .orca: "6CX3WHS9HZ"
            }
        }

        /// What macOS must find in the app's signature: its name, and a Developer ID certificate of that team.
        var requirement: String {
            "anchor apple generic and identifier \"\(bundleIdentifier)\""
                + " and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
                + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
                + " and certificate leaf[subject.OU] = \"\(teamIdentifier)\""
        }

        /// The command line each app carries, inside its bundle.
        var commandPath: String { "Contents/Resources/bin/\(rawValue)" }

        /// What the tool calls the plugin once installed. Orca prefixes a folder's with `local`.
        var pluginName: String {
            switch self {
            case .paseo: "lobsterone"
            case .orca: "local.lobsterone"
            }
        }

        /// What the plugin adds, for the row in Settings.
        var summary: String {
            switch self {
            case .paseo: "Your 5-hour window in the sidebar, with today, pace and the week one click in."
            case .orca: "Your 5-hour window in the status bar, with today, pace and the week in a side panel."
            }
        }
    }

    enum Status: Equatable, Sendable {
        case notInstalled
        /// `current` is false when the app carries a newer copy than the one installed.
        case installed(current: Bool)
        /// The tool has a LobsterOne plugin this app did not put there, such as a developer's folder.
        case installedElsewhere
        /// The tool is not running, so it cannot be asked.
        case notRunning
    }

    /// What the person agrees to by going on.
    struct Consent: Equatable, Sendable {
        let text: String
        /// Orca's approval for exactly these files and this access; nil for Paseo.
        let fingerprint: String?
    }

    enum Failure: LocalizedError, Equatable {
        case notBundled
        case notRunning(Tool)
        case refused(String)

        var errorDescription: String? {
            switch self {
            case .notBundled: "This build of LobsterOne does not include the plugin."
            case .notRunning(let tool): "\(tool.title) is not running. Open it and try again."
            case .refused(let message): message
            }
        }
    }

    struct Output: Equatable, Sendable {
        let status: Int32
        /// Standard output: both tools print their JSON there.
        let text: String
        /// Standard error: what they say to people, such as why a command failed.
        var errors = ""
    }

    let tool: Tool
    /// The tool's command line.
    let command: URL
    /// The copy the app carries, when it carries one.
    let bundled: URL?
    /// The copy the tool is given.
    let staged: URL
    /// Runs the command line with these arguments; nil when it could not be started or ran too long.
    var run: @Sendable (URL, [String]) -> Output? = ToolPlugin.launch

    /// nil when the tool is not on this Mac, or the app that says it is the tool is not its maker's.
    init?(_ tool: Tool) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: tool.bundleIdentifier) else { return nil }
        let command = app.appendingPathComponent(tool.commandPath)
        guard FileManager.default.isExecutableFile(atPath: command.path) else { return nil }
        // Any app can claim a bundle id, and its command line would run as a child of this one.
        guard Self.isSigned(app, as: tool.requirement) else {
            Self.log("\(tool.title) at \(app.path) is not signed by its maker, so it was not run")
            return nil
        }
        self.init(tool: tool, command: command, bundled: Self.bundledURL(tool), staged: Self.stagedURL(tool))
    }

    init(tool: Tool, command: URL, bundled: URL?, staged: URL) {
        self.tool = tool
        self.command = command
        self.bundled = bundled
        self.staged = staged
    }

    /// Whether the app is whole and its signature meets the requirement, the helpers inside it included.
    static func isSigned(_ app: URL, as requirement: String) -> Bool {
        var code: SecStaticCode?
        var wanted: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(requirement as CFString, [], &wanted) == errSecSuccess, let wanted else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(code, flags, wanted) == errSecSuccess
    }

    static func bundledURL(_ tool: Tool) -> URL? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("Plugins/\(tool.title)"),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    static func stagedURL(_ tool: Tool, home: URL = URL(fileURLWithPath: NSHomeDirectory())) -> URL {
        home.appendingPathComponent("Library/Application Support/LobsterOne/Plugins/\(tool.title)")
    }

    // MARK: Status

    func status() -> Status {
        guard let listed = run(command, listArguments), listed.status == 0,
              let json = try? JSONSerialization.jsonObject(with: Data(listed.text.utf8)) else { return .notRunning }
        guard let source = installedSource(in: json) else { return .notInstalled }
        guard source == staged.path else { return .installedElsewhere }
        guard let bundled else { return .installed(current: true) }
        return .installed(current: FileManager.default.contentsEqual(atPath: bundled.path, andPath: staged.path))
    }

    private var listArguments: [String] {
        switch tool {
        case .paseo: ["plugin", "ls", "--json"]
        case .orca: ["plugin", "list", "--json"]
        }
    }

    /// The folder the tool says its LobsterOne plugin came from ("" when it does not say); nil when it has none.
    private func installedSource(in json: Any) -> String? {
        switch tool {
        case .paseo:
            let entry = (json as? [[String: Any]])?.first { $0["id"] as? String == tool.pluginName }
            return entry.map { $0["path"] as? String ?? "" }
        case .orca:
            let plugins = ((json as? [String: Any])?["result"] as? [String: Any])?["plugins"] as? [[String: Any]]
            let entry = plugins?.first { $0["pluginKey"] as? String == tool.pluginName }
            return entry.map { ($0["source"] as? [String: Any])?["reference"] as? String ?? "" }
        }
    }

    // MARK: Install

    /// Puts the carried copy where the tool will read it and says what installing it means.
    /// Nothing is installed yet. nil when Orca still holds the person's approval for this plugin
    /// and installed the copy on the spot, as it does for an update that asks for nothing new.
    func prepare() throws -> Consent? {
        try stage()
        switch tool {
        case .paseo:
            return Consent(text: "Paseo runs this plugin's code on this Mac with your account's access, and its screen inside the Paseo app. Paseo asks you once more the next time you open it.", fingerprint: nil)
        case .orca:
            let answer = try orca(["plugin", "install", staged.path, "--json"])
            guard let error = answer["error"] as? [String: Any] else { return nil }
            guard error["code"] as? String == "approval_required",
                  let data = error["data"] as? [String: Any],
                  let fingerprint = data["approvalFingerprint"] as? String else {
                throw failure(from: error)
            }
            let grants = data["grants"] as? [String: Any]
            let execution = grants?["executionDescription"] as? String ?? "Runs its own code on this Mac."
            let asked = (grants?["capabilities"] as? [Any])?.isEmpty == false
            return Consent(text: "Orca says: \(execution)" + (asked ? "" : " It asks Orca for no other access."), fingerprint: fingerprint)
        }
    }

    /// Installs the staged copy. `consent` is what `prepare` returned and the person agreed to.
    func install(_ consent: Consent) throws {
        switch tool {
        case .paseo:
            // Paseo keeps one plugin per id and refuses a second, so an entry already there,
            // this app's or another folder's, is dropped first.
            switch status() {
            case .installed, .installedElsewhere: _ = run(command, ["plugin", "remove", tool.pluginName, "--json"])
            case .notInstalled, .notRunning: break
            }
            guard let result = run(command, ["plugin", "install", staged.path, "--json"]) else { throw Failure.notRunning(tool) }
            guard result.status == 0 else { throw Failure.refused(Self.paseoError(result)) }
        case .orca:
            guard let fingerprint = consent.fingerprint else { return }
            let answer = try orca(["plugin", "install", staged.path, "--json", "--approve", fingerprint])
            if let error = answer["error"] as? [String: Any] { throw failure(from: error) }
        }
        log("\(tool.title) plugin installed")
    }

    func remove() throws {
        switch tool {
        case .paseo:
            guard let result = run(command, ["plugin", "remove", tool.pluginName, "--json"]) else { throw Failure.notRunning(tool) }
            guard result.status == 0 else { throw Failure.refused(Self.paseoError(result)) }
        case .orca:
            let answer = try orca(["plugin", "uninstall", tool.pluginName, "--json"])
            if let error = answer["error"] as? [String: Any] { throw failure(from: error) }
        }
        try? FileManager.default.removeItem(at: staged)
        log("\(tool.title) plugin removed")
    }

    /// On launch: a Paseo plugin this app installed is brought up to the copy the app now
    /// carries. Paseo's trust covers a plugin's later versions. Orca decides at each install
    /// whether to ask again, so an Orca update waits in Settings for the person.
    func updateIfOutdated() {
        guard tool == .paseo, status() == .installed(current: false) else { return }
        do {
            try stage()
            _ = run(command, ["plugin", "reload", tool.pluginName])
            log("Paseo plugin updated")
        } catch {
            log("Paseo plugin update failed: \(error.localizedDescription)")
        }
    }

    /// Copies the carried plugin over the staged one, whole or not at all.
    func stage() throws {
        guard let bundled else { throw Failure.notBundled }
        let files = FileManager.default
        let folder = staged.deletingLastPathComponent()
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let fresh = folder.appendingPathComponent(".\(tool.title)-\(UUID().uuidString)")
        try files.copyItem(at: bundled, to: fresh)
        if files.fileExists(atPath: staged.path) {
            _ = try files.replaceItemAt(staged, withItemAt: fresh)
        } else {
            try files.moveItem(at: fresh, to: staged)
        }
    }

    private func log(_ message: String) { Self.log(message) }

    private static func log(_ message: String) {
        Task { @MainActor in DebugLog.shared.log(message) }
    }

    // MARK: Command line

    /// Orca answers in JSON whether it worked or not, and exits non-zero when it did not.
    private func orca(_ arguments: [String]) throws -> [String: Any] {
        guard let result = run(command, arguments),
              let answer = try? JSONSerialization.jsonObject(with: Data(result.text.utf8)) as? [String: Any] else {
            throw Failure.notRunning(tool)
        }
        return answer
    }

    private func failure(from error: [String: Any]) -> Failure {
        if error["code"] as? String == "runtime_unavailable" { return .notRunning(tool) }
        if error["code"] as? String == "plugin_system_disabled" {
            return .refused("Plugins are turned off in Orca. Turn them on in Orca's Settings, under Plugins, and try again.")
        }
        return .refused(Self.firstLine(of: error["message"] as? String ?? "Orca could not install the plugin."))
    }

    static func firstLine(of text: String) -> String {
        text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
    }

    /// Paseo reports a failure as `{"error": {...}}`, on standard error after a note for people
    /// or on standard output, with the sentence meant for the person in `userMessage`.
    static func paseoError(_ output: Output) -> String {
        for text in [output.errors, output.text] {
            guard let start = text.firstIndex(of: "{"),
                  let json = try? JSONSerialization.jsonObject(with: Data(text[start...].utf8)) as? [String: Any],
                  let error = json["error"] as? [String: Any],
                  let message = error["userMessage"] as? String ?? error["message"] as? String else { continue }
            let line = firstLine(of: message)
            return line.hasPrefix("Request failed: ") ? String(line.dropFirst("Request failed: ".count)) : line
        }
        return "Paseo could not do that and did not say why."
    }

    static let launch: @Sendable (URL, [String]) -> Output? = { command, arguments in
        let process = Process()
        process.executableURL = command
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory()]
        // Errors go to a file, so two pipes never wait on each other.
        let errorsURL = FileManager.default.temporaryDirectory.appendingPathComponent("lobsterone-plugin-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: errorsURL.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: errorsURL) }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = (try? FileHandle(forWritingTo: errorsURL)) ?? FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: deadline)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        deadline.cancel()
        guard process.terminationReason == .exit else { return nil }
        let errors = (try? String(contentsOf: errorsURL, encoding: .utf8)) ?? ""
        return Output(status: process.terminationStatus, text: String(decoding: data, as: UTF8.self), errors: errors)
    }
}
