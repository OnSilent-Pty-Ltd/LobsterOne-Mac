import AppKit
import SwiftUI

/// The app window's look: a cream scene at the top of a feature's first page, with one ink drawing
/// standing on a horizon line and the page's actions resting on it, then cards underneath.
/// Settings pages leave the scene out.
enum LanternPalette {
    private static func color(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: PopoverPalette.dynamic(light: light, dark: dark))
    }

    /// The sidebar and the scene share one ground, so the two read as one surface.
    static let ground = color(light: 0xF4EFE8, dark: 0x1F1A17)
    static let groundLine = color(light: 0xE6DED3, dark: 0x332B26)
    /// The page that is open, in the sidebar.
    static let selected = color(light: 0xDDD3C7, dark: 0x3A322C)
    static let rowHover = color(light: 0xEAE3DA, dark: 0x2A2420)
    /// The pill the actions sit in, and a chip under the pointer.
    static let actions = color(light: 0xEAE2D7, dark: 0x2C2521)
    static let chipHover = color(light: 0xFFFFFF, dark: 0x3A322C)
    static let card = color(light: 0xFFFFFF, dark: 0x26201C)
    /// The page under the cards: a shade warmer than white, so white cards stand off it.
    static let canvas = color(light: 0xF8F5F0, dark: 0x1A1614)
    static let cardQuiet = color(light: 0xFBF8F4, dark: 0x221C19)
    static let cardLine = color(light: 0xE6DED3, dark: 0x3A322C)
    static let cardLineHover = color(light: 0xD8CDBF, dark: 0x4A4039)
    /// The horizon, and the one dark button.
    static let ink = color(light: 0x1A1614, dark: 0xF2EDE6)
    static let onInk = color(light: 0xFFFFFF, dark: 0x1A1614)
    static let text = color(light: 0x1A1614, dark: 0xFFFFFF)
    static let secondary = color(light: 0x5A534C, dark: 0xCFC6BC)
}

/// The scene: a two-line headline, the second line in the brand colour, a drawing on the horizon
/// and the actions resting on it. `extra` sits under the headline for the odd live figure.
struct LanternScene<Art: View, Actions: View, Extra: View>: View {
    let top: String
    let accent: String
    @ViewBuilder var art: Art
    @ViewBuilder var actions: Actions
    @ViewBuilder var extra: Extra

    static var height: CGFloat { 350 }
    /// How far the horizon sits above the bottom of the scene.
    static var horizon: CGFloat { 34 }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LanternPalette.ground

            VStack(alignment: .leading, spacing: 12) {
                (Text(top + "\n") + Text(accent).foregroundColor(PopoverPalette.brand))
                    .font(BrandFonts.sans(46, weight: .heavy))
                    .tracking(-0.03 * 46)
                    .lineLimit(3)
                    .minimumScaleFactor(0.6)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 400, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                extra
            }
            .padding(.leading, 32)
            .padding(.top, 58)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            art
                .padding(.trailing, 32)
                .padding(.bottom, Self.horizon + 1)
                .frame(maxWidth: .infinity, alignment: .bottomTrailing)

            Rectangle()
                .fill(LanternPalette.ink)
                .frame(height: 1.5)
                .padding(.bottom, Self.horizon)
                .accessibilityHidden(true)

            actions
                .padding(.leading, 32)
                .padding(.bottom, Self.horizon + 20)
        }
        .frame(height: Self.height)
        .foregroundStyle(LanternPalette.text)
    }
}

extension LanternScene where Extra == EmptyView {
    init(top: String, accent: String, @ViewBuilder art: () -> Art, @ViewBuilder actions: () -> Actions) {
        self.init(top: top, accent: accent, art: art, actions: actions, extra: { EmptyView() })
    }
}

/// The pill the scene's actions sit in: one dark button first, then quieter chips.
struct LanternActions<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 2) { content }
            .padding(4)
            .background(LanternPalette.actions, in: Capsule())
    }
}

struct LanternButton: View {
    let title: String
    /// The dark ink button: the lead action in a group that isn't the page's call to action.
    var primary = false
    /// The page's call to action: brand orange, a size up, with an arrow. One per page, in its
    /// action bar; while the Leaderboard asks to count commits, that question has it instead.
    var cta = false
    /// Removes, signs out or quits: red text, never filled, so it never reads as the lead.
    var destructive = false
    var busy = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if busy { LanternDots(size: 5, tint: filled ? textColor : LanternPalette.text) }
                Text(title)
                if cta && !busy {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 12, weight: .bold))
                        .accessibilityHidden(true)
                }
            }
            .font(BrandFonts.sans(cta ? 14 : 13.5, weight: filled ? .bold : .semibold))
            .foregroundStyle(textColor)
            .padding(.horizontal, cta ? 18 : primary ? 16 : 14)
            .frame(height: cta ? 38 : 34)
            .background(background, in: Capsule())
            .shadow(color: cta ? PopoverPalette.brand.opacity(hovering ? 0.38 : 0.26) : .clear, radius: 8, y: 3)
            .contentShape(Capsule())
        }
        .buttonStyle(LanternPress())
        .onHover { hovering = $0 }
    }

    private var filled: Bool { cta || primary }

    private var textColor: Color {
        // White on the light-mode orange, ink on the brighter dark-mode one, so both read.
        if cta { return PopoverPalette.onBrand }
        if primary { return LanternPalette.onInk }
        if destructive { return PopoverPalette.criticalText }
        return LanternPalette.text
    }

    private var background: Color {
        if cta { return hovering ? PopoverPalette.brand.opacity(0.88) : PopoverPalette.brand }
        if primary { return hovering ? LanternPalette.ink.opacity(0.85) : LanternPalette.ink }
        return hovering ? LanternPalette.chipHover : .clear
    }
}

// MARK: - The action bar

/// The bar pinned to the bottom of a page: a line on what the page's call to action does on the
/// left, then any quieter actions, then the call to action. Every page that has one ends the
/// same way, so the main thing to do is always in one place and never scrolls away. Pages with
/// nothing to push have no bar.
struct LanternActionBar<Actions: View>: View {
    /// What the call to action does, or where things stand. Nil leaves the actions alone.
    var note: String?
    /// Shown before the note: a status mark, say.
    var leading: AnyView?
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 14) {
            if let leading { leading }
            if let note {
                Text(note)
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(LanternPalette.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Spacer(minLength: 0)
            }
            HStack(spacing: 4) { actions }
                .fixedSize()
        }
        .lanternBarChrome()
    }
}

/// Whether the page on show has an action bar, so the window can keep its own controls clear of it.
struct LanternActionBarShown: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

extension View {
    /// The action bar's look, for a page that lays out its own bar: white, a hairline above, a
    /// soft shadow, the page's side margins.
    func lanternBarChrome() -> some View {
        padding(.horizontal, LanternPage.side)
            .padding(.vertical, 12)
            .frame(minHeight: 64)
            .frame(maxWidth: .infinity)
            .background(LanternPalette.card)
            .overlay(alignment: .top) { Rectangle().fill(LanternPalette.cardLine).frame(height: 1) }
            .shadow(color: .black.opacity(0.05), radius: 12, y: -4)
            .foregroundStyle(LanternPalette.text)
    }

    /// Pins a `LanternActionBar` under this page.
    func lanternActionBar<Actions: View>(_ note: String? = nil, leading: AnyView? = nil,
                                         @ViewBuilder actions: () -> Actions) -> some View {
        let bar = LanternActionBar(note: note, leading: leading, actions: actions)
        return safeAreaInset(edge: .bottom, spacing: 0) { bar }
            .preference(key: LanternActionBarShown.self, value: true)
    }
}

/// A heading over the cards, with an optional way further in on the right.
struct LanternSectionHeader: View {
    let title: String
    var link: String?
    var open: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(BrandFonts.sans(15, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let link, let open {
                Button(action: open) {
                    Text(link + " \u{2192}")
                        .font(BrandFonts.sans(13, weight: .semibold))
                        .foregroundStyle(PopoverPalette.brandText)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// One card: a drawing, a name, a line about it. The whole card opens its page; `accessory` sits
/// in the top corner, outside the card's button, so a switch there works on its own.
/// One row in a list card: a small drawing, a name and a line under it, a control or status on the
/// right, and a chevron. The row opens its page; the control works on its own. Rows sit in one
/// card with hairlines between, so a page lists its parts instead of tiling them.
struct LanternListRow<Art: View, Accessory: View>: View {
    let title: String
    let caption: String
    /// False on a card's first row: the hairline goes between rows only.
    var divided = true
    let open: () -> Void
    @ViewBuilder var art: Art
    @ViewBuilder var accessory: Accessory
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 14) {
            Button(action: open) {
                HStack(spacing: 14) {
                    art.frame(width: 52, height: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(BrandFonts.sans(14.5, weight: .semibold))
                            .lineLimit(1)
                        Text(caption)
                            .font(BrandFonts.sans(12.5))
                            .foregroundStyle(LanternPalette.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            accessory
            Button(action: open) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LanternPalette.secondary)
                    .frame(width: 16, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(title)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(hovering ? LanternPalette.cardQuiet : Color.clear)
        .overlay(alignment: .top) {
            if divided { Rectangle().fill(LanternPalette.cardLine).frame(height: 1).padding(.leading, 80) }
        }
        .onHover { hovering = $0 }
        .foregroundStyle(LanternPalette.text)
    }
}

/// Rows in one card; each row after the first draws the hairline above it.
struct LanternList<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .lanternGroup()
    }
}

struct LanternCard<Art: View, Accessory: View>: View {
    let title: String
    let caption: String
    var quiet = false
    let open: () -> Void
    @ViewBuilder var art: Art
    @ViewBuilder var accessory: Accessory
    @State private var hovering = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 10) {
                    art.frame(height: 50, alignment: .bottomLeading)
                    Text(title)
                        .font(BrandFonts.sans(15, weight: .bold))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(caption)
                        .font(BrandFonts.sans(13))
                        .foregroundStyle(LanternPalette.secondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(quiet ? LanternPalette.cardQuiet : LanternPalette.card, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(hovering ? LanternPalette.cardLineHover : LanternPalette.cardLine))
                .shadow(color: .black.opacity(hovering ? 0.06 : 0), radius: 9, y: 6)
                .contentShape(RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(LanternPress(depth: 0.985))
            .onHover { hovering = $0 }
            .accessibilityHint("Opens its page")

            accessory.padding(16)
        }
        .foregroundStyle(LanternPalette.text)
    }
}

/// A small tag in a card's corner, in the code face.
struct LanternTag: View {
    let text: String
    var good = false

    var body: some View {
        Text(text)
            .font(BrandFonts.mono(11, weight: .medium))
            .foregroundStyle(good ? PopoverPalette.successText : LanternPalette.secondary)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(good ? PopoverPalette.successBackground : LanternPalette.ground, in: Capsule())
    }
}

// MARK: - Pages after the first

extension View {
    /// A group of rows on a page: a white card with a hairline, resting on the page with a
    /// soft shadow, like the cards under a scene.
    func lanternGroup(_ radius: CGFloat = 14) -> some View {
        clipShape(RoundedRectangle(cornerRadius: radius))
            .background(
                RoundedRectangle(cornerRadius: radius)
                    .fill(LanternPalette.card)
                    .shadow(color: .black.opacity(0.035), radius: 0.5, y: 0.5)
                    .shadow(color: .black.opacity(0.04), radius: 10, y: 3))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(LanternPalette.cardLine).allowsHitTesting(false))
    }
}

/// A button that gives a little under the finger, then springs back.
struct LanternPress: ButtonStyle {
    var depth: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? depth : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// The page title and the line under it, on every page after a feature's first.
struct LanternPageTitle: View {
    let title: String
    var about: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(BrandFonts.sans(34, weight: .heavy))
                .tracking(-0.03 * 34)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)
            if let about, !about.isEmpty {
                Text(about)
                    .font(BrandFonts.sans(14))
                    .foregroundStyle(LanternPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(LanternPalette.text)
    }
}

/// A heading over a group of rows inside a page.
struct LanternGroupTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(BrandFonts.sans(13, weight: .semibold))
            .foregroundStyle(LanternPalette.secondary)
            .padding(.leading, 4)
            .padding(.top, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One row in a group of settings: an icon tile, what it is, a line on what it does, and its
/// control on the right. Every settings row has this shape, so pages scan alike.
struct LanternRow<Trailing: View>: View {
    /// An SF Symbol for the tile; nil leaves the tile out.
    var icon: String?
    let title: String
    var detail: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if let icon { LanternIconTile(symbol: icon) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(BrandFonts.sans(14, weight: .semibold))
                if let detail {
                    Text(detail)
                        .font(BrandFonts.sans(12.5))
                        .foregroundStyle(LanternPalette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            trailing
        }
        .foregroundStyle(LanternPalette.text)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

extension LanternRow where Trailing == EmptyView {
    init(icon: String? = nil, title: String, detail: String? = nil) {
        self.init(icon: icon, title: title, detail: detail) { EmptyView() }
    }
}

/// The small rounded square at the start of a row, with the row's symbol in the brand colour.
struct LanternIconTile: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(PopoverPalette.brand)
            .frame(width: 30, height: 30)
            .background(PopoverPalette.brand.opacity(0.11), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)
    }
}

/// Where every page after a feature's first starts, so titles line up from page to page.
enum LanternPage {
    static let side: CGFloat = 32
    static let top: CGFloat = 52
    static let bottom: CGFloat = 24
}

// MARK: - Waiting for data

/// Three dots that brighten in turn: the one sign, in the window and the popover, that something
/// is on its way. With Reduce Motion they hold still, stepped from strong to faint, which still
/// reads as "under way" without moving. Says nothing to VoiceOver on its own: whatever holds it
/// says what is under way (see `LanternLoader`).
struct LanternDots: View {
    var size: CGFloat = 6
    /// Nil is the brand colour; a button passes its own text colour so the dots sit in its label.
    var tint: Color?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isOnScreen) private var onScreen

    /// One breath of the row, in seconds, and how far each dot trails the one before.
    private static let cycle = 1.2
    private static let lag = 0.18

    var body: some View {
        Group {
            if reduceMotion {
                row { [1, 0.55, 0.2][$0] }
            } else {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: !onScreen)) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    row { Self.level(t, dot: $0) }
                }
            }
        }
        .frame(height: size)
    }

    private func row(_ level: @escaping (Int) -> Double) -> some View {
        HStack(spacing: size * 0.8) {
            ForEach(0..<3, id: \.self) { dot in
                Circle()
                    .fill(tint ?? PopoverPalette.brand)
                    .frame(width: size, height: size)
                    .opacity(0.22 + 0.78 * level(dot))
                    .scaleEffect(0.78 + 0.22 * level(dot))
            }
        }
    }

    /// 0 to 1 and back once a cycle, smoothly; each dot a little behind the last.
    static func level(_ time: TimeInterval, dot: Int) -> Double {
        var phase = (time / cycle - Double(dot) * lag).truncatingRemainder(dividingBy: 1)
        if phase < 0 { phase += 1 }
        let wave = sin(.pi * phase)
        return wave * wave
    }
}

/// The dots with a few words saying what is being waited for. `inline` sits in a card or a row
/// where the figures will be; `page` stands in the middle of an empty page. VoiceOver hears
/// "Loading" and the words.
struct LanternLoader: View {
    enum Style { case inline, page }
    var label: String?
    var style: Style = .inline
    /// Smaller in a table row, where the dots stand in for one figure.
    var dots: CGFloat = 6

    var body: some View {
        Group {
            switch style {
            case .inline:
                HStack(spacing: 10) {
                    LanternDots(size: dots)
                    if let label {
                        Text(label)
                            .font(BrandFonts.sans(13))
                            .foregroundStyle(LanternPalette.secondary)
                            .lineLimit(1)
                    }
                }
            case .page:
                VStack(spacing: 16) {
                    LanternDots(size: dots + 3)
                    if let label {
                        Text(label)
                            .font(BrandFonts.sans(14.5))
                            .foregroundStyle(LanternPalette.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 400)
                    }
                }
                // Where an empty page's own message sits, so the page does not move when it lands.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, 60)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label.map { "Loading. \($0)" } ?? "Loading")
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// A soft bar standing where a figure will be, so a tile keeps its shape before its numbers
/// arrive. It breathes with the dots' rhythm, or holds still under Reduce Motion.
struct LanternSkeleton: View {
    var width: CGFloat?
    var height: CGFloat = 12
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isOnScreen) private var onScreen

    var body: some View {
        Group {
            if reduceMotion {
                bar(0.5)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: !onScreen)) { context in
                    bar(LanternDots.level(context.date.timeIntervalSinceReferenceDate * 0.6, dot: 0))
                }
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }

    private func bar(_ level: Double) -> some View {
        RoundedRectangle(cornerRadius: min(height / 2, 5))
            .fill(LanternPalette.cardLine)
            .opacity(0.65 + 0.35 * level)
    }
}
