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

/// The Screensaver page's top half: the screensaver large and moving, as it is set now. The
/// choices that change it sit in `ScreensaverControlBar`, pinned under the page.
struct ScreensaverGallery: View {
    let style: ScreensaverStyle
    let snow: ScreensaverSnow
    let installed: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var snowing: Bool { snow.isSnowing(at: Date()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            hero
            details.padding(.top, 14)
        }
    }

    // MARK: Hero

    private var hero: some View {
        ZStack {
            Color(nsColor: snowing ? SaverTheme.frost.background : SaverTheme.rain.background)
            heroDesign
                .id("\(style.rawValue)-\(snowing)")
                .transition(.opacity)
        }
        .animation(.easeInOut(duration: reduceMotion ? 0.1 : 0.35), value: "\(style.rawValue)-\(snowing)")
        .aspectRatio(16 / 10, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(alignment: .bottomTrailing) {
            // The figures in the preview are made up; the real one shows yours.
            Text("SAMPLE FIGURES")
                .font(BrandFonts.mono(10, weight: .medium))
                .tracking(0.8)
                .foregroundStyle(.white.opacity(0.6))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.black.opacity(0.55), in: Capsule())
                .padding(12)
                .accessibilityHidden(true)
        }
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.06)).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the screensaver: \(title)")
    }

    /// The screensaver itself, moving. Under Reduce Motion it holds still, so the still stands in.
    @ViewBuilder
    private var heroDesign: some View {
        if reduceMotion || !SaverPreviewView.available {
            Group {
                if let image = ScreensaverStill.image(style, snowing: snowing) {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                } else {
                    Text(title)
                        .font(BrandFonts.sans(15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            LiveScreensaver(style: style, snow: snow, cornerRadius: 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Under the hero

    private var title: String {
        snowing ? "\(style.title), in the snow" : style.title
    }

    private var details: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(BrandFonts.sans(20, weight: .bold))
                    .tracking(-0.2)
                Text(style.summary)
                    .font(BrandFonts.sans(13))
                    .foregroundStyle(LanternPalette.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            // Before install the choice is only what Install will use, so it isn't "showing".
            LanternTag(text: installed ? "SHOWING" : "CHOSEN", good: installed)
        }
        .foregroundStyle(LanternPalette.text)
        .frame(minHeight: 48)
    }
}

/// The page's controls, pinned to the bottom of the window so they never scroll away: the
/// leaderboard and snow choices, then where things stand with the screensaver and its actions
/// in one place: install it, or preview, open System Settings, remove. Choices show in the
/// preview above at once.
struct ScreensaverControlBar: View {
    /// What the setup line says: installed and chosen, or what still needs doing.
    struct Status {
        var mark: SettingsStepMark.Mark
        var title: String
        var detail: String
        /// Said in place of the detail, in red, when the last action failed.
        var problem: String?
    }

    let style: ScreensaverStyle
    let snow: ScreensaverSnow
    /// The leaderboard needs an account; signed out, its choice is off and says why.
    let signedIn: Bool
    let installed: Bool
    let status: Status
    /// macOS shows this screensaver (or can't say), so a preview shows it.
    var canPreview = false
    var side: CGFloat = 24
    let setStyle: (ScreensaverStyle) -> Void
    let setSnow: (ScreensaverSnow) -> Void
    var install: () -> Void = {}
    var preview: () -> Void = {}
    var openSettings: () -> Void = {}
    var remove: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 28) {
                choice("Leaderboard", note: signedIn ? "Lines, PRs, time" : "Sign in to show it") {
                    ChoicePills(options: [(false, "Off"), (true, "On")], selected: style.showsLeaderboard && signedIn,
                                label: "Leaderboard") { setStyle($0 ? .leaderboard : .matrix) }
                        .disabled(!signedIn)
                        .opacity(signedIn ? 1 : 0.5)
                }
                choice("Christmas snow", note: snow == .auto ? "Auto: 1 Dec to 6 Jan" : " ") {
                    ChoicePills(options: ScreensaverSnow.allCases.map { ($0, $0.title) }, selected: snow,
                                label: "Christmas snow", set: setSnow)
                }
                Spacer(minLength: 0)
            }
            Group {
                Rectangle().fill(LanternPalette.cardLine).frame(height: 1)
                HStack(spacing: 12) {
                    SettingsStepMark(mark: status.mark)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(status.title)
                            .font(BrandFonts.sans(13.5, weight: .semibold))
                        Text(status.problem ?? status.detail)
                            .font(BrandFonts.sans(12))
                            .foregroundStyle(status.problem == nil ? LanternPalette.secondary : PopoverPalette.criticalText)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    if !installed {
                        LanternButton(title: "Install", primary: true, action: install)
                            .accessibilityLabel("Install the screensaver")
                    } else {
                    LanternActions {
                        if canPreview {
                            LanternButton(title: "Preview", primary: true, action: preview)
                                .accessibilityLabel("Preview full screen")
                                .accessibilityHint("Starts the screensaver now; move the mouse to stop it")
                        }
                        // Without a preview, choosing LobsterOne in System Settings is the next step.
                        LanternButton(title: "Open System Settings", primary: !canPreview, action: openSettings)
                            .accessibilityLabel("Open Screen Saver in System Settings")
                        RemoveButton(action: remove)
                    }
                    .fixedSize()
                    }
                }
            }
        }
        .padding(.horizontal, side)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .background(LanternPalette.card)
        .overlay(alignment: .top) { Rectangle().fill(LanternPalette.cardLine).frame(height: 1) }
        .shadow(color: .black.opacity(0.06), radius: 10, y: -4)
        .foregroundStyle(LanternPalette.text)
    }

    private func choice<Control: View>(_ title: String, note: String, @ViewBuilder control: () -> Control) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(BrandFonts.sans(13.5, weight: .bold))
                .fixedSize()
            control()
            Text(note)
                .font(BrandFonts.sans(11.5))
                .foregroundStyle(LanternPalette.secondary)
                .lineLimit(1)
                .fixedSize()
        }
        .accessibilityElement(children: .contain)
    }
}

/// A bin in a round chip, last in the action group; red under the pointer.
private struct RemoveButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            LineGlyph(data: HorizonGlyphs.trash, size: 17, lineWidth: 1.8)
                .foregroundStyle(hovering ? PopoverPalette.criticalText : LanternPalette.text)
                .frame(width: 34, height: 34)
                .background(hovering ? LanternPalette.chipHover : .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(LanternPress())
        .onHover { hovering = $0 }
        .help("Remove the screensaver")
        .accessibilityLabel("Remove the screensaver")
    }
}

/// Large pill buttons for a short set of choices, the chosen one filled in the brand colour.
private struct ChoicePills<Value: Hashable>: View {
    let options: [(Value, String)]
    let selected: Value
    let label: String
    let set: (Value) -> Void

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options, id: \.0) { value, title in
                let chosen = value == selected
                Button { set(value) } label: {
                    Text(title)
                        .font(BrandFonts.sans(13.5, weight: .bold))
                        .foregroundStyle(chosen ? PopoverPalette.onBrand : LanternPalette.text)
                        .frame(minWidth: 58)
                        .frame(height: 32)
                        .background(chosen ? PopoverPalette.brand : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(LanternPress(depth: 0.96))
                .accessibilityLabel("\(label): \(title)")
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .padding(3)
        .background(LanternPalette.actions, in: Capsule())
    }
}
