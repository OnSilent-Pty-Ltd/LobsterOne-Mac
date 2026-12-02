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
    /// Which of the watched programs are running: any of "app.claude", "cli.claude", "cli.codex".
    var runningPrograms: @MainActor () -> Set<String>

    @MainActor static let live: AwakeSystem = {
        let assertion = AwakeAssertion()
        return AwakeSystem(
            setHolding: { assertion.set($0) },
            power: { readPower() },
            isHot: { [.serious, .critical].contains(ProcessInfo.processInfo.thermalState) },
            lowPowerMode: { ProcessInfo.processInfo.isLowPowerModeEnabled },
            others: { readOthers() },
            runningPrograms: { readPrograms() }
        )
    }()

    static let desktopBundleID = "com.anthropic.claudefordesktop"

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

    @MainActor private static func readPrograms() -> Set<String> {
        var programs = cliPrograms(processes())
        if !NSRunningApplication.runningApplications(withBundleIdentifier: desktopBundleID).isEmpty {
            programs.insert("app.claude")
        }
        return programs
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

    /// Every process this user can see, as name and executable path.
    private static func processes() -> [(name: String, path: String)] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        // Room for processes started since the count.
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let filled = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard filled > 0 else { return [] }
        var pathBuffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        var nameBuffer = [CChar](repeating: 0, count: 2 * Int(MAXCOMLEN) + 1)
        return pids.prefix(Int(filled)).compactMap { pid in
            guard pid > 0, proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count)) > 0 else { return nil }
            let name = proc_name(pid, &nameBuffer, UInt32(nameBuffer.count)) > 0 ? String(cString: nameBuffer) : ""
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
