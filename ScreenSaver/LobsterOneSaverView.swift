import ScreenSaver
import os

/// Shows the usage figures the menu bar app last wrote to `screensaver.json`, beside a small
/// scene of Garry sorting shells at a pace set by the current token rate. The designs
/// themselves are `SaverStage`, shared with the app's Screensaver page; this view is the host
/// around them: it reads the file, follows the app's live events and decides when to animate.
///
/// It runs inside Apple's sandboxed `legacyScreenSaver` host, which shapes three decisions
/// (the first two observed on macOS 26.3, 15 Nov 2026):
///
///   * Data comes from a file only. The host can read anywhere under the real home
///     directory, so no credentials and no network code are needed here.
///   * The host never calls `stopAnimation` on a full-screen instance, keeps old instances
///     alive across runs, and after we exit it relaunches itself within 200 ms and starts a
///     fresh instance nobody can see. So there is always a copy of this view running off
///     screen. The figures cost almost nothing at any time: one file stat every few seconds
///     and one redraw a minute. Exiting on `willstop` throws away the piled-up instances.
///   * The den scene costs a little CPU (2 to 3% of a core across two displays), so it should
///     not run on the hidden copy. Nothing the host offers says reliably whether a copy is
///     displayed: the window always claims to be visible, `didstart` is not always sent, and
///     Apple's ScreenSaverEngine app can go away while the saver is still on screen (a locked
///     screen). So the rule leans towards animating: a copy animates unless there is a
///     positive reason to think it is hidden. A frozen lobster on screen is a bug; a moving
///     one nobody sees is a small waste. See "Which instance is on screen" below.
@objc(LobsterOneSaverView)
final class LobsterOneSaverView: ScreenSaverView {
    private static let logger = Logger(subsystem: "ai.lobsterone.screensaver", category: "lifecycle")
    private static let willStop = Notification.Name("com.apple.screensaver.willstop")
    private static let didStart = Notification.Name("com.apple.screensaver.didstart")
    private static let didStop = Notification.Name("com.apple.screensaver.didstop")
    /// Apple's host appears to update the screen only when the saver produces a frame, so
    /// Core Animation alone does not make motion smooth there: the saver has to run at the
    /// display's rate while something moves. Static designs drop to two frames a second.
    private static let framesPerSecond = 60
    private static let staticFramesPerSecond = 2
    private static let reloadEverySeconds = 5

    private let fileURL = ScreensaverSnapshot.fileURL(home: ScreensaverSnapshot.realHome)
    private let stage = SaverStage(frame: .zero)
    private var den: DenView { stage.den }
    private var snapshot: ScreensaverSnapshot?
    private var fileModified: Date?
    private var ticks = 0
    private var seconds = 0
    private var lastSecond = Date()
    private var loggedPresentation = false
    private var live = false
    private var created = Date()
    private var loggedCost = false

    // MARK: - Lifecycle

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        animationTimeInterval = 1
        stage.frame = bounds
        stage.autoresizingMask = [.width, .height]
        addSubview(stage)
        reloadIfChanged()
        relayout()
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(hostWillStop), name: Self.willStop, object: nil)
        Self.logger.notice("init preview=\(isPreview, privacy: .public) size=\(Int(frame.width), privacy: .public)x\(Int(frame.height), privacy: .public)")

        created = Date()
        Self.instances.add(self)
        Self.watchHost()
        Self.refreshLiveness()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
    }

    override var hasConfigureSheet: Bool { false }
    override var configureSheet: NSWindow? { nil }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        relayout()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        fitToHost()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        fitToHost()
    }

    /// With two displays the host makes one view per display, each sized for its display,
    /// but does not always put it in that display's window (macOS 26.3, 21 Nov 2026: the
    /// creation order flips between runs). A 1440x2560 view in a 3440x1440 window covered
    /// only the left of the screen. So the view takes the size of whatever it lands in.
    /// Left alone in the System Settings picker, which draws a full-size copy scaled down.
    private func fitToHost() {
        guard !isPreview, !Self.settingsPicker, let container = superview else { return }
        autoresizingMask = [.width, .height]
        let target = container.bounds
        guard target.width > 0, target.height > 0, frame != target else { return }
        Self.logger.notice("resized \(Int(self.frame.width), privacy: .public)x\(Int(self.frame.height), privacy: .public) to fit its window: \(Int(target.width), privacy: .public)x\(Int(target.height), privacy: .public)")
        frame = target
    }

    override func animateOneFrame() {
        ticks += 1
        if Date().timeIntervalSince(lastSecond) >= 1 {
            lastSecond = Date()
            everySecond()
        }

        guard live, !Self.screensAsleep else { return }
        // Logged once on screen: when going live the view often has no window yet.
        if !loggedPresentation, window != nil {
            loggedPresentation = true
            fitToHost()
            logPresentation()
        }
        stage.tick(animationTimeInterval)
    }

    private func everySecond() {
        seconds += 1
        // The live rate is a sliding minute, so it moves every second while events are recent.
        if let last = Self.lastLiveEvent, Date().timeIntervalSince(last) < Self.liveWindow + 61 {
            applySnapshotToDen()
        }
        if seconds % Self.reloadEverySeconds == 0 { reloadIfChanged() }
        if Self.settingsPicker != stage.compact {
            Self.logger.notice("layout: \(Self.settingsPicker ? "compact (System Settings picker)" : "full", privacy: .public)")
            relayout()
            Self.refreshLiveness()
        }
        if live, !loggedCost, let mark = Self.cpuAtSessionLog, Date().timeIntervalSince(mark.at) >= 10 {
            loggedCost = true
            Self.logger.notice("design \(self.stage.style.rawValue, privacy: .public)")
            if let mark = Self.cpuAtSessionLog {
                let wall = Date().timeIntervalSince(mark.at), used = Self.processCPU() - mark.cpu
                Self.logger.notice("process used \(String(format: "%.2f", used), privacy: .public)s CPU in \(String(format: "%.1f", wall), privacy: .public)s showing (\(String(format: "%.1f", used / wall * 100), privacy: .public)%)")
            }
            guard den.drawCount > 0 else { return }
            let each = den.drawSeconds / Double(den.drawCount) * 1000
            Self.logger.notice("den frame \(String(format: "%.2f", each), privacy: .public) ms over \(self.den.drawCount, privacy: .public) frames at \(Int(self.bounds.width), privacy: .public)x\(Int(self.bounds.height), privacy: .public)")
        }
        // Relative times ("updated 3m ago"), staleness and the drift only change with the minute.
        if SaverStage.minute(of: Date()) != stage.laidOutMinute {
            applySnapshotToDen()
            relayout()
        }
    }

    // MARK: - Which instance is on screen

    private static var instances = NSHashTable<LobsterOneSaverView>.weakObjects()
    private static var screensAsleep = false
    private static var watching = false
    /// When the current showing began. Nil while we believe nothing is displayed.
    private static var showingSince: Date?
    private static var engineWasRunning = false
    private static let processStarted = Date()
    private static var cpuAtSessionLog: (cpu: Double, at: Date)?
    /// Model responses announced by the app, newest last, kept for a minute.
    private static var liveEvents: [(at: Date, tokens: Int)] = []
    private static var lastLiveEvent: Date? { liveEvents.last?.at ?? lastPrunedLiveEvent }
    private static var lastPrunedLiveEvent: Date?
    private static var liveEventsThisShowing = 0
    /// How long after the last live event the den keeps trusting live events over the polled
    /// rate. Longer than any gap between responses in a working session.
    private static let liveWindow: TimeInterval = 10 * 60

    /// Written when we exit on dismissal. The host relaunches us within a second and starts a
    /// copy nobody can see; this is how that copy knows to stay still.
    private static let stopMarker = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("lobsterone-saver-stopped")
    private static let bornHidden: Bool = {
        let stopped = (try? FileManager.default.attributesOfItem(atPath: stopMarker.path))?[.modificationDate] as? Date
        return stopped.map { Date().timeIntervalSince($0) < 5 } ?? false
    }()

    private static func processCPU() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
    }

    private static var engineRunning: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.ScreenSaver.Engine").contains { !$0.isTerminated }
    }

    private static func watchHost() {
        guard !watching else { return }
        watching = true
        engineWasRunning = engineRunning
        if !bornHidden || engineWasRunning { begin("process start") } else { logger.notice("born hidden, staying still") }

        let center = DistributedNotificationCenter.default()
        for name in [didStart, Notification.Name("com.apple.screenIsLocked")] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in begin(name.rawValue) }
        }
        // One per model response, from the app's live log watcher (LiveActivityWatcher.swift).
        center.addObserver(forName: Notification.Name("ai.lobsterone.activity"), object: nil, queue: .main) { note in
            let tokens = (note.userInfo?["tokens"] as? Int) ?? 0
            liveEvents.append((Date(), tokens))
            liveEventsThisShowing += 1
            if liveEventsThisShowing == 1, showingSince != nil {
                logger.notice("first live event this showing: \(tokens, privacy: .public) tokens")
            }
            let source = (note.userInfo?["source"] as? String) ?? "claude"
            let kind = (note.userInfo?["kind"] as? String) ?? "answer"
            for view in instances.allObjects where view.live {
                view.stage.liveEvent(tokens: tokens, source: source, kind: kind)
                view.applySnapshotToDen()
            }
        }
        for name in [didStop, willStop, Notification.Name("com.apple.screenIsUnlocked")] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in end(name.rawValue) }
        }

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { _ in screensAsleep = true }
        workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { _ in screensAsleep = false }

        // The engine starting is only visible by looking. Its going away proves nothing.
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            let running = engineRunning
            if running, !engineWasRunning { begin("engine started") }
            engineWasRunning = running
            checkForInput()
        }
    }

    private static func begin(_ reason: String) {
        if showingSince == nil {
            showingSince = Date()
            liveEventsThisShowing = 0
            cpuAtSessionLog = (processCPU(), Date())
            logger.notice("showing (\(reason, privacy: .public))")
        }
        refreshLiveness()
    }

    private static func end(_ reason: String) {
        if showingSince != nil {
            logger.notice("not showing (\(reason, privacy: .public)), \(liveEventsThisShowing, privacy: .public) live events")
        }
        liveEventsThisShowing = 0
        showingSince = nil
        refreshLiveness()
    }

    /// When input began arriving without a break, if it has.
    private static var activeSince: Date?
    /// Someone at the keyboard keeps producing input; a saver still up does not.
    private static let sustainedInput: TimeInterval = 8

    /// A screensaver ends on input (or shows a login panel over itself). If none of the stop
    /// signals arrived, this still settles a copy that is animating unseen. A single event is
    /// not enough: a nudged mouse or a touch of the trackpad registers as input without
    /// dismissing the saver (seen on macOS 26.3), which used to leave the rain to run dry on
    /// screen. Input has to keep coming for a few seconds, as it does once someone is back.
    private static func checkForInput() {
        guard let since = showingSince, instances.allObjects.contains(where: { !$0.isPreview }) else {
            activeSince = nil
            return
        }
        let showing = Date().timeIntervalSince(since)
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        guard showing > 20, idle < 3 else {
            activeSince = nil
            return
        }
        let start = activeSince ?? Date()
        activeSince = start
        if Date().timeIntervalSince(start) >= sustainedInput {
            activeSince = nil
            end("input for \(Int(sustainedInput))s")
        }
    }

    /// Within a showing, the copies the host created for it are the displayed ones, newest
    /// first and never more than one per display; if it created none, it is showing the ones
    /// it already had.
    private static func refreshLiveness() {
        let views = instances.allObjects
        let fullScreen = views.filter { !$0.isPreview }
        let displays = max(NSScreen.screens.count, 1)
        func newest(_ views: [LobsterOneSaverView]) -> [LobsterOneSaverView] {
            Array(views.sorted { $0.created > $1.created }.prefix(displays))
        }
        let fresh = newest(showingSince.map { start in fullScreen.filter { $0.created >= start.addingTimeInterval(-1) } } ?? [])
        let shown = fresh.isEmpty ? newest(fullScreen) : fresh
        for view in views {
            if view.isPreview {
                // The thumbnail in System Settings, or a test harness.
                view.setLive(true, "preview")
            } else if showingSince == nil, settingsPicker, newest(fullScreen).contains(view) {
                // The picker's thumbnail is a full-size copy; it is on screen while System
                // Settings is open, and costs nothing once it quits.
                view.setLive(true, "System Settings picker")
            } else if showingSince == nil {
                view.setLive(false, "not showing")
            } else {
                view.setLive(shown.contains(view), shown.contains(view) ? "showing" : "spare copy")
            }
        }
    }

    /// The host calls this on copies it is about to display, including ones it made earlier.
    override func startAnimation() {
        super.startAnimation()
        guard !isPreview else { return }
        // The unseen copy made right after a dismissal gets this call too.
        if Self.bornHidden, Date().timeIntervalSince(Self.processStarted) < 5 { return }
        Self.begin("startAnimation")
    }

    private func setLive(_ value: Bool, _ reason: String) {
        guard value != live else { return }
        live = value
        applyFrameRate()
        Self.logger.notice("live=\(value, privacy: .public) (\(reason, privacy: .public))")
        loggedPresentation = false
    }

    /// A hidden instance only needs to notice a new snapshot; once a second is plenty.
    private func applyFrameRate() {
        animationTimeInterval = !live ? 1 : 1 / Double(stage.movesConstantly ? Self.framesPerSecond : Self.staticFramesPerSecond)
    }

    /// How the host shows us, to diagnose motion problems on other macOS versions.
    private func logPresentation() {
        let window = self.window
        let fps = window?.screen?.maximumFramesPerSecond ?? 0
        let screen = window?.screen?.frame.size ?? .zero
        Self.logger.notice("presented in \(window.map { String(describing: type(of: $0)) } ?? "no window", privacy: .public) at \(Int(self.bounds.width), privacy: .public)x\(Int(self.bounds.height), privacy: .public) on a \(Int(screen.width), privacy: .public)x\(Int(screen.height), privacy: .public) screen, screen max \(fps, privacy: .public) fps, layer-backed \(self.layer != nil, privacy: .public), interval \(String(format: "%.3f", self.animationTimeInterval), privacy: .public)s")
    }

    @objc private func hostWillStop() {
        // The System Settings preview shares this notification; leave that process alone.
        guard !isPreview else { return }
        try? Data().write(to: Self.stopMarker)
        Self.logger.notice("willstop, exiting to release stale instances")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }
    }

    // MARK: - Data

    private func reloadIfChanged() {
        let modified = (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.modificationDate] as? Date
        guard modified != fileModified else { return }
        fileModified = modified

        if modified == nil {
            snapshot = nil
        } else if let data = try? Data(contentsOf: fileURL), let decoded = ScreensaverSnapshot.decode(data) {
            snapshot = decoded
        } else {
            // Unreadable, or written by a newer app than this screensaver understands.
            Self.logger.error("snapshot at \(self.fileURL.path, privacy: .public) could not be read")
            snapshot = nil
        }
        let style = stage.style
        stage.compact = Self.settingsPicker
        stage.show(snapshot: snapshot)
        if stage.style != style {
            applyFrameRate()
            Self.logger.notice("design: \(self.stage.style.rawValue, privacy: .public)")
        }
        applySnapshotToDen()
    }

    /// The rate is only trusted while the snapshot is fresh; an old figure would keep Garry
    /// busy for hours after the work stopped.
    private func applySnapshotToDen() {
        let now = Date()
        var rate = 0.0
        let live: Bool
        if let last = Self.lastLiveEvent, now.timeIntervalSince(last) < Self.liveWindow {
            // Live: tokens in responses over the last minute.
            live = true
            if let newest = Self.liveEvents.last?.at { Self.lastPrunedLiveEvent = newest }
            Self.liveEvents.removeAll { now.timeIntervalSince($0.at) > 60 }
            rate = Double(Self.liveEvents.reduce(0) { $0 + $1.tokens })
            // A response with no counted tokens is still activity.
            if rate == 0, !Self.liveEvents.isEmpty { rate = 1 }
        } else {
            live = false
            if let snapshot, !snapshot.isOffline, now.timeIntervalSince(snapshot.updatedAt) <= SaverStage.staleAfter {
                rate = max(snapshot.tokensPerMinute, 0)
            }
        }
        stage.show(rate: rate, live: live)
    }

    // MARK: - Layout

    /// System Settings' picker shows a copy drawn at full display size and scaled into a small
    /// box, and that copy is not flagged as a preview (macOS 26.3: the flagged one gets a zero
    /// size). What sets the picker apart is that Apple's ScreenSaverEngine app is not running
    /// while System Settings is. Re-checked every second, so a real screensaver starting
    /// switches straight to the full layout.
    private static var settingsPicker: Bool {
        guard Bundle.main.bundleIdentifier == "com.apple.ScreenSaver.Engine.legacyScreenSaver" else { return false }
        return !engineRunning
            && NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").contains { !$0.isTerminated }
    }

    /// Lays the design out for this view's size, compact in System Settings' picker.
    private func relayout() {
        stage.compact = Self.settingsPicker
        stage.frame = bounds
        stage.relayout()
    }
}
