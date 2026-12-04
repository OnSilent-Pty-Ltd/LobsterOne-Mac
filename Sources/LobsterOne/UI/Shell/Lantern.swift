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
    static let cardQuiet = color(light: 0xFBF8F4, dark: 0x221C19)
    static let cardLine = color(light: 0xEAE3D9, dark: 0x3A322C)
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
    var primary = false
    var busy = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if busy { LanternDots(size: 5, tint: primary ? LanternPalette.onInk : LanternPalette.text) }
                Text(title)
            }
            .font(BrandFonts.sans(13.5, weight: primary ? .bold : .semibold))
            .foregroundStyle(primary ? LanternPalette.onInk : LanternPalette.text)
            .padding(.horizontal, primary ? 16 : 14)
            .frame(height: 34)
            .background(background, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(LanternPress())
        .onHover { hovering = $0 }
    }

    private var background: Color {
        if primary { return hovering ? LanternPalette.ink.opacity(0.85) : LanternPalette.ink }
        return hovering ? LanternPalette.chipHover : .clear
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
    /// A group of rows on a page: white, with a hairline, like the cards under a scene.
    func lanternGroup(_ radius: CGFloat = 14) -> some View {
        background(LanternPalette.card, in: RoundedRectangle(cornerRadius: radius))
            .clipShape(RoundedRectangle(cornerRadius: radius))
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
            .font(BrandFonts.sans(14, weight: .bold))
            .foregroundStyle(LanternPalette.text)
            .padding(.leading, 2)
            .accessibilityAddTraits(.isHeader)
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

    /// One breath of the row, in seconds, and how far each dot trails the one before.
    private static let cycle = 1.2
    private static let lag = 0.18

    var body: some View {
        Group {
            if reduceMotion {
                row { [1, 0.55, 0.2][$0] }
            } else {
                TimelineView(.animation(minimumInterval: 1 / 30)) { context in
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

    var body: some View {
        Group {
            if reduceMotion {
                bar(0.5)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 30)) { context in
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
