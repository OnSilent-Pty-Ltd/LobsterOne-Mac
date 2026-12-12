import Foundation

/// Simulators: iPhone and iPad devices under `~/Library/Developer/CoreSimulator/Devices`, and the iOS
/// runtimes (disk images of several GB each) they run on. Every Xcode update and every agent that
/// boots a fresh device leaves some behind. Read through Xcode's own `simctl`, whose sizes are used
/// as they are (walking a device folder trips over its iCloud stand-ins), and cleared with
/// `simctl delete` and `simctl runtime delete`, so CoreSimulator stays in step.
///
/// Devices: clearable when Xcode says one can no longer run, or when it has not been booted for
/// `simulatorWindow`; kept while running or used lately. Runtimes: clearable when no device uses
/// them, and never cleared by the automatic switch, since it has no date to go by. Nothing is listed on a Mac
/// without Xcode, and `xcrun` is never called there, since that can bring up the install dialog.
nonisolated extension DiskScanner {
    /// A simulator counts as unused once it has not been booted for this long.
    static let simulatorWindow: TimeInterval = 30 * 24 * 3600
    /// Runtimes are not folders anyone opens: their items carry this in place of a path.
    static let runtimePrefix = "simctl-runtime://"

    static var defaultSimulatorRoot: String { NSHomeDirectory() + "/Library/Developer/CoreSimulator/Devices" }

    /// The `simctl` of the Xcode `xcode-select` points at, if that is a full Xcode. Command Line
    /// Tools alone have no simulators and no `simctl`.
    static func findSimctl(fileManager: FileManager = .default) -> String? {
        let developer = run("/usr/bin/xcode-select", ["-p"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let candidates = [developer + "/usr/bin/simctl", "/Applications/Xcode.app/Contents/Developer/usr/bin/simctl"]
        return candidates.first { !$0.hasPrefix("/usr/bin") && fileManager.isExecutableFile(atPath: $0) }
    }

    /// Every simulator and runtime, as `DiskItem`s.
    static func simulators(root: String = defaultSimulatorRoot, simctl: String?, now: Date = Date(),
                           fileManager: FileManager = .default) -> [DiskItem] {
        guard let simctl, fileManager.fileExists(atPath: root),
              let devices = run(simctl, ["list", "devices", "--json"]) else { return [] }
        let found = simulators(json: Data(devices.utf8), root: root, now: now, fileManager: fileManager)
        guard let runtimes = run(simctl, ["runtime", "list", "--json"]) else { return found.devices }
        return found.devices + self.runtimes(json: Data(runtimes.utf8), used: found.runtimes)
    }

    /// The list `simctl list devices --json` printed, read, and the runtimes those devices use.
    /// Split out so it can be tested without Xcode.
    static func simulators(json: Data, root: String, now: Date, fileManager: FileManager = .default) -> (devices: [DiskItem], runtimes: Set<String>) {
        struct List: Decodable { let devices: [String: [Device]] }
        struct Device: Decodable {
            let udid: String
            let name: String
            let state: String?
            let isAvailable: Bool?
            let lastBootedAt: String?
            let dataPathSize: Int?
            let logPathSize: Int?
        }
        guard let list = try? JSONDecoder().decode(List.self, from: json) else { return ([], []) }
        var items: [DiskItem] = []
        var used: Set<String> = []
        for (runtime, devices) in list.devices {
            let system = runtimeName(runtime)
            for device in devices {
                let path = root + "/" + device.udid
                // Only a folder that is really there under the devices root: nothing else is ever deleted.
                guard UUID(uuidString: device.udid) != nil, fileManager.fileExists(atPath: path) else { continue }
                used.insert(runtime)
                let booted = device.lastBootedAt.flatMap(date)
                let made = (try? fileManager.attributesOfItem(atPath: path + "/device.plist")[.modificationDate] as? Date) ?? nil
                let lastUsed = booted ?? made
                let available = device.isAvailable ?? true
                let state: DiskItem.State =
                    device.state == "Booted" || device.state == "Booting" || device.state == "Shutting Down" ? .kept("In use")
                    : !available ? .clearable
                    : lastUsed.map({ now.timeIntervalSince($0) < simulatorWindow }) ?? true ? .kept("Recent")
                    : .clearable
                let detail = !available ? "Can't run: \(system ?? "its iOS version") is no longer installed"
                    : booted == nil ? "Made, never booted" : nil
                var item = DiskItem(path: path, kind: .simulator, title: [device.name, system].compactMap { $0 }.joined(separator: " \u{00B7} "),
                                    detail: detail, state: state, lastUsed: lastUsed)
                if let data = device.dataPathSize { item.bytes = data + (device.logPathSize ?? 0) }
                items.append(item)
            }
        }
        return (items, used)
    }

    /// The list `simctl runtime list --json` printed, read. One no device uses is clearable; Xcode
    /// downloads it again from Settings, Components when it is wanted.
    static func runtimes(json: Data, used: Set<String>) -> [DiskItem] {
        struct Runtime: Decodable {
            let identifier: String
            let version: String?
            let runtimeIdentifier: String?
            let sizeBytes: Int?
            let deletable: Bool?
            let state: String?
        }
        guard let list = try? JSONDecoder().decode([String: Runtime].self, from: json) else { return [] }
        return list.values.compactMap { runtime -> DiskItem? in
            guard UUID(uuidString: runtime.identifier) != nil else { return nil }
            let name = runtime.runtimeIdentifier.flatMap(runtimeName) ?? runtime.version.map { "iOS \($0)" } ?? "A runtime"
            let inUse = runtime.runtimeIdentifier.map(used.contains) ?? true
            let state: DiskItem.State = runtime.deletable == false ? .kept("Xcode's own")
                : inUse ? .kept("In use") : .clearable
            var item = DiskItem(path: runtimePrefix + runtime.identifier, kind: .simulator, title: "\(name) runtime",
                                detail: inUse ? "Simulators use it" : "No simulator uses it. Xcode downloads it again if needed",
                                state: state, lastUsed: nil)
            item.bytes = runtime.sizeBytes ?? 0
            return item
        }
    }

    /// "com.apple.CoreSimulator.SimRuntime.iOS-17-5" reads as "iOS 17.5".
    static func runtimeName(_ identifier: String) -> String? {
        guard let last = identifier.split(separator: ".").last else { return nil }
        let parts = last.split(separator: "-")
        guard let platform = parts.first, parts.count >= 2 else { return nil }
        return "\(platform) " + parts.dropFirst().joined(separator: ".")
    }

    /// Whether a simulator the scan listed can no longer run, for its label.
    static func cannotRun(_ item: DiskItem) -> Bool {
        item.kind == .simulator && (item.detail?.hasPrefix("Can't run") ?? false)
    }

    static func isRuntime(_ item: DiskItem) -> Bool { item.path.hasPrefix(runtimePrefix) }

    /// Deletes a device or a runtime through CoreSimulator.
    static func deleteSimulator(_ item: DiskItem, simctl: String) throws {
        let id = isRuntime(item) ? String(item.path.dropFirst(runtimePrefix.count)) : URL(fileURLWithPath: item.path).lastPathComponent
        guard UUID(uuidString: id) != nil else { throw Failure.notKnown }
        let arguments = isRuntime(item) ? ["runtime", "delete", id] : ["delete", id]
        guard run(simctl, arguments) != nil else { throw Failure.simctlFailed }
    }

    private static func date(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        let fraction = ISO8601DateFormatter()
        fraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fraction.date(from: text) ?? plain.date(from: text)
    }

    /// Runs a program and returns what it printed, or nil if it failed.
    static func run(_ program: String, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}
