import AppKit
import Darwin
import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

/// Everything the Awake engine asks of the Mac, so tests can stand in for it.
struct AwakeSystem {
    /// Holds the Mac awake (true) or lets it go (false). Lid open only: a closed lid still sleeps.
    /// Safe to call repeatedly with the same value.
    var setHolding: @MainActor (Bool) -> Void
    var power: @MainActor () -> AwakePower
    /// macOS reports serious or critical heat.
    var isHot: @MainActor () -> Bool
    var lowPowerMode: @MainActor () -> Bool
    /// Other apps that are keeping the Mac awake right now, by their own request.
    var others: @MainActor () -> [AwakeOther]
    /// Which of the programs asked about are running: any of "app.claude", "cli.claude", "cli.codex".
    /// A question about a CLI goes through every process on the Mac, so ask only for an answer that
    /// is going to be used. Safe to call off the main thread.
    var runningPrograms: @Sendable (Set<String>) -> Set<String>

    @MainActor static let live: AwakeSystem = {
        let assertion = AwakeAssertion()
        return AwakeSystem(
            setHolding: { assertion.set($0) },
            power: { readPower() },
            isHot: { [.serious, .critical].contains(ProcessInfo.processInfo.thermalState) },
            lowPowerMode: { ProcessInfo.processInfo.isLowPowerModeEnabled },
            others: { readOthers() },
            runningPrograms: { readPrograms($0) }
        )
    }()

    nonisolated static let desktopBundleID = "com.anthropic.claudefordesktop"

    // MARK: Power

    private static func readPower() -> AwakePower {
        var power = AwakePower(onPower: true, battery: 100, lidClosed: lidClosed())
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return power }
        let battery = sources
            .compactMap { IOPSGetPowerSourceDescription(blob, $0)?.takeUnretainedValue() as? [String: Any] }
            .first { $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType }
        // A Mac with no battery is always on power.
        guard let battery else { return power }
        let current = battery[kIOPSCurrentCapacityKey] as? Int ?? 100
        let max = battery[kIOPSMaxCapacityKey] as? Int ?? 100
        power.battery = Swift.min(100, Swift.max(0, max > 0 ? current * 100 / max : current))
        let source = IOPSGetProvidingPowerSourceType(blob)?.takeUnretainedValue() as String?
        power.onPower = source == kIOPMACPowerKey
        return power
    }

    private static func lidClosed() -> Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        let value = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)
        return value?.takeRetainedValue() as? Bool ?? false
    }

    // MARK: Other apps

    /// Assertion types that stop the system sleeping. Display-only ones let it sleep, so they don't count.
    static let sleepTypes: Set<String> = ["PreventUserIdleSystemSleep", "NoIdleSleepAssertion", "PreventSystemSleep"]

    struct App: Equatable {
        var bundleID: String?
        var name: String?
    }

    @MainActor private static func readOthers() -> [AwakeOther] {
        var copied: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&copied) == kIOReturnSuccess,
              let byPID = copied?.takeRetainedValue() as? [NSNumber: [[String: Any]]]
        else { return [] }
        let assertions = Dictionary(uniqueKeysWithValues: byPID.map { (pid_t($0.key.int32Value), $0.value) })
        // Only processes with an app behind them; this drops daemons such as powerd and coreaudiod.
        var apps: [pid_t: App] = [:]
        for pid in assertions.keys {
            if let app = NSRunningApplication(processIdentifier: pid) {
                apps[pid] = App(bundleID: app.bundleIdentifier, name: app.localizedName)
            }
        }
        return others(assertions: assertions, apps: apps, ownPID: getpid())
    }

    /// One entry per app holding the Mac awake, from what `IOPMCopyAssertionsByProcess` returns.
    /// Processes missing from `apps` are not apps and are left out.
    nonisolated static func others(assertions: [pid_t: [[String: Any]]], apps: [pid_t: App], ownPID: pid_t) -> [AwakeOther] {
        assertions.compactMap { pid, list -> AwakeOther? in
            guard pid != ownPID, let app = apps[pid] else { return nil }
            let starts = list.filter(stopsSleep).map { $0["AssertStartWhen"] as? Date ?? .distantPast }
            guard let since = starts.min() else { return nil }
            let id = app.bundleID ?? "pid-\(pid)"
            let known = app.bundleID.map(AwakeOtherApps.known.contains) ?? false
            // Some names carry an invisible direction mark (WhatsApp does), which would upset sorting.
            let name = app.name?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
            return AwakeOther(id: id, name: name.flatMap { $0.isEmpty ? nil : $0 } ?? id,
                              reason: known ? "Session running" : "Asked the Mac not to sleep", since: since)
        }
        .sorted { a, b in
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
    }

    nonisolated private static func stopsSleep(_ assertion: [String: Any]) -> Bool {
        guard (assertion["AssertLevel"] as? Int ?? 0) > 0 else { return false }
        // Electron asks under the old name and powerd records the current one; either counts.
        let types = [assertion["AssertType"], assertion["AssertionTrueType"]].compactMap { $0 as? String }
        return types.contains(where: sleepTypes.contains)
    }

    // MARK: Programs

    nonisolated private static func readPrograms(_ asked: Set<String>) -> Set<String> {
        var programs: Set<String> = []
        if asked.contains("app.claude"), !NSRunningApplication.runningApplications(withBundleIdentifier: desktopBundleID).isEmpty {
            programs.insert("app.claude")
        }
        if asked.contains(where: { $0.hasPrefix("cli.") }) {
            programs.formUnion(cliPrograms(cliCandidates()))
        }
        return programs.intersection(asked)
    }

    /// Which CLIs the given processes show. `name` is the kernel's short name, `path` the executable.
    nonisolated static func cliPrograms(_ processes: [(name: String, path: String)]) -> Set<String> {
        var found: Set<String> = []
        for process in processes {
            let file = (process.path as NSString).lastPathComponent
            // The native install runs a binary named after its version, kept under versions/.
            // Claude Code inside the desktop app is the same binary named claude, so it counts too.
            // The desktop app itself and its helpers are "Claude" and "Claude Helper", which don't.
            if process.name == "claude" || file == "claude" || process.path.contains("/.local/share/claude/versions/") {
                found.insert("cli.claude")
            }
            if process.name == "codex" || file == "codex" {
                found.insert("cli.codex")
            }
        }
        return found
    }

    /// Whether a process could be one of the CLIs, going by the short name the kernel lists it
    /// under: the start of its executable's file name. The native install's is a version number.
    nonisolated static func mayBeCLI(_ name: String) -> Bool {
        name == "claude" || name == "codex" || name.first.map { ("0"..."9").contains($0) } ?? false
    }

    /// The processes that could be a CLI, as name and executable path. The kernel hands over every
    /// process with its short name in one go; only the few that fit are asked for their path.
    /// Asking all of them took about eight times as long.
    nonisolated static func cliCandidates() -> [(name: String, path: String)] {
        var query: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        let stride = MemoryLayout<kinfo_proc>.stride
        var processes: [kinfo_proc] = []
        var size = 0
        // Processes start between the count and the list, and a list that doesn't fit is refused.
        // An empty answer would let the Mac go, so ask again with more room.
        for room in [64, 512, 4096] {
            guard sysctl(&query, UInt32(query.count), nil, &size, nil, 0) == 0 else { return [] }
            processes = Array(repeating: kinfo_proc(), count: size / stride + room)
            size = processes.count * stride
            if sysctl(&query, UInt32(query.count), &processes, &size, nil, 0) == 0 { break }
            size = 0
        }

        var pathBuffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return processes.prefix(size / stride).compactMap { process in
            let name = withUnsafeBytes(of: process.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let pid = process.kp_proc.p_pid
            guard pid > 0, mayBeCLI(name), proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count)) > 0 else { return nil }
            return (name, String(cString: pathBuffer))
        }
    }
}

/// The one power assertion LobsterOne holds while agents work. It stops idle system sleep only,
/// so the display still dims and sleeps as usual.
@MainActor
private final class AwakeAssertion {
    private var id: IOPMAssertionID?

    func set(_ holding: Bool) {
        if holding, id == nil {
            var newID = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                                     IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                     "Agents are working" as CFString, &newID)
            if result == kIOReturnSuccess { id = newID }
        } else if !holding, let held = id {
            IOPMAssertionRelease(held)
            id = nil
        }
    }
}
