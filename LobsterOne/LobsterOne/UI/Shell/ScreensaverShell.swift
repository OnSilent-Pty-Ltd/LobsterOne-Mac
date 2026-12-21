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

/// The Screensaver page's top half: the screensaver large and moving, as it is set now, and
/// the two choices under it, the leaderboard and snow. Each change shows at once.
struct ScreensaverGallery: View {
    let style: ScreensaverStyle
    let snow: ScreensaverSnow
    let installed: Bool
    /// False when macOS is known to show another screensaver, so a preview would show that one.
    let canPreview: Bool
    /// The leaderboard needs an account; signed out, its switch is off and says why.
    let signedIn: Bool
    let setStyle: (ScreensaverStyle) -> Void
    let setSnow: (ScreensaverSnow) -> Void
    let preview: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var snowing: Bool { snow.isSnowing(at: Date()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            hero
            details.padding(.top, 14)
            options.padding(.top, 14)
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

            HStack(spacing: 10) {
                if installed && canPreview {
                    LanternButton(title: "Preview full screen", action: preview)
                        .overlay(Capsule().strokeBorder(LanternPalette.cardLine).allowsHitTesting(false))
                        .accessibilityHint("Starts the screensaver now; move the mouse to stop it")
                }
                // Before install the choice is only what Install will use, so it isn't "showing".
                LanternTag(text: installed ? "SHOWING" : "CHOSEN", good: installed)
            }
        }
        .foregroundStyle(LanternPalette.text)
        .frame(minHeight: 48)
    }

    private var options: some View {
        VStack(spacing: 0) {
            option("Leaderboard",
                   detail: signedIn
                       ? "Today's board beside the rain, or under it on a tall screen."
                       : "Sign in to LobsterOne to show today's board beside the rain.") {
                Toggle("Leaderboard", isOn: Binding(
                    get: { style.showsLeaderboard && signedIn },
                    set: { setStyle($0 ? .leaderboard : .matrix) }))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
                    .tint(PopoverPalette.brand)
                    .disabled(!signedIn)
            }
            Rectangle().fill(PopoverPalette.divider).frame(height: 1)
            option("Christmas snow",
                   detail: "Snowflakes in cold blues in place of the rain. Auto snows from 1 December to 6 January.") {
                SnowSwitch(snow: snow, set: setSnow)
            }
        }
        .foregroundStyle(LanternPalette.text)
        .lanternGroup()
    }

    private func option<Control: View>(_ title: String, detail: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(BrandFonts.sans(13.5, weight: .semibold))
                Text(detail)
                    .font(BrandFonts.sans(12.5))
                    .foregroundStyle(PopoverPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            control()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(minHeight: 56)
    }
}

/// "Auto | On | Off" for the snow.
private struct SnowSwitch: View {
    let snow: ScreensaverSnow
    let set: (ScreensaverSnow) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ScreensaverSnow.allCases, id: \.self) { value in
                let selected = value == snow
                Button { set(value) } label: {
                    Text(value.title)
                        .font(BrandFonts.sans(12.5, weight: .semibold))
                        .foregroundStyle(selected ? PopoverPalette.onBrand : PopoverPalette.secondary)
                        .frame(width: 46, height: 24)
                        .background(selected ? PopoverPalette.brand : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                        .contentShape(RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Christmas snow: \(value.title)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .lanternGroup(12)
    }
}
