import AppKit
import SwiftUI

/// Made-up figures for the Screensaver page's preview, so it never shows anyone's real usage.
/// The same numbers drew the stills in Resources/ScreensaverStyles.
enum ScreensaverSample {
    static func snapshot(_ style: ScreensaverStyle, snow: ScreensaverSnow = .off, now: Date = Date()) -> ScreensaverSnapshot {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let tokens = [1_310_000, 2_620_000, 1_770_000, 3_390_000, 2_430_000, 540_000, 2_180_000]
        let days = tokens.enumerated().map { index, value in
            ScreensaverSnapshot.Day(date: formatter.string(from: now.addingTimeInterval(Double(index - 6) * 86_400)), tokens: value)
        }
        func board(_ key: String, _ rows: [(String, Double)], you: Int) -> ScreensaverSnapshot.Leaderboard {
            ScreensaverSnapshot.Leaderboard(
                metric: key, key: key, fetchedAt: now, yourRank: you, yourValue: rows[you - 1].1, totalUsers: 48,
                entries: rows.enumerated().map { .init(rank: $0.offset + 1, name: $0.element.0, value: $0.element.1, isYou: $0.offset + 1 == you) })
        }
        let boards = [
            board("lines_net", [("ferris", 4812), ("tidepool", 3977), ("you", 3561), ("brine", 2940), ("nautilus", 2210),
                                ("coral", 1785), ("pebble", 1402), ("kelp", 980)], you: 3),
            board("prs", [("tidepool", 9), ("you", 7), ("ferris", 6), ("coral", 4), ("brine", 4), ("pebble", 3),
                          ("nautilus", 2), ("kelp", 1)], you: 2),
            board("active_seconds", [("brine", 22_380), ("ferris", 20_100), ("tidepool", 18_420), ("coral", 16_260),
                                     ("you", 15_840), ("nautilus", 12_000), ("pebble", 9_360), ("kelp", 5_400)], you: 5),
        ]
        var snapshot = ScreensaverSnapshot(
            updatedAt: now.addingTimeInterval(-20), tokens: 482_316, percentUsed: 41, isRealQuota: true,
            plan: "Max 5x", isOffline: false, tokensPerMinute: 10_400,
            resetsAt: now.addingTimeInterval(2 * 3600 + 13 * 60 + 30), sevenDay: days, style: style, snow: snow)
        if style.showsLeaderboard {
            snapshot.leaderboards = boards
            snapshot.leaderboard = boards.first
        }
        return snapshot
    }

    /// Model responses played in a loop, standing in for the app's live events.
    static let responses: [(tokens: Int, source: String, kind: String)] = [
        (1223, "claude", "answer"), (640, "claude", "tool"), (2210, "codex", "answer"), (380, "claude", "edit"),
        (1800, "claude", "answer"), (950, "claude", "tool"), (520, "codex", "edit"), (2400, "claude", "answer"),
    ]
}

/// The screensaver, moving, drawn by its own code (`SaverStage`) at a
/// MacBook's 1440 x 900 and scaled down to fit. It runs only while its window is on screen
/// and not covered, and stops for good once it leaves the window.
///
/// The screensaver produces frames at the display's rate because Apple's host needs it to;
/// here AppKit composites on its own, so it steps 15 times a second; the falls and flips run
/// on the GPU anyway.
final class SaverPreviewView: NSView {
    static let nativeSize = NSSize(width: 1440, height: 900)
    private static let stepsPerSecond = 15.0

    private let style: ScreensaverStyle
    private let snow: ScreensaverSnow
    private let scaler = NSView()
    private let stage = SaverStage(frame: NSRect(origin: .zero, size: SaverPreviewView.nativeSize))
    private var timer: Timer?
    private var nextResponse = 0
    private var nextResponseAt = Date()
    private weak var observedWindow: NSWindow?
    /// Tests render it in a window placed off screen, which never counts as visible.
    var runsOffScreen = false { didSet { updateRunning() } }

    /// False if the screensaver's typefaces are missing from the app bundle; show the still instead.
    static var available: Bool {
        SaverAssets.font("JetBrainsMono") != nil
    }

    init(style: ScreensaverStyle, snow: ScreensaverSnow, cornerRadius: CGFloat) {
        self.style = style
        self.snow = snow
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.masksToBounds = true
        layer?.backgroundColor = SaverPalette.background.cgColor
        addSubview(scaler)
        scaler.addSubview(stage)
        setAccessibilityElement(false)

        let sample = ScreensaverSample.snapshot(style, snow: snow)
        stage.show(snapshot: sample)
        stage.show(rate: sample.tokensPerMinute, live: true)
        // A few responses already in, so the first frame is not an empty sky.
        for _ in 0..<3 { playResponse() }
        for _ in 0..<Int(3 * Self.stepsPerSecond) { stage.tick(1 / Self.stepsPerSecond) }
    }

    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    /// Clicks and hovers belong to the slideshow around it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        fit()
    }

    /// Fills the view at the native size, cropping the longer side if the shape is off.
    private func fit() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let native = Self.nativeSize
        let scale = max(bounds.width / native.width, bounds.height / native.height)
        scaler.frame = bounds
        scaler.setBoundsSize(NSSize(width: bounds.width / scale, height: bounds.height / scale))
        stage.setFrameOrigin(NSPoint(x: scaler.bounds.minX + (scaler.bounds.width - native.width) / 2,
                                     y: scaler.bounds.minY + (scaler.bounds.height - native.height) / 2))
    }

    // MARK: - Running only while seen

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observedWindow {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: observedWindow)
        }
        observedWindow = window
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(occlusionChanged),
                                                   name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        updateRunning()
    }

    override func viewDidHide() {
        super.viewDidHide()
        updateRunning()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updateRunning()
    }

    @objc private func occlusionChanged() {
        updateRunning()
    }

    private var shouldRun: Bool {
        guard let window, window.isVisible, !isHiddenOrHasHiddenAncestor else { return false }
        return runsOffScreen || window.occlusionState.contains(.visible)
    }

    private func updateRunning() {
        if shouldRun {
            guard timer == nil else { return }
            let timer = Timer(timeInterval: 1 / Self.stepsPerSecond, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self else { return timer.invalidate() }
                    self.step()
                }
            }
            // Tolerance lets macOS line the wake-ups up with others; the steps stay even.
            timer.tolerance = 0.2 / Self.stepsPerSecond
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    private func step() {
        let now = Date()
        if now >= nextResponseAt { playResponse(now) }
        // As in the screensaver: the design drifts a little each minute, and "updated" and
        // "resets in" stay current.
        if SaverStage.minute(of: now) != stage.laidOutMinute {
            stage.show(snapshot: ScreensaverSample.snapshot(style, snow: snow, now: now))
            stage.relayout()
        }
        stage.tick(1 / Self.stepsPerSecond, glide: true)
    }

    private func playResponse(_ now: Date = Date()) {
        let response = ScreensaverSample.responses[nextResponse % ScreensaverSample.responses.count]
        nextResponse += 1
        stage.liveEvent(tokens: response.tokens, source: response.source, kind: response.kind)
        nextResponseAt = now.addingTimeInterval(.random(in: 2.5...4.5))
    }
}

/// The live screensaver for SwiftUI. Made anew for each choice (the page gives each its own id).
struct LiveScreensaver: NSViewRepresentable {
    let style: ScreensaverStyle
    let snow: ScreensaverSnow
    var cornerRadius: CGFloat = 0

    func makeNSView(context: Context) -> SaverPreviewView {
        SaverPreviewView(style: style, snow: snow, cornerRadius: cornerRadius)
    }

    func updateNSView(_ view: SaverPreviewView, context: Context) {}
}
