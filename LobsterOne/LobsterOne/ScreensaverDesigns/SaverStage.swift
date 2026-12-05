import AppKit
import CoreText

/// Everything a screensaver design shows, without the host around it: the figures beside
/// Garry's den, or one of the full-screen designs, picked by the snapshot's style.
///
/// Compiled into two places. `ScreenSaver/build.sh` builds it into the screensaver, where
/// `LobsterOneSaverView` reads the snapshot file, follows the host's lifecycle and the app's
/// live events, and passes them in here. The app builds it too, so the Screensaver page can
/// show each design moving, fed with sample figures. Nothing in this folder reads files,
/// listens for notifications or keeps time on its own: the host decides all of that.
final class SaverStage: NSView {
    /// The app polls every 5 to 15 minutes. Past this, say so on screen.
    static let staleAfter: TimeInterval = 45 * 60

    let den = DenView(frame: .zero)
    /// The design named in the snapshot. Anything but the den is a full-screen view.
    private(set) var style: ScreensaverStyle = .den
    private(set) var altView: (NSView & SaverStyleView)?
    private var snapshot: ScreensaverSnapshot?
    private(set) var laidOutMinute = -1
    private var layout = Layout(unit: 1, statsLeft: 0, statsTop: 0, den: .zero)
    /// The thumbnail-sized layout, for System Settings' picker. Set by the host.
    var compact = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        SaverFonts.register()
        addSubview(den)
    }

    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override var isOpaque: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        relayout()
    }

    /// True while the design moves all the time (the den and the rain), so the host should
    /// produce frames at the display's rate; the others only change when the figures do.
    var movesConstantly: Bool { altView == nil || altView is MatrixStyleView }

    // MARK: - Feeding it

    /// New figures. Switches design when the snapshot names another one.
    func show(snapshot: ScreensaverSnapshot?) {
        self.snapshot = snapshot
        applyStyle()
        needsDisplay = true
    }

    /// The current token rate, and whether it comes from live events rather than the
    /// snapshot. Cheap to call every second.
    func show(rate: Double, live: Bool) {
        den.scene.liveMode = live
        den.scene.tokensPerMinute = rate
        if snapshot == nil, !live {
            den.caption = ""
        } else if rate > 0 {
            den.caption = "\(SevenDayBurn.formatTokens(Int(rate))) TOK/MIN\(live ? "  ·  LIVE" : "")"
        } else {
            den.caption = "QUIET RIGHT NOW"
        }
        altView?.update(snapshot: snapshot, rate: rate, live: live)
        den.render()
    }

    /// One model response. `kind` is "answer", "tool" or "edit".
    func liveEvent(tokens: Int, source: String, kind: String) {
        if let altView {
            altView.liveEvent(tokens: tokens, source: source, kind: kind)
        } else {
            den.scene.drop()
        }
    }

    /// Moves the design on by `dt` seconds. `glide` lets Core Animation smooth the den's
    /// movement over the step, for hosts that step less often than the display refreshes.
    func tick(_ dt: TimeInterval, glide: Bool = false) {
        if let altView {
            altView.tick()
            return
        }
        guard den.scene.isAnimating else { return }
        den.scene.step(dt)
        den.render(animated: glide)
    }

    private func applyStyle() {
        let wanted = snapshot?.style ?? .standard
        guard wanted != style else { return }
        style = wanted
        altView?.removeFromSuperview()
        switch wanted {
        case .den: altView = nil
        case .dashboard: altView = DashboardStyleView(frame: bounds)
        case .leaderboard: altView = LeaderboardStyleView(frame: bounds)
        case .matrix: altView = MatrixStyleView(frame: bounds)
        }
        if let altView { addSubview(altView) }
        den.isHidden = altView != nil
        relayout()
    }

    static func minute(of date: Date) -> Int {
        Int(date.timeIntervalSinceReferenceDate / 60)
    }

    // MARK: - Layout

    /// Everything is measured in units; `unit` converts to points for this screen.
    private struct Layout {
        var unit: CGFloat
        var statsLeft: CGFloat
        var statsTop: CGFloat
        var den: NSRect
        /// The thumbnail-sized preview in System Settings: headline and den only.
        var compact = false
    }

    private static let statsSize = CGSize(width: 760, height: 650)
    /// Below this width the full layout's text is too small to read.
    private static let compactBelow: CGFloat = 600

    /// Wide screens put the den to the right of the figures; tall or squarish ones put it
    /// underneath. Either way the unit shrinks until everything fits.
    func relayout() {
        let width = bounds.width, height = bounds.height
        guard width > 0, height > 0 else { return }
        laidOutMinute = Self.minute(of: Date())

        if let altView {
            // Shift the whole design a little each minute so nothing sits on the same pixels.
            let unit = min(height / 900, width / 1500)
            let drift = CGPoint(x: sin(Double(laidOutMinute) / 7) * 24 * unit, y: cos(Double(laidOutMinute) / 11) * 18 * unit)
            altView.frame = bounds.offsetBy(dx: drift.x, dy: drift.y).integral
            altView.needsDisplay = true
            needsDisplay = true
            return
        }

        let stats = Self.statsSize
        let denAspect = DenScene.size.height / DenScene.size.width
        var result: Layout

        if width < Self.compactBelow || compact {
            // Headline across the top, the den as large as fits underneath. No drift: this is
            // only ever a preview.
            let margin = width * 0.06
            let denAspect = DenScene.size.height / DenScene.size.width
            let denWidth = min(width - 2 * margin, height * 0.52 / denAspect)
            let denHeight = denWidth * denAspect
            layout = Layout(unit: height / 900, statsLeft: margin, statsTop: height - margin * 0.8,
                            den: NSRect(x: (width - denWidth) / 2, y: 0, width: denWidth, height: denHeight).integral,
                            compact: true)
            den.unit = layout.unit
            den.showsCaption = false
            den.frame = layout.den
            den.render()
            needsDisplay = true
            return
        }
        den.showsCaption = true

        if width / height >= 1.45 {
            let gap: CGFloat = 70, margin: CGFloat = 110, minimumDen: CGFloat = 620
            let unit = min(height / 900, width * 0.88 / (stats.width + gap + minimumDen))
            let regionLeft = (margin + stats.width + gap) * unit
            let regionWidth = width - margin * unit - regionLeft
            let denWidth = min(regionWidth, DenScene.size.width * unit, height * 0.6 / denAspect)
            result = Layout(
                unit: unit,
                statsLeft: margin * unit,
                statsTop: height / 2 + stats.height / 2 * unit,
                den: NSRect(x: regionLeft + (regionWidth - denWidth) / 2,
                            y: height / 2 - denWidth * denAspect / 2,
                            width: denWidth, height: denWidth * denAspect))
        } else {
            let gap: CGFloat = 60
            let denUnits = CGSize(width: stats.width, height: stats.width * denAspect)
            let totalHeight = stats.height + gap + denUnits.height
            let unit = min(width * 0.84 / stats.width, height / (totalHeight + 180))
            let left = (width - stats.width * unit) / 2
            let top = height / 2 + totalHeight / 2 * unit
            result = Layout(
                unit: unit,
                statsLeft: left,
                statsTop: top,
                den: NSRect(x: left, y: top - totalHeight * unit,
                            width: denUnits.width * unit, height: denUnits.height * unit))
        }

        // Nudge everything once a minute so nothing sits on the same pixels for hours.
        let drift = CGPoint(x: sin(Double(laidOutMinute) / 7) * 30 * result.unit,
                            y: cos(Double(laidOutMinute) / 11) * 24 * result.unit)
        result.statsLeft += drift.x
        result.statsTop += drift.y
        result.den = result.den.offsetBy(dx: drift.x, dy: drift.y).integral

        layout = result
        den.unit = result.unit
        den.frame = result.den
        den.render()
        needsDisplay = true
    }

    // MARK: - Drawing

    override func draw(_ rect: NSRect) {
        let now = Date()

        SaverPalette.background.setFill()
        bounds.fill()
        guard altView == nil else { return }

        if layout.compact {
            drawCompact()
            return
        }

        let scale = layout.unit
        var pen = Pen(x: layout.statsLeft, y: layout.statsTop, scale: scale)

        pen.text("LOBSTERONE", SaverFonts.mono(13 * scale, .medium), SaverPalette.brand, kern: 2.4 * scale)
        pen.space(34)

        guard let snapshot else {
            pen.text("Nothing to show yet", SaverFonts.sans(72 * scale, .light), SaverPalette.secondary)
            pen.space(22)
            pen.text("Open LobsterOne in the menu bar", SaverFonts.mono(15 * scale), SaverPalette.tertiary)
            pen.space(6)
            pen.text("and your usage appears here.", SaverFonts.mono(15 * scale), SaverPalette.tertiary)
            return
        }

        let age = now.timeIntervalSince(snapshot.updatedAt)
        let isStale = age > Self.staleAfter

        // The headline shrinks to fit rather than run off a narrow screen.
        let figure = snapshot.tokens.formatted(.number.grouping(.automatic))
        var figureFont = SaverFonts.sans(168 * scale, .light)
        let figureWidth = NSAttributedString(string: figure, attributes: [.font: figureFont]).size().width
        let available = Self.statsSize.width * scale
        if figureWidth > available {
            figureFont = SaverFonts.sans(168 * scale * available / figureWidth, .light)
        }
        pen.text(figure, figureFont, isStale ? SaverPalette.secondary : SaverPalette.text)
        pen.space(4)
        let caption = snapshot.plan.isEmpty ? "TOKENS" : "TOKENS  ·  \(snapshot.plan.uppercased())"
        pen.text(caption, SaverFonts.mono(13 * scale), SaverPalette.secondary, kern: 1.6 * scale)
        pen.space(64)

        drawSession(snapshot, now: now, pen: &pen)
        if snapshot.sevenDay.contains(where: { $0.tokens > 0 }) {
            pen.space(58)
            drawSevenDay(snapshot.sevenDay, pen: &pen)
        }

        pen.space(64)
        pen.text(Self.footer(snapshot, age: age, isStale: isStale), SaverFonts.mono(12 * scale), SaverPalette.tertiary)
    }

    /// Today's tokens in large type over a small brand line, sized from the preview's height.
    private func drawCompact() {
        let height = bounds.height
        var pen = Pen(x: layout.statsLeft, y: layout.statsTop, scale: 1)
        pen.text("LOBSTERONE", SaverFonts.mono(max(6, height * 0.055), .medium), SaverPalette.brand, kern: height * 0.008)
        pen.y -= height * 0.015
        guard let snapshot else { return }
        let stale = Date().timeIntervalSince(snapshot.updatedAt) > Self.staleAfter
        let figure = snapshot.tokens.formatted(.number.grouping(.automatic))
        var font = SaverFonts.sans(height * 0.2, .light)
        let fits = bounds.width - 2 * layout.statsLeft
        let wide = NSAttributedString(string: figure, attributes: [.font: font]).size().width
        if wide > fits { font = SaverFonts.sans(height * 0.2 * fits / wide, .light) }
        pen.text(figure, font, stale ? SaverPalette.secondary : SaverPalette.text)
    }

    private func drawSession(_ snapshot: ScreensaverSnapshot, now: Date, pen: inout Pen) {
        let scale = pen.scale
        let percent = min(max(snapshot.percentUsed, 0), 100)

        pen.text("SESSION", SaverFonts.mono(12 * scale), SaverPalette.tertiary, kern: 1.6 * scale)
        pen.space(14)

        let width = 460 * scale, height = 6 * scale
        let track = NSRect(x: pen.x, y: pen.y - height, width: width, height: height)
        SaverPalette.track.setFill()
        NSBezierPath(roundedRect: track, xRadius: height / 2, yRadius: height / 2).fill()
        if percent > 0 {
            var fill = track
            fill.size.width = max(height, width * percent / 100)
            (percent >= 80 ? SaverPalette.critical : SaverPalette.brand).setFill()
            NSBezierPath(roundedRect: fill, xRadius: height / 2, yRadius: height / 2).fill()
        }

        let figure = "\(snapshot.isRealQuota ? "" : "~")\(Int(percent.rounded()))%"
        var side = Pen(x: pen.x + width + 26 * scale, y: pen.y + 13 * scale, scale: scale)
        let figureWidth = side.text(figure, SaverFonts.sans(28 * scale, .regular), SaverPalette.text, advance: false)
        if let resets = Self.resetText(snapshot.resetsAt, now: now) {
            side.x += figureWidth + 16 * scale
            side.y -= 12 * scale
            side.text(resets, SaverFonts.mono(12 * scale), SaverPalette.secondary, advance: false)
        }
        pen.space(6)
    }

    private func drawSevenDay(_ days: [ScreensaverSnapshot.Day], pen: inout Pen) {
        let scale = pen.scale
        let total = days.reduce(0) { $0 + max(0, $1.tokens) }

        let labelWidth = pen.text("LAST 7 DAYS", SaverFonts.mono(12 * scale), SaverPalette.tertiary,
                                  kern: 1.6 * scale, advance: false)
        var side = Pen(x: pen.x + labelWidth + 18 * scale, y: pen.y, scale: scale)
        side.text("\(SevenDayBurn.formatTokens(total)) tok", SaverFonts.mono(12 * scale), SaverPalette.secondary, advance: false)
        pen.space(34)

        let barWidth = 46 * scale, gap = 14 * scale, maxHeight = 92 * scale
        let peak = max(days.map(\.tokens).max() ?? 0, 1)
        let baseline = pen.y - maxHeight

        for (index, day) in days.enumerated() {
            let x = pen.x + CGFloat(index) * (barWidth + gap)
            let height = max(3 * scale, maxHeight * CGFloat(max(0, day.tokens)) / CGFloat(peak))
            (index == days.count - 1 ? SaverPalette.brand : SaverPalette.bar).setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: baseline, width: barWidth, height: height),
                         xRadius: 3 * scale, yRadius: 3 * scale).fill()

            let initial = SevenDayBurn.Day(date: day.date, tokens: day.tokens, costUsd: 0).weekdayInitial
            let label = NSAttributedString(string: initial, attributes: [
                .font: SaverFonts.mono(11 * scale), .foregroundColor: SaverPalette.tertiary,
            ])
            label.draw(at: NSPoint(x: x + (barWidth - label.size().width) / 2,
                                   y: baseline - 12 * scale - label.size().height))
        }
        pen.y = baseline - 12 * scale - 14 * scale
    }

    private static func resetText(_ date: Date?, now: Date) -> String? {
        guard let date else { return nil }
        let seconds = Int(date.timeIntervalSince(now))
        // A reset time in the past means the snapshot predates the reset; say nothing.
        guard seconds > 0 else { return nil }
        let hours = seconds / 3600, minutes = (seconds % 3600) / 60
        return hours > 0 ? "resets in \(hours)h \(minutes)m" : "resets in \(max(minutes, 1))m"
    }

    private static func footer(_ snapshot: ScreensaverSnapshot, age: TimeInterval, isStale: Bool) -> String {
        let updated = "updated \(ago(age))"
        if isStale { return "\(updated)  ·  is LobsterOne running?" }
        if snapshot.isOffline { return "offline  ·  \(updated)" }
        return updated
    }

    private static func ago(_ age: TimeInterval) -> String {
        let minutes = Int(max(age, 0) / 60)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes)m ago" }
        let hours = minutes / 60
        return hours < 48 ? "\(hours)h ago" : "\(hours / 24)d ago"
    }
}

/// A text cursor that moves down the screen. `y` is the top of the next line.
private struct Pen {
    var x: CGFloat
    var y: CGFloat
    let scale: CGFloat

    /// Draws one line and returns its width. Moves down by the line's height unless told not to.
    @discardableResult
    mutating func text(_ string: String, _ font: NSFont, _ color: NSColor, kern: CGFloat = 0, advance: Bool = true) -> CGFloat {
        let line = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color, .kern: kern])
        let size = line.size()
        line.draw(at: NSPoint(x: x, y: y - size.height))
        if advance { y -= size.height }
        return size.width
    }

    mutating func space(_ points: CGFloat) {
        y -= points * scale
    }
}

/// The menu bar popover's dark palette.
enum SaverPalette {
    static let background = NSColor(srgbRed: 0x1F / 255, green: 0x1A / 255, blue: 0x17 / 255, alpha: 1)
    static let track = NSColor(srgbRed: 0x2E / 255, green: 0x27 / 255, blue: 0x23 / 255, alpha: 1)
    static let bar = NSColor(srgbRed: 0x4A / 255, green: 0x40 / 255, blue: 0x39 / 255, alpha: 1)
    static let text = NSColor(srgbRed: 0xED / 255, green: 0xE8 / 255, blue: 0xE1 / 255, alpha: 1)
    static let secondary = NSColor(srgbRed: 0xA8 / 255, green: 0xA2 / 255, blue: 0x9E / 255, alpha: 1)
    static let tertiary = NSColor(srgbRed: 0x78 / 255, green: 0x71 / 255, blue: 0x6C / 255, alpha: 1)
    static let brand = NSColor(srgbRed: 0xC8 / 255, green: 0x4C / 255, blue: 0x22 / 255, alpha: 1)
    static let critical = NSColor(srgbRed: 0xE5 / 255, green: 0x48 / 255, blue: 0x4D / 255, alpha: 1)
}

/// The art and typefaces the designs draw with. In the screensaver `build.sh` copies them into
/// its bundle; in the app they are ordinary resources. The sprites carry a `saver-` prefix
/// because the Xcode project flattens every resource into one folder, where the app's own
/// Garry frames already use the plain names.
enum SaverAssets {
    /// A sprite by its name in ScreenSaver/Sprites/README.md, such as "garry-idle".
    static func sprite(_ name: String) -> URL? {
        url("saver-\(name)", "png", folder: "SaverSprites")
    }

    static func font(_ name: String) -> URL? {
        url(name, "ttf", folder: "Fonts")
    }

    private static func url(_ name: String, _ ext: String, folder: String) -> URL? {
        #if SWIFT_PACKAGE
        // `swift build` keeps the app's resource folders.
        return Bundle.module.url(forResource: name, withExtension: ext, subdirectory: folder)
        #else
        // The screensaver bundle, or the Xcode-built app: both keep resources flat.
        return Bundle(for: Marker.self).url(forResource: name, withExtension: ext)
        #endif
    }

    private final class Marker {}
}

/// The app's typefaces. Falls back to system fonts.
enum SaverFonts {
    static func register() {
        _ = registered
    }

    private static let registered: Void = {
        for name in ["BricolageGrotesque", "JetBrainsMono"] {
            guard let url = SaverAssets.font(name) else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }()

    static func sans(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        named("Bricolage Grotesque", size, weight) ?? .systemFont(ofSize: size, weight: weight)
    }

    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        named("JetBrains Mono", size, weight) ?? .monospacedSystemFont(ofSize: size, weight: weight)
    }

    private static func named(_ family: String, _ size: CGFloat, _ weight: NSFont.Weight) -> NSFont? {
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: family,
            .traits: [NSFontDescriptor.TraitKey.weight: weight.rawValue],
        ])
        guard let font = NSFont(descriptor: descriptor, size: size), font.familyName == family else { return nil }
        return font
    }
}
