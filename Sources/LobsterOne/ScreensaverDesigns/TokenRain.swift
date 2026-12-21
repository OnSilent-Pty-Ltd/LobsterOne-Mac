import AppKit
import QuartzCore

/// The colours of one look: the rain's warm dark, or the snow's cold night.
struct SaverTheme {
    struct Tint {
        /// The head of a live column (or the core of a flake), the glyphs behind it, the trail
        /// and glow, and the token label.
        let head, near, trail, label: NSColor
    }

    struct Board {
        let board, cell, youCell, text, you, muted: NSColor
    }

    let background, text, secondary, brand: NSColor
    let answer, tool, edit: Tint
    let board: Board

    func colours(_ tint: TokenRainView.Tint) -> Tint {
        switch tint {
        case .answer: answer
        case .tool: tool
        case .edit: edit
        }
    }

    /// Red-orange answers, amber tool calls, cyan edits, on the menu bar popover's dark.
    static let rain = SaverTheme(
        background: SaverPalette.background, text: SaverPalette.text, secondary: SaverPalette.secondary,
        brand: SaverPalette.brand,
        answer: Tint(head: .rgb(0xFFF7ED), near: .rgb(0xFFB88C), trail: .rgb(0xFF5C1F), label: .rgb(0xFF9E6B)),
        tool: Tint(head: .rgb(0xFFFAE0), near: .rgb(0xFFDB80), trail: .rgb(0xFFB021), label: .rgb(0xFFCC66)),
        edit: Tint(head: .rgb(0xEBFFFF), near: .rgb(0x99EDFF), trail: .rgb(0x2EC7F0), label: .rgb(0x8CE0FF)),
        // The menu bar's departure board, as it looks in dark mode.
        board: Board(board: .rgb(0x120F0D), cell: .rgb(0x221D1A), youCell: .rgb(0x33241D),
                     text: .rgb(0xF2EDE6), you: .rgb(0xF39B70), muted: .rgb(0x8A8078)))

    /// Cold: ice-white answers, pale cyan tool calls, deep glacier-blue edits, on a winter
    /// night. Nothing warm is left, your line on the board included.
    static let frost = SaverTheme(
        background: .rgb(0x0B121A), text: .rgb(0xE4F0FA), secondary: .rgb(0x8EA4B7), brand: .rgb(0x9CCBF0),
        answer: Tint(head: .rgb(0xFFFFFF), near: .rgb(0xEAF6FF), trail: .rgb(0xBFE3FF), label: .rgb(0xDCEFFF)),
        tool: Tint(head: .rgb(0xF2FFFF), near: .rgb(0xB5F3FF), trail: .rgb(0x56D6F0), label: .rgb(0x9BE9F8)),
        edit: Tint(head: .rgb(0xE6EEFF), near: .rgb(0x93B6FF), trail: .rgb(0x3D6BFF), label: .rgb(0x93B2FF)),
        board: Board(board: .rgb(0x081018), cell: .rgb(0x15212D), youCell: .rgb(0x1B344A),
                     text: .rgb(0xE4F0FA), you: .rgb(0x9FD4FF), muted: .rgb(0x6C8396)))
}

extension NSColor {
    static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// The screensaver: model responses falling as columns of light (or, in winter, as snow),
/// the figures panel in a corner, and the leaderboard on its sign when chosen.
final class TokenRainView: NSView {
    private final class Column {
        let layer: CALayer
        /// "+1.2K" under the head of a live column, falling with it.
        let label = CATextLayer()
        let x: CGFloat
        var endsAt: CFTimeInterval = 0
        var tint: Tint?

        init(layer: CALayer, x: CGFloat) {
            self.layer = layer
            self.x = x
            layer.addSublayer(label)
        }
    }

    /// What a live column or flake stands for, told apart by colour.
    enum Tint: String, CaseIterable {
        case answer, tool, edit
    }

    /// Today's leaderboard on a departure sign.
    var showsBoard = false {
        didSet {
            guard showsBoard != oldValue else { return }
            board.isHidden = !showsBoard
            relayoutPanels()
        }
    }

    /// Snow in place of the rain, in the cold colours.
    var snowing = false {
        didSet {
            guard snowing != oldValue else { return }
            theme = snowing ? .frost : .rain
            restyle()
        }
    }

    private(set) var theme = SaverTheme.rain

    /// How far the view overhangs the screen on each side, so the stage can shift it a little
    /// each minute without uncovering an edge. Panels are placed within the screen.
    var overhang = CGSize.zero {
        didSet { if overhang != oldValue { relayoutPanels() } }
    }

    /// The part of the view that is on screen, before the minute's shift.
    private var screen: CGRect { bounds.insetBy(dx: overhang.width, dy: overhang.height) }

    /// One live column per this many tokens of a response, up to `burstCap`.
    private static let tokensPerColumn = 150
    private static let burstCap = 16
    /// Live columns on screen at once, so a huge response cannot paint the whole screen.
    private static let liveCap = 40
    /// Between responses, one live column per this many tokens of the last minute's rate.
    private static let streamTokensPerColumn = 400
    private static let lengths = [6, 10, 14, 20, 28]
    /// Several renderings per length, so neighbouring columns do not repeat each other.
    private static let variants = 5
    private var columns: [Column] = []
    private var dimStrips: [Int: [CGImage]] = [:]
    private var hotStrips: [Tint: [Int: [CGImage]]] = [:]
    private var glyph: CGFloat = 0
    private let overlay = RainOverlay()
    private let board = FlapBoard()
    private var snow: Snowfall?
    private var snapshot: ScreensaverSnapshot?
    /// 0 when quiet, 1 at about 20K tokens a minute and above.
    private var activity = 0.0
    private var rate = 0.0
    private var live = false
    private var lastTint: Tint = .answer
    private var streamCredit = 0.0
    private var lastTick: CFTimeInterval = 0
    /// Tokens in live responses since the last snapshot, so the snowdrift grows between polls.
    private var liveTokens = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = theme.background.cgColor
        layer?.masksToBounds = true
        addSubview(overlay)
        addSubview(board)
        board.isHidden = true
        // Live columns and flakes sit at zPosition 1, above other sublayers; the panels stay on top.
        overlay.layer?.zPosition = 10
        board.layer?.zPosition = 10
    }

    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    private var unit: CGFloat { min(screen.height / 900, screen.width / 1500) }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        guard changed || (columns.isEmpty && snow == nil) else { return }
        rebuild()
        relayoutPanels()
    }

    // MARK: - Feeding it

    func show(snapshot: ScreensaverSnapshot?) {
        if snapshot?.updatedAt != self.snapshot?.updatedAt { liveTokens = 0 }
        self.snapshot = snapshot
        overlay.update(snapshot: snapshot, rate: rate, live: live)
        board.show(Self.boards(in: snapshot))
        snow?.ground(tokens: (snapshot?.tokens ?? 0) + liveTokens)
    }

    func show(rate: Double, live: Bool) {
        activity = rate > 0 ? min(1, log10(max(rate, 10)) / log10(20_000)) : 0
        self.rate = rate
        self.live = live
        overlay.update(snapshot: snapshot, rate: rate, live: live)
        snow?.activity = activity
    }

    /// The boards to cycle through. A file from an older app has only the lines board.
    private static func boards(in snapshot: ScreensaverSnapshot?) -> [ScreensaverSnapshot.Leaderboard] {
        guard let snapshot else { return [] }
        if let boards = snapshot.leaderboards, !boards.isEmpty { return boards }
        return snapshot.leaderboard.map { [$0] } ?? []
    }

    /// A burst: about one column per 150 tokens, launched a beat apart in nearby columns,
    /// with the token count under the first. In winter, a flurry instead.
    func liveEvent(tokens: Int, source: String, kind: String) {
        overlay.noteActivity()
        let tint = Tint(rawValue: kind) ?? .answer
        lastTint = tint
        if let snow {
            liveTokens += max(tokens, 0)
            snow.flurry(tokens: tokens, tint: tint)
            snow.ground(tokens: (snapshot?.tokens ?? 0) + liveTokens)
            return
        }
        guard !columns.isEmpty else { return }
        let now = CACurrentMediaTime()
        let liveNow = columns.filter { $0.tint != nil && $0.endsAt > now }.count
        let wanted = min(Self.burstCap, max(1, Int((Double(tokens) / Double(Self.tokensPerColumn)).rounded(.up))))
        let count = max(1, min(wanted, Self.liveCap - liveNow))

        // Nearby columns, preferring ones between falls so running ones are not cut short.
        let centre = Int.random(in: 0..<columns.count)
        let span = max(count * 2, 8)
        let nearby = (max(0, centre - span)...min(columns.count - 1, centre + span)).shuffled()
        let picks = (nearby.filter { columns[$0].endsAt < now + 0.2 } + nearby).reduce(into: [Int]()) { picked, index in
            if picked.count < count, !picked.contains(index) { picked.append(index) }
        }
        for (order, index) in picks.enumerated() {
            let length = [10, 14, 20].randomElement() ?? 14
            fall(columns[index], length: length, tint: tint, delay: Double(order) * 0.09 + Double.random(in: 0...0.05),
                 label: order == 0 ? tokens : nil)
        }
    }

    /// Restarts columns whose fall has ended, and keeps live columns (or flakes) trickling
    /// in between responses at the last minute's rate. The falls themselves run on the GPU.
    func tick() {
        let now = CACurrentMediaTime()
        let dt = lastTick == 0 ? 0 : min(now - lastTick, 0.5)
        lastTick = now
        overlay.tick()
        if showsBoard { board.tick() }

        var trickle = false
        if live, rate > 0 {
            streamCredit += rate / 60 / Double(Self.streamTokensPerColumn) * dt
            if streamCredit >= 1 {
                streamCredit -= 1
                trickle = true
            }
        } else {
            streamCredit = 0
        }

        if let snow {
            if trickle { snow.flurry(tokens: 0, tint: lastTint) }
            return
        }

        if trickle {
            let idle = columns.indices.filter { columns[$0].endsAt < now }
            if let index = idle.randomElement(), columns.filter({ $0.tint != nil && $0.endsAt > now }).count < Self.liveCap {
                fall(columns[index], length: [10, 14].randomElement() ?? 10, tint: lastTint, delay: 0, label: nil)
            }
        }

        for column in columns where column.endsAt <= now {
            let length = Self.lengths.randomElement() ?? 10
            // Quiet screens leave longer gaps between falls.
            let gap = Double.random(in: 0...(1.0 + 5.0 * (1 - activity)))
            fall(column, length: length, tint: nil, delay: gap, label: nil)
        }
    }

    // MARK: - Layout

    /// The figures panel bottom left; the board on the right of a wide screen, or under the
    /// figures on a tall one.
    func relayoutPanels() {
        let screen = screen
        guard screen.width > 0, screen.height > 0 else { return }
        let u = unit, width = screen.width, height = screen.height
        var panelUnit = u
        var panel = CGSize(width: 640 * u, height: 250 * u)
        // Clear of the snowdrift, which can stand about 15% of the screen high.
        let floor = snowing ? max(80 * u, height * 0.17) : 80 * u
        var panelOrigin = CGPoint(x: 90 * u, y: floor)

        if showsBoard {
            let units = FlapBoard.sizeInUnits
            if width / height >= 1.15 {
                // Right of the figures, as large as the room beside them allows.
                let room = width - panelOrigin.x - panel.width - 2 * 90 * u
                let boardUnit = min(u * 1.1, room / units.width, height * 0.8 / units.height)
                let size = CGSize(width: units.width * boardUnit, height: units.height * boardUnit)
                board.unit = boardUnit
                board.frame = NSRect(x: width - 90 * u - size.width, y: max(floor, (height - size.height) / 2),
                                     width: size.width, height: size.height).offsetBy(dx: screen.minX, dy: screen.minY).integral
            } else {
                let boardUnit = min(width * 0.84 / units.width, height * 0.42 / units.height)
                let size = CGSize(width: units.width * boardUnit, height: units.height * boardUnit)
                board.unit = boardUnit
                board.frame = NSRect(x: (width - size.width) / 2, y: max(floor, 90 * u), width: size.width, height: size.height)
                    .offsetBy(dx: screen.minX, dy: screen.minY).integral
                // On a tall screen the figures are as large as the board's type, width allowing.
                panelUnit = min(boardUnit, width * 0.84 / 640)
                panel = CGSize(width: 640 * panelUnit, height: 250 * panelUnit)
                panelOrigin = CGPoint(x: (width - panel.width) / 2, y: board.frame.maxY - screen.minY + 60 * u)
            }
        }
        overlay.frame = NSRect(origin: panelOrigin, size: panel).offsetBy(dx: screen.minX, dy: screen.minY).integral
        overlay.unit = panelUnit
    }

    /// The look changed: rain to snow or back.
    private func restyle() {
        layer?.backgroundColor = theme.background.cgColor
        overlay.theme = theme
        board.theme = theme
        rebuild()
        snow?.ground(tokens: (snapshot?.tokens ?? 0) + liveTokens)
        relayoutPanels()
    }

    private func rebuild() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        columns.forEach { $0.layer.removeFromSuperlayer() }
        columns = []
        if snowing {
            if snow == nil, let layer, let below = overlay.layer {
                snow = Snowfall(in: layer, below: below, theme: theme)
            }
            snow?.activity = activity
            snow?.resize(bounds, unit: unit, scale: window?.backingScaleFactor ?? 2)
            return
        }
        snow?.remove()
        snow = nil

        glyph = max(10, (unit * 22).rounded())
        let scale = window?.backingScaleFactor ?? 2
        for length in Self.lengths {
            dimStrips[length] = (0..<Self.variants).compactMap { _ in Self.strip(length: length, glyph: glyph, scale: scale, tint: nil, theme: theme) }
            for tint in Tint.allCases {
                hotStrips[tint, default: [:]][length] = (0..<Self.variants).compactMap { _ in
                    Self.strip(length: length, glyph: glyph, scale: scale, tint: tint, theme: theme, pad: glowPad)
                }
            }
        }
        let now = CACurrentMediaTime()
        for index in 0..<Int(bounds.width / glyph) {
            let layer = CALayer()
            layer.anchorPoint = .zero
            layer.contentsGravity = .resize
            layer.position = CGPoint(x: CGFloat(index) * glyph, y: -bounds.height)
            layer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "opacity": NSNull(), "zPosition": NSNull()]
            self.layer?.insertSublayer(layer, below: overlay.layer)
            let column = Column(layer: layer, x: CGFloat(index) * glyph)
            column.label.isHidden = true
            column.label.actions = ["string": NSNull(), "contents": NSNull(), "hidden": NSNull(), "bounds": NSNull(), "position": NSNull()]
            // Stagger the first falls so the screen does not start as one wall.
            column.endsAt = now + Double.random(in: 0...3)
            columns.append(column)
        }
    }

    // MARK: - Rain

    /// Live columns are drawn wider than their slot, so their glow has room.
    private var glowPad: CGFloat { (glyph * 0.45).rounded() }

    private func fall(_ column: Column, length: Int, tint: Tint?, delay: CFTimeInterval, label tokens: Int?) {
        let hot = tint != nil
        let strips = (tint.flatMap { hotStrips[$0] } ?? dimStrips)[length] ?? []
        guard !strips.isEmpty else { return }
        let height = CGFloat(length) * glyph
        let top = bounds.height
        let bottom = -height
        // Points per second: hot columns race, the rest drift faster as activity rises.
        // Live columns fall a little faster than the rain but slowly enough to read.
        let speed = hot ? glyph * 9 : glyph * CGFloat.random(in: 3...8) * CGFloat(0.5 + 0.5 * activity)
        let duration = CFTimeInterval((top - bottom) / speed)
        let begin = CACurrentMediaTime() + delay

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        column.layer.removeAllAnimations()
        column.layer.contents = strips.randomElement()
        let pad = hot ? glowPad : 0
        column.layer.bounds = CGRect(x: 0, y: 0, width: glyph + 2 * pad, height: height)
        column.layer.position.x = column.x - pad
        column.layer.zPosition = hot ? 1 : 0
        column.layer.opacity = hot ? 1 : 0.7
        column.label.isHidden = tokens == nil
        if let tint, let tokens {
            let size = glyph * 0.62
            column.label.string = NSAttributedString(string: "+\(Self.amount(tokens))", attributes: [
                .font: SaverFonts.mono(size, .semibold), .foregroundColor: theme.colours(tint).label])
            column.label.alignmentMode = .center
            column.label.contentsScale = window?.backingScaleFactor ?? 2
            column.label.frame = CGRect(x: pad + glyph / 2 - glyph * 2.5, y: -size * 1.6, width: glyph * 5, height: size * 1.4)
        }
        // The model value is where the fall ends; the animation covers the way there.
        column.layer.position.y = bottom
        let animation = CABasicAnimation(keyPath: "position.y")
        animation.fromValue = top
        animation.toValue = bottom
        animation.duration = duration
        animation.beginTime = begin
        animation.fillMode = .backwards
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        column.layer.add(animation, forKey: "fall")
        CATransaction.commit()

        column.tint = tint
        column.endsAt = begin + duration
    }

    /// "640", "1.2K".
    static func amount(_ tokens: Int) -> String {
        tokens < 1000 ? "\(tokens)" : String(format: "%.1fK", Double(tokens) / 1000)
    }

    /// A vertical run of glyphs, brightest at the bottom (the falling head).
    /// Live strips are bold, white-hot at the head and glowing; the glow is baked into the
    /// image, so it costs nothing per frame.
    private static func strip(length: Int, glyph: CGFloat, scale: CGFloat, tint: Tint?, theme: SaverTheme, pad: CGFloat = 0) -> CGImage? {
        let hot = tint != nil
        let width = Int((glyph + 2 * pad) * scale), height = Int(glyph * CGFloat(length) * scale)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let glyphs = Array("0123456789abcdef")
        let font = hot ? SaverFonts.mono(glyph * 0.8, .bold) : SaverFonts.mono(glyph * 0.72)
        let palette = theme.colours(tint ?? .answer)
        let glow = NSShadow()
        glow.shadowBlurRadius = pad * 0.9
        glow.shadowOffset = .zero
        glow.shadowColor = palette.trail.withAlphaComponent(0.95)
        for index in 0..<length {
            // index 0 is the head, at the bottom.
            let t = CGFloat(index) / CGFloat(max(length - 1, 1))
            let colour: NSColor
            if hot {
                switch index {
                case 0: colour = palette.head
                case 1, 2: colour = palette.near
                default: colour = palette.trail.withAlphaComponent(1 - 0.7 * t)
                }
            } else {
                colour = index == 0
                    ? NSColor(srgbRed: 0.66, green: 0.64, blue: 0.62, alpha: 0.9)
                    : NSColor(srgbRed: 0.33, green: 0.28, blue: 0.24, alpha: 0.9 - 0.7 * t)
            }
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: colour]
            if hot { attributes[.shadow] = glow }
            let character = NSAttributedString(string: String(glyphs.randomElement()!), attributes: attributes)
            let size = character.size()
            character.draw(at: NSPoint(x: pad + (glyph - size.width) / 2, y: CGFloat(index) * glyph + (glyph - size.height) / 2))
        }
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }
}

// MARK: - Figures panel

/// Text helpers for the panels.
enum Ink {
    static func text(_ string: String, _ font: NSFont, _ color: NSColor, kern: CGFloat = 0) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color, .kern: kern])
    }

    /// Draws with its top-left at `point` and returns its size.
    @discardableResult
    static func draw(_ string: NSAttributedString, topLeft point: NSPoint) -> NSSize {
        let size = string.size()
        string.draw(at: NSPoint(x: point.x, y: point.y - size.height))
        return size
    }

    static func label(_ string: String, _ unit: CGFloat, _ color: NSColor) -> NSAttributedString {
        text(string.uppercased(), SaverFonts.mono(12 * unit), color, kern: 1.6 * unit)
    }
}

/// The figures panel over the rain. So that no bright text sits on the same pixels for long,
/// it cycles through four figures with a cross-fade, and dims, then hides, when nothing has
/// happened for a while. Both fades run on the GPU.
private final class RainOverlay: NSView {
    enum Page: CaseIterable {
        case today, rate, session, week
    }

    /// How long each figure stays up.
    static let pageDuration: CFTimeInterval = 20
    /// Without activity for this long the panel dims to half, then hides until the next response.
    static let dimAfter: CFTimeInterval = 10 * 60
    static let hideAfter: CFTimeInterval = 30 * 60

    var unit: CGFloat = 1 { didSet { if unit != oldValue { needsDisplay = true } } }
    var theme = SaverTheme.rain { didSet { needsDisplay = true } }
    private(set) var page: Page = .today
    private var snapshot: ScreensaverSnapshot?
    private var rate = 0.0
    private var live = false
    private var pageShownAt = CACurrentMediaTime()
    private var lastActivity = CACurrentMediaTime()
    private var brightness: CGFloat = 1

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    func update(snapshot: ScreensaverSnapshot?, rate: Double, live: Bool) {
        if rate > 0 { noteActivity() }
        guard snapshot != self.snapshot || rate != self.rate || live != self.live else { return }
        self.snapshot = snapshot
        self.rate = rate
        self.live = live
        needsDisplay = true
    }

    /// A response landed, or the rate says work is happening: back to full brightness.
    func noteActivity() {
        lastActivity = CACurrentMediaTime()
        fade(to: 1, over: 0.6)
    }

    /// Called every frame; does nothing most of the time.
    func tick() {
        let now = CACurrentMediaTime()
        if now - pageShownAt >= Self.pageDuration {
            pageShownAt = now
            advance()
        }
        let idle = now - lastActivity
        if idle >= Self.hideAfter {
            fade(to: 0, over: 4)
        } else if idle >= Self.dimAfter {
            fade(to: 0.5, over: 4)
        }
    }

    private func advance() {
        let pages = Page.allCases.filter(isAvailable)
        guard let index = pages.firstIndex(of: page) else {
            page = pages.first ?? .today
            needsDisplay = true
            return
        }
        page = pages[(index + 1) % pages.count]
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.9
        layer?.add(fade, forKey: "page")
        needsDisplay = true
    }

    /// Pages without data are skipped.
    private func isAvailable(_ page: Page) -> Bool {
        guard let snapshot else { return page == .today }
        switch page {
        case .today, .rate: return true
        case .session: return snapshot.percentUsed > 0 || snapshot.resetsAt != nil
        case .week: return !snapshot.sevenDay.isEmpty
        }
    }

    private func fade(to level: CGFloat, over duration: TimeInterval) {
        guard level != brightness else { return }
        brightness = level
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            animator().alphaValue = level
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let u = unit
        theme.background.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 14 * u, yRadius: 14 * u).fill()
        var y = bounds.maxY - 24 * u
        y -= Ink.draw(Ink.label("LobsterOne", u, theme.brand), topLeft: NSPoint(x: 26 * u, y: y)).height + 4 * u
        guard let snapshot else {
            Ink.draw(Ink.text("Nothing to show yet", SaverFonts.sans(44 * u, .light), theme.secondary), topLeft: NSPoint(x: 24 * u, y: y - 10 * u))
            Ink.draw(Ink.label("Open LobsterOne in the menu bar", u, theme.secondary), topLeft: NSPoint(x: 26 * u, y: y - 80 * u))
            return
        }

        let figure: String, caption: String
        switch page {
        case .today:
            figure = snapshot.tokens.formatted(.number.grouping(.automatic))
            caption = Self.stale(snapshot) ?? "Tokens today"
        case .rate:
            figure = rate > 0 ? SevenDayBurn.formatTokens(Int(rate)) : "0"
            caption = rate > 0 ? "Tokens a minute\(live ? "  ·  live" : "")" : "Quiet right now"
        case .session:
            let percent = Int(min(max(snapshot.percentUsed, 0), 100).rounded())
            figure = "\(snapshot.isRealQuota ? "" : "~")\(percent)%"
            var text = "Session used"
            if let resets = snapshot.resetsAt, resets > Date() {
                let minutes = Int(resets.timeIntervalSinceNow / 60)
                text += minutes >= 60 ? "  ·  resets in \(minutes / 60)h \(minutes % 60)m" : "  ·  resets in \(max(minutes, 1))m"
            }
            caption = text
        case .week:
            figure = SevenDayBurn.formatTokens(snapshot.sevenDay.reduce(0) { $0 + max(0, $1.tokens) })
            caption = "Tokens in the last 7 days"
        }
        y -= Ink.draw(Ink.text(figure, SaverFonts.sans(100 * u, .light), theme.text), topLeft: NSPoint(x: 22 * u, y: y)).height
        y -= Ink.draw(Ink.label(caption, u, theme.secondary), topLeft: NSPoint(x: 26 * u, y: y)).height + 14 * u

        // The key to the live colours.
        var x = 26 * u
        for (tint, name) in [(TokenRainView.Tint.answer, "answers"), (.tool, "tool calls"), (.edit, "edits")] {
            theme.colours(tint).trail.setFill()
            NSRect(x: x, y: y - 11 * u, width: 9 * u, height: 9 * u).fill()
            x += 16 * u
            x += Ink.draw(Ink.label(name, u, theme.secondary), topLeft: NSPoint(x: x, y: y)).width + 26 * u
        }
    }

    /// Said under today's figure when the app has not written for a while.
    private static func stale(_ snapshot: ScreensaverSnapshot) -> String? {
        let age = Date().timeIntervalSince(snapshot.updatedAt)
        if age > SaverStage.staleAfter { return "Tokens today  ·  is LobsterOne running?" }
        if snapshot.isOffline { return "Tokens today  ·  offline" }
        return nil
    }
}
