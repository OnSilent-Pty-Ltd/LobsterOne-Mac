import AppKit
import SwiftUI

/// A picture of the screensaver, large enough to judge it by, for each choice: the rain alone
/// or with the leaderboard, in rain or snow. Drawn from the screensaver at 1440 x 900 with
/// sample figures. The page shows it moving (`LiveScreensaver`); these stand in under Reduce
/// Motion or if its typefaces fail to load.
enum ScreensaverStill {
    @MainActor private static var cache: [String: NSImage] = [:]

    @MainActor
    static func image(_ style: ScreensaverStyle, snowing: Bool) -> NSImage? {
        let name = "hero-\(style.rawValue)\(snowing ? "-snow" : "")"
        if let image = cache[name] { return image }
        #if SWIFT_PACKAGE
        let image = Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "ScreensaverStyles").flatMap(NSImage.init(contentsOf:))
        #else
        // The Xcode project flattens resources into Contents/Resources.
        let image = Bundle.main.image(forResource: name)
        #endif
        cache[name] = image
        return image
    }
}

/// The Screensaver page's colours: the screensaver's own room, warm for the rain and a cold
/// night for the snow, so the whole page looks like the screen it sets.
struct ScreensaverRoom {
    let ground, deck, key, cell, line: Color
    let text, secondary, muted: Color
    /// The lit key and the primary button.
    let accent, onAccent: Color

    static func of(snowing: Bool) -> ScreensaverRoom { snowing ? frost : rain }

    static let rain = ScreensaverRoom(
        ground: hex(0x1F1A17), deck: hex(0x171311), key: hex(0x2A2320), cell: hex(0x221D1A), line: .white.opacity(0.08),
        text: hex(0xF2EDE6), secondary: hex(0xA8A29E), muted: hex(0x6F6762),
        accent: hex(0xE0602F), onAccent: .white)

    static let frost = ScreensaverRoom(
        ground: hex(0x0B121A), deck: hex(0x080D13), key: hex(0x172330), cell: hex(0x15212D), line: .white.opacity(0.08),
        text: hex(0xE4F0FA), secondary: hex(0x8EA4B7), muted: hex(0x5C7286),
        accent: hex(0x9FD4FF), onAccent: hex(0x0B121A))

    private static func hex(_ value: UInt32) -> Color {
        Color(nsColor: .rgb(value))
    }
}

/// The page above the controls: the screensaver large and moving as it is set now, running
/// edge to edge up under the title bar and fading into its room, with a split-flap headline
/// that turns over when a choice changes.
struct ScreensaverScene: View {
    let style: ScreensaverStyle
    let snow: ScreensaverSnow
    let installed: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var snowing: Bool { snow.isSnowing(at: Date()) }
    private var room: ScreensaverRoom { .of(snowing: snowing) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            screen
            caption
                .padding(.horizontal, LanternPage.side)
                .padding(.top, 2)
                .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: The screen

    private var screen: some View {
        ZStack {
            room.ground
            design
                .id("\(style.rawValue)-\(snowing)")
                .transition(.opacity)
        }
        .animation(.easeInOut(duration: reduceMotion ? 0.1 : 0.45), value: "\(style.rawValue)-\(snowing)")
        .aspectRatio(16 / 10, contentMode: .fit)
        .frame(maxWidth: .infinity)
        // The screen glows out into the room: no frame, just a fade at the foot.
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [room.ground.opacity(0), room.ground], startPoint: .top, endPoint: .bottom)
                .frame(height: 90)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .topTrailing) {
            // The figures in the preview are made up; the real one shows yours.
            Text("SAMPLE FIGURES")
                .font(BrandFonts.mono(10, weight: .medium))
                .tracking(0.8)
                .foregroundStyle(.white.opacity(0.7))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.black.opacity(0.5), in: Capsule())
                .padding(.top, 40)
                .padding(.trailing, 16)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the screensaver: \(spoken)")
    }

    #if DEBUG
    /// Offscreen renders can't capture the moving preview, so tests ask for the still.
    static var stillsOnly = false
    #endif

    private var showsStill: Bool {
        #if DEBUG
        if Self.stillsOnly { return true }
        #endif
        return reduceMotion || !SaverPreviewView.available
    }

    /// The screensaver itself, moving. Under Reduce Motion it holds still, so the still stands in.
    @ViewBuilder
    private var design: some View {
        if showsStill {
            if let image = ScreensaverStill.image(style, snowing: snowing) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            LiveScreensaver(style: style, snow: snow)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Under the screen

    private var caption: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(installed ? "NOW SHOWING" : "READY TO INSTALL")
                    .font(BrandFonts.mono(10.5, weight: .semibold))
                    .tracking(1.4)
                    .foregroundStyle(installed ? room.accent : room.muted)
                    .fixedSize()
                Rectangle().fill(room.line).frame(height: 1)
            }
            FlapText(text: headline, count: Self.headlineCells, color: room.text, fill: room.cell, cellWidth: 15)
                .scaleEffect(1.25, anchor: .leading)
                .frame(height: 24, alignment: .leading)
                .padding(.vertical, 2)
            Text(style.summary)
                .font(BrandFonts.sans(13.5))
                .foregroundStyle(room.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(installed ? "Now showing" : "Ready to install"): \(spoken). \(style.summary)")
    }

    private static let headlineCells = 26

    /// "RAIN + LEADERBOARD IN SNOW", at most `headlineCells` long.
    private var headline: String {
        (style.showsLeaderboard ? "RAIN + LEADERBOARD" : "TOKEN RAIN") + (snowing ? " IN SNOW" : "")
    }

    private var spoken: String {
        snowing ? "\(style.title), in the snow" : style.title
    }
}

/// The page's controls, pinned to the bottom of the window so they never scroll away: the
/// leaderboard and snow choices as lit keys, then where things stand with the screensaver and
/// what to do about it: install it, or preview, open System Settings, remove.
struct ScreensaverDeck: View {
    /// What the setup line says.
    struct Status {
        var mark: Mark
        var title: String
        var detail: String
        /// Said in place of the detail, in red, when the last action failed.
        var problem: String?
    }

    enum Mark { case done, todo, warning, neutral }

    let style: ScreensaverStyle
    let snow: ScreensaverSnow
    /// The leaderboard needs an account; signed out, its keys are off and say why.
    let signedIn: Bool
    let installed: Bool
    let status: Status
    /// macOS shows this screensaver (or can't say), so a preview shows it.
    var canPreview = false
    var side: CGFloat = LanternPage.side
    let setStyle: (ScreensaverStyle) -> Void
    let setSnow: (ScreensaverSnow) -> Void
    var install: () -> Void = {}
    var preview: () -> Void = {}
    var openSettings: () -> Void = {}
    var remove: () -> Void = {}

    private var room: ScreensaverRoom { .of(snowing: snow.isSnowing(at: Date())) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 34) {
                choice("Leaderboard", note: signedIn ? "Lines, PRs and time, in turn" : "Sign in to show it") {
                    FlapKeys(options: [(false, "OFF"), (true, "ON")], selected: style.showsLeaderboard && signedIn,
                             label: "Leaderboard", room: room) { setStyle($0 ? .leaderboard : .matrix) }
                        .disabled(!signedIn)
                        .opacity(signedIn ? 1 : 0.45)
                }
                choice("Christmas snow", note: snow == .auto ? "Auto snows 1 Dec to 6 Jan" : snow == .on ? "Snows all year" : "Rain all year") {
                    FlapKeys(options: ScreensaverSnow.allCases.map { ($0, $0.title.uppercased()) }, selected: snow,
                             label: "Christmas snow", room: room, set: setSnow)
                }
                Spacer(minLength: 0)
            }
            Rectangle().fill(room.line).frame(height: 1)
            HStack(spacing: 12) {
                mark(status.mark)
                VStack(alignment: .leading, spacing: 2) {
                    Text(status.title)
                        .font(BrandFonts.sans(13.5, weight: .semibold))
                        .foregroundStyle(room.text)
                    Text(status.problem ?? status.detail)
                        .font(BrandFonts.sans(12))
                        .foregroundStyle(status.problem == nil ? room.secondary : Color(nsColor: .rgb(0xFF8A80)))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                actions.fixedSize()
            }
        }
        .padding(.horizontal, side)
        .padding(.top, 18)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity)
        .background(room.deck)
        .overlay(alignment: .top) { Rectangle().fill(room.line).frame(height: 1) }
        .shadow(color: .black.opacity(0.35), radius: 18, y: -6)
    }

    @ViewBuilder
    private var actions: some View {
        if !installed {
            DeckButton(title: "Install", primary: true, room: room, action: install)
                .accessibilityLabel("Install the screensaver")
        } else {
            HStack(spacing: 2) {
                if canPreview {
                    DeckButton(title: "Preview", primary: true, room: room, action: preview)
                        .accessibilityLabel("Preview full screen")
                        .accessibilityHint("Starts the screensaver now; move the mouse to stop it")
                }
                // Without a preview, choosing LobsterOne in System Settings is the next step.
                DeckButton(title: "Open System Settings", primary: !canPreview, room: room, action: openSettings)
                    .accessibilityLabel("Open Screen Saver in System Settings")
                DeckBin(room: room, action: remove)
            }
            .padding(4)
            .background(room.key, in: Capsule())
        }
    }

    private func choice<Control: View>(_ title: String, note: String, @ViewBuilder control: () -> Control) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(BrandFonts.mono(10.5, weight: .semibold))
                .tracking(1.4)
                .foregroundStyle(room.secondary)
                .fixedSize()
            control()
            Text(note)
                .font(BrandFonts.sans(11.5))
                .foregroundStyle(room.muted)
                .lineLimit(1)
                .fixedSize()
        }
        .accessibilityElement(children: .contain)
    }

    private func mark(_ mark: Mark) -> some View {
        ZStack {
            switch mark {
            case .done:
                Circle().fill(PopoverPalette.seagrass)
                LineGlyph(data: HorizonGlyphs.check, size: 13, lineWidth: 2.4).foregroundStyle(.white)
            case .todo:
                Circle().strokeBorder(room.muted, lineWidth: 1.5)
                Text("1").font(BrandFonts.sans(12, weight: .bold)).foregroundStyle(room.secondary)
            case .warning:
                Circle().fill(Color(nsColor: .rgb(0x5A4220)))
                LineGlyph(data: HorizonGlyphs.warning, size: 13, lineWidth: 2.2).foregroundStyle(Color(nsColor: .rgb(0xFFC56B)))
            case .neutral:
                Circle().strokeBorder(room.muted, lineWidth: 1.5)
                Circle().fill(room.muted).frame(width: 6, height: 6)
            }
        }
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
    }
}

/// A short set of choices as keys with split-flap faces, like the menu bar's departure board.
/// The chosen key is lit; the others sit dark until the pointer comes near.
private struct FlapKeys<Value: Hashable>: View {
    let options: [(Value, String)]
    let selected: Value
    let label: String
    let room: ScreensaverRoom
    let set: (Value) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(options, id: \.0) { value, title in
                FlapKey(title: title, lit: value == selected, room: room) { set(value) }
                    .accessibilityLabel("\(label): \(title.capitalized)")
                    .accessibilityAddTraits(value == selected ? .isSelected : [])
            }
        }
    }
}

private struct FlapKey: View {
    let title: String
    let lit: Bool
    let room: ScreensaverRoom
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 1) {
                ForEach(Array(title.enumerated()), id: \.offset) { _, character in
                    face(character)
                }
            }
            .padding(.horizontal, 9)
            .frame(minWidth: 62)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 8).fill(lit ? room.accent : room.key))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(hovering && !lit ? 0.18 : 0)))
            .shadow(color: lit ? room.accent.opacity(0.45) : .clear, radius: 10)
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(LanternPress(depth: 0.95))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.18), value: lit)
    }

    /// One flap: a card a shade darker than the key, its letter, and the seam across it.
    private func face(_ character: Character) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 2.5).fill(lit ? Color.black.opacity(0.14) : room.cell)
            Text(String(character))
                .font(BrandFonts.mono(13.5, weight: .bold))
                .foregroundStyle(lit ? room.onAccent : (hovering ? room.text : room.secondary))
            Rectangle().fill(Color.black.opacity(lit ? 0.16 : 0.5)).frame(height: 1)
        }
        .frame(width: 16, height: 25)
    }
}

/// A button on the dark deck: lit for the next step, quiet otherwise.
private struct DeckButton: View {
    let title: String
    var primary = false
    let room: ScreensaverRoom
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(BrandFonts.sans(13.5, weight: .bold))
                .foregroundStyle(primary ? room.onAccent : room.text)
                .padding(.horizontal, primary ? 18 : 14)
                .frame(height: 34)
                .background(background, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(LanternPress())
        .onHover { hovering = $0 }
    }

    private var background: Color {
        if primary { return hovering ? room.accent.opacity(0.85) : room.accent }
        return hovering ? .white.opacity(0.08) : .clear
    }
}

/// Remove, as a bin; red under the pointer.
private struct DeckBin: View {
    let room: ScreensaverRoom
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            LineGlyph(data: HorizonGlyphs.trash, size: 17, lineWidth: 1.8)
                .foregroundStyle(hovering ? Color(nsColor: .rgb(0xFF8A80)) : room.secondary)
                .frame(width: 34, height: 34)
                .background(hovering ? Color.white.opacity(0.08) : .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(LanternPress())
        .onHover { hovering = $0 }
        .help("Remove the screensaver")
        .accessibilityLabel("Remove the screensaver")
    }
}
