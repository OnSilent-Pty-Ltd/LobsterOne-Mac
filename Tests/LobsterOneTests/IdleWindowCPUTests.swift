import AppKit
import SwiftUI
import XCTest
@testable import LobsterOne

/// Measures what the app's own window and popover cost while they are open, covered, minimised and
/// closed. Sample data only. Runs only when IDLE_CPU is set, to the seconds to measure each state
/// for. IDLE_CASE names the one page to measure, a process each, so one page's closed window cannot
/// count towards the next one's figures. It prints CPU time as a share of one core and the
/// instructions run or, with IDLE_LAYERS set, how often the picture changes; counting that costs CPU
/// itself.
///
/// Set HOME and CFFIXED_USER_HOME to an empty folder, so nothing here can reach the real settings.
/// Windows sit on the last few points of the screen's right edge, so they count as on screen. While
/// the Mac is locked macOS calls every window covered; with IDLE_LOCKED set the test says itself
/// which ones are, and only that one signal is made up.
@MainActor
final class IdleWindowCPUTests: XCTestCase {
    private var seconds = 0.0
    private var chosen = ""
    private var covered = false

    override func setUp() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let seconds = environment["IDLE_CPU"].flatMap(Double.init) else { throw XCTSkip("IDLE_CPU not set") }
        self.seconds = seconds
        chosen = environment["IDLE_CASE"] ?? "glow"
        _ = NSApplication.shared
        _ = BrandFonts.registered
        if environment["IDLE_LOCKED"] != nil {
            WindowSightView.canBeSeen = { [weak self] in $0.isVisible && self?.covered == false }
        }
    }

    override func tearDown() async throws {
        WindowSightView.canBeSeen = { $0.isVisible && $0.occlusionState.contains(.visible) }
    }

    func testWindow() throws {
        let cases: [String: (ShellPlace, AwakeHold)] = [
            "glow": (.awake(.overview), .agents), "still": (.awake(.overview), .none),
            "leaderboard": (.leaderboard, .none), "cleanup": (.cleanUp(.items(.scratch)), .none),
        ]
        guard let (place, hold) = cases[chosen] else { throw XCTSkip("not a window case") }
        note("no window", nil)
        let shell = AppShellWindow()
        let parts = Self.parts(hold: hold)
        shell.parts = { parts }
        shell.show(place)
        let window = try XCTUnwrap(NSApp.windows.first { $0.title == "LobsterOne" && $0.isVisible })
        let content = window.contentView
        park(window)
        note("open", content, window)
        let cover = cover(window)
        told(true, window)
        note("covered", content, window)
        cover.orderOut(nil)
        told(false, window)
        window.miniaturize(nil)
        note("minimised", content, window)
        window.deminiaturize(nil)
        park(window)
        note("back", content, window)
        window.close()
        note("closed", content, window)
        shell.show(place)
        if let window = NSApp.windows.first(where: { $0.title == "LobsterOne" && $0.isVisible }) {
            park(window)
            note("reopened", window.contentView, window)
        }
    }

    func testPopover() throws {
        guard ["popover-loading", "popover-still"].contains(chosen) else { throw XCTSkip("not a popover case") }
        let controller = Self.controller(waiting: chosen == "popover-loading")
        if chosen == "popover-still" {
            Task { await controller.diskMonitor.refresh() }
            spin(8)
        }
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.animates = true
        popover.delegate = controller
        let host = NSHostingController(rootView: PopoverRoot(controller: controller))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        let anchor = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 20, height: 20), styleMask: .borderless, backing: .buffered, defer: false)
        anchor.isReleasedWhenClosed = false
        anchor.contentView = NSView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        park(anchor)
        for name in ["open", "opened again"] {
            popover.show(relativeTo: anchor.contentView!.bounds, of: anchor.contentView!, preferredEdge: .minY)
            if let window = host.view.window { park(window) }
            note(name, host.view, host.view.window)
            popover.close()
            note("closed", host.view, host.view.window)
        }
    }

    /// Settings, Tools asks the backend every 20 s while a cloud key waits for its first usage.
    /// How often it asks while the window is open, minimised and closed, over 45 s each.
    func testCloudPolling() throws {
        guard chosen == "polling" else { throw XCTSkip("not the polling case") }
        let shell = AppShellWindow()
        var parts = Self.parts()
        var asked = 0
        let waiting = try JSONDecoder().decode(Instance.self, from: Data(#"{"id":"cloud","label":"Claude Code cloud"}"#.utf8))
        parts.makeSettings = { [settings = parts.settingsRouter] in
            var view = SettingsView(router: settings, sourceStatuses: [], onDisconnect: { _ in }, onAddTool: { _ in }, onRefreshSources: { [] })
            view.embedded = true
            view.onMakeCloudKey = { "made up" }
            view.onLoadInstances = { asked += 1; return [waiting] }
            return view
        }
        shell.parts = { parts }
        shell.show(.settings(.tools))
        let window = try XCTUnwrap(NSApp.windows.first { $0.title == "LobsterOne" && $0.isVisible })
        park(window)
        for state in ["open", "minimised", "back", "closed"] {
            switch state {
            case "minimised": window.miniaturize(nil)
            case "back": window.deminiaturize(nil)
            case "closed": window.close()
            default: break
            }
            let before = asked
            spin(45)
            print("IDLE | polling | \(state) | asked \(asked - before) times in 45 s")
        }
    }

    // MARK: - Sample parts

    static func parts(hold: AwakeHold = .none) -> ShellParts {
        let controller = controller(waiting: true)
        let settings = SettingsRouter()
        return ShellParts(dashboard: controller.dashboard, awake: AwakeModel(hold: hold), disk: controller.diskMonitor,
                          team: controller.teamMonitor, calendar: controller.calendarMonitor, crewEnabled: true, settingsRouter: settings,
                          makeSettings: { SettingsView(router: settings, sourceStatuses: [], onDisconnect: { _ in }, onAddTool: { _ in }, onRefreshSources: { [] }) },
                          signIn: {})
    }

    private static func controller(waiting: Bool) -> StatusBarController {
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("idle-\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "idle-\(UUID().uuidString)")!
        let disk = DiskMonitor(worktrees: WorktreeMonitor(claudeDirectory: empty, git: nil, defaults: defaults), claudeDirectory: empty)
        if waiting { disk.showAsLooking() }
        let controller = StatusBarController(
            dashboard: DashboardService(today: nil, burn: nil, state: .loading),
            teamMonitor: TeamMonitor(scan: { TeamSnapshot(scannedAt: $0, members: []) }), diskMonitor: disk, inbox: InboxService(items: []))
        controller.awaitingFirstPoll = waiting
        return controller
    }

    // MARK: - Measuring

    /// All but a sliver of the window is off the right edge of the screen, above everything else there.
    private func park(_ window: NSWindow) {
        guard let screen = NSScreen.main else { return }
        window.level = .floating
        window.setFrameOrigin(CGPoint(x: screen.frame.maxX - 6, y: screen.frame.midY - window.frame.height / 2))
        window.orderFrontRegardless()
    }

    private func cover(_ window: NSWindow) -> NSWindow {
        let cover = NSWindow(contentRect: window.frame.insetBy(dx: -4, dy: -4), styleMask: .borderless, backing: .buffered, defer: false)
        cover.isReleasedWhenClosed = false
        cover.backgroundColor = .black
        cover.isOpaque = true
        cover.level = .statusBar
        cover.orderFrontRegardless()
        return cover
    }

    private func told(_ covered: Bool, _ window: NSWindow) {
        self.covered = covered
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
    }

    private func note(_ name: String, _ view: NSView?, _ window: NSWindow? = nil) {
        spin(2)
        let shown = window.map { "\($0.isVisible ? "visible" : "not visible")\($0.occlusionState.contains(.visible) ? "" : ", occluded")" } ?? "-"
        guard ProcessInfo.processInfo.environment["IDLE_LAYERS"] != nil else {
            let (before, clock) = (Self.spent(), Date())
            spin(seconds)
            let (after, passed) = (Self.spent(), Date().timeIntervalSince(clock))
            let share = String(format: "%.2f", (after.seconds - before.seconds) / passed * 100)
            let instructions = String(format: "%.1f", Double(after.instructions - before.instructions) / passed / 1e6)
            return print("IDLE | \(chosen) | \(name) | \(shown) | cpu \(share)% | \(instructions) million instructions a second")
        }
        guard let view else { return }
        var (count, last) = (0, 0)
        let timer = Timer(timeInterval: 0.004, repeats: true) { _ in
            MainActor.assumeIsolated {
                let now = view.layer.map(Self.look) ?? 0
                if now != last { (count, last) = (count + 1, now) }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        let start = Date()
        spin(seconds)
        timer.invalidate()
        let changes = Double(max(0, count - 1)) / Date().timeIntervalSince(start)
        print("IDLE | \(chosen) | \(name) | \(shown) | picture changes \(String(format: "%.1f", changes)) times a second")
    }

    /// Runs the app for a while. It has to be the app's own loop: under a loop that only fetches
    /// events, SwiftUI's frames are not held to the display's rate and cost many times too much.
    private func spin(_ seconds: Double) {
        let timer = Timer(timeInterval: seconds, repeats: false) { _ in
            MainActor.assumeIsolated {
                NSApp.stop(nil)
                // `stop` takes effect after the next event.
                NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                   context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: true)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        NSApp.run()
    }

    /// CPU time and instructions this process has used. On a busy Mac the time swings for the same
    /// work; the instructions hardly move.
    private static func spent() -> (seconds: Double, instructions: UInt64) {
        var usage = rusage_info_v4()
        _ = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        var time = rusage()
        getrusage(RUSAGE_SELF, &time)
        let seconds = Double(time.ru_utime.tv_sec + time.ru_stime.tv_sec) + Double(time.ru_utime.tv_usec + time.ru_stime.tv_usec) / 1e6
        return (seconds, usage.ri_instructions)
    }

    /// One number for how a tree of layers looks now.
    static func look(_ layer: CALayer) -> Int {
        var hasher = Hasher()
        func add(_ layer: CALayer) {
            let shown = layer.presentation() ?? layer
            hasher.combine(shown.opacity)
            hasher.combine(shown.transform.m11)
            hasher.combine(shown.position.x)
            hasher.combine(shown.bounds.width)
            if let contents = layer.contents { hasher.combine(ObjectIdentifier(contents as AnyObject)) }
            layer.sublayers?.forEach(add)
        }
        add(layer)
        return hasher.finalize()
    }
}
