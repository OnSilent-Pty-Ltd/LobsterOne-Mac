import AppKit
import SwiftUI

/// Made-up figures for the Screensaver page's preview, so it never shows anyone's real usage.
/// The same numbers drew the stills in Resources/ScreensaverStyles.
enum ScreensaverSample {
    static func snapshot(_ style: ScreensaverStyle, now: Date = Date()) -> ScreensaverSnapshot {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let tokens = [1_310_000, 2_620_000, 1_770_000, 3_390_000, 2_430_000, 540_000, 2_180_000]
        let days = tokens.enumerated().map { index, value in
            ScreensaverSnapshot.Day(date: formatter.string(from: now.addingTimeInterval(Double(index - 6) * 86_400)), tokens: value)
        }
        let board = ScreensaverSnapshot.Leaderboard(
            metric: "lines shipped", fetchedAt: now, yourRank: 3, yourValue: 3561, totalUsers: 48,
            entries: [
                .init(rank: 1, name: "ferris", value: 4812, isYou: false),
                .init(rank: 2, name: "tidepool", value: 3977, isYou: false),
                .init(rank: 3, name: "you", value: 3561, isYou: true),
                .init(rank: 4, name: "brine", value: 2940, isYou: false),
                .init(rank: 5, name: "nautilus", value: 2210, isYou: false),
                .init(rank: 6, name: "coral", value: 1785, isYou: false),
                .init(rank: 7, name: "pebble", value: 1402, isYou: false),
            ])
        return ScreensaverSnapshot(
            updatedAt: now.addingTimeInterval(-20), tokens: 482_316, percentUsed: 41, isRealQuota: true,
            plan: "Max 5x", isOffline: false, tokensPerMinute: 10_400,
            resetsAt: now.addingTimeInterval(2 * 3600 + 13 * 60 + 30), sevenDay: days, style: style,
            sources: [.init(name: "Claude Code", tokens: 390_676), .init(name: "Codex", tokens: 91_640)],
            leaderboard: board)
    }

    /// Model responses played in a loop, standing in for the app's live events.
    static let responses: [(tokens: Int, source: String, kind: String)] = [
        (1223, "claude", "answer"), (640, "claude", "tool"), (2210, "codex", "answer"), (380, "claude", "edit"),
        (1800, "claude", "answer"), (950, "claude", "tool"), (520, "codex", "edit"), (2400, "claude", "answer"),
    ]
}

/// One screensaver design, moving, drawn by the screensaver's own code (`SaverStage`) at a
/// MacBook's 1440 x 900 and scaled down to fit. It runs only while its window is on screen
/// and not covered, and stops for good once it leaves the window.
///
/// The screensaver produces frames at the display's rate because Apple's host needs it to;
/// here AppKit composites on its own, so the scene steps 15 times a second and Core Animation
/// smooths the den's movement in between, and the rain's falls run on the GPU anyway.
final class SaverPreviewView: NSView {
    static let nativeSize = NSSize(width: 1440, height: 900)
    private static let stepsPerSecond = 15.0

    private let style: ScreensaverStyle
    private let scaler = NSView()
    private let stage = SaverStage(frame: NSRect(origin: .zero, size: SaverPreviewView.nativeSize))
    private var timer: Timer?
    private var nextResponse = 0
    private var nextResponseAt = Date()
    private weak var observedWindow: NSWindow?
    /// Tests render it in a window placed off screen, which never counts as visible.
    var runsOffScreen = false { didSet { updateRunning() } }

    /// False if the screensaver's art is missing from the app bundle; show the still instead.
    static var available: Bool {
        SaverAssets.sprite("den") != nil && SaverAssets.sprite("garry-idle") != nil
    }

    init(style: ScreensaverStyle, cornerRadius: CGFloat) {
        self.style = style
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.masksToBounds = true
        layer?.backgroundColor = SaverPalette.background.cgColor
        addSubview(scaler)
        scaler.addSubview(stage)
        setAccessibilityElement(false)

        stage.show(snapshot: ScreensaverSample.snapshot(style))
        stage.show(rate: ScreensaverSample.snapshot(style).tokensPerMinute, live: true)
        // A few responses already in, settled for a few seconds, so the first frame is not an
        // empty dashboard feed or a den with shells still in the air.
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
            stage.show(snapshot: ScreensaverSample.snapshot(style, now: now))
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

/// The live design for SwiftUI. Made anew for each design (the slideshow gives each its own id).
struct LiveScreensaver: NSViewRepresentable {
    let style: ScreensaverStyle
    var cornerRadius: CGFloat = 0

    func makeNSView(context: Context) -> SaverPreviewView {
        SaverPreviewView(style: style, cornerRadius: cornerRadius)
    }

    func updateNSView(_ view: SaverPreviewView, context: Context) {}
}
