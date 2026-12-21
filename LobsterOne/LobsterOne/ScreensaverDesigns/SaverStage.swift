import AppKit
import CoreText

/// The screensaver without its host: the token rain, with today's leaderboard standing on it
/// when chosen, turning to snow through the holidays.
///
/// Compiled into two places. `ScreenSaver/build.sh` builds it into the screensaver, where
/// `LobsterOneSaverView` reads the snapshot file, follows the host's lifecycle and the app's
/// live events, and passes them in here. The app builds it too, so the Screensaver page can
/// show it moving, fed with sample figures. Nothing in this folder reads files, listens for
/// notifications or keeps time on its own: the host decides all of that.
final class SaverStage: NSView {
    /// The app polls every 5 to 15 minutes. Past this, say so on screen.
    static let staleAfter: TimeInterval = 45 * 60

    let rain = TokenRainView(frame: .zero)
    private(set) var style: ScreensaverStyle = .standard
    private var snapshot: ScreensaverSnapshot?
    private(set) var laidOutMinute = -1

    override init(frame: NSRect) {
        super.init(frame: frame)
        SaverFonts.register()
        addSubview(rain)
    }

    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override var isOpaque: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        relayout()
    }

    // MARK: - Feeding it

    /// New figures, and with them the choices: the leaderboard, and snow.
    func show(snapshot: ScreensaverSnapshot?) {
        self.snapshot = snapshot
        style = snapshot?.style ?? .standard
        rain.showsBoard = style.showsLeaderboard
        applySeason()
        rain.show(snapshot: snapshot)
    }

    /// The current token rate, and whether it comes from live events rather than the
    /// snapshot. Cheap to call every second.
    func show(rate: Double, live: Bool) {
        rain.show(rate: rate, live: live)
    }

    /// One model response. `kind` is "answer", "tool" or "edit".
    func liveEvent(tokens: Int, source: String, kind: String) {
        rain.liveEvent(tokens: tokens, source: source, kind: kind)
    }

    /// Moves the design on. The falls run on the GPU; this restarts them and turns the board.
    func tick(_ dt: TimeInterval, glide: Bool = false) {
        rain.tick()
    }

    /// Snow on or off for today's date. Checked with each snapshot and each minute, so the
    /// screen turns to snow at midnight on 1 December without waiting for the app.
    private func applySeason() {
        let snowing = (snapshot?.snow ?? .auto).isSnowing(at: Date())
        guard snowing != rain.snowing else { return }
        rain.snowing = snowing
        needsDisplay = true
    }

    static func minute(of date: Date) -> Int {
        Int(date.timeIntervalSinceReferenceDate / 60)
    }

    // MARK: - Layout

    /// The rain fills the screen, shifted a little each minute so nothing bright sits on the
    /// same pixels for hours.
    func relayout() {
        let width = bounds.width, height = bounds.height
        guard width > 0, height > 0 else { return }
        laidOutMinute = Self.minute(of: Date())
        applySeason()
        let unit = min(height / 900, width / 1500)
        let drift = CGPoint(x: sin(Double(laidOutMinute) / 7) * 24 * unit, y: cos(Double(laidOutMinute) / 11) * 18 * unit)
        // The rain reaches past every edge by more than the shift, so none is ever uncovered.
        let overhang = CGSize(width: (28 * unit).rounded(.up), height: (22 * unit).rounded(.up))
        rain.frame = bounds.insetBy(dx: -overhang.width, dy: -overhang.height).offsetBy(dx: drift.x, dy: drift.y).integral
        rain.overhang = overhang
        rain.relayoutPanels()
        needsDisplay = true
    }

    /// Only shows before the rain is laid out.
    override func draw(_ rect: NSRect) {
        rain.theme.background.setFill()
        bounds.fill()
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

/// The typefaces the designs draw with. In the screensaver `build.sh` copies them into its
/// bundle; in the app they are ordinary resources.
enum SaverAssets {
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
