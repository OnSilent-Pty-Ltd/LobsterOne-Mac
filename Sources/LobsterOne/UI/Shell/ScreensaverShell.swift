import AppKit
import SwiftUI

/// A picture of each screensaver design, large enough to judge it by. Drawn by the screensaver's
/// own code at 1440 x 900 with sample figures, then scaled to 1200 x 750 (16:10, a MacBook
/// screen). The slideshow shows the designs moving (`LiveScreensaver`); these fill the film
/// strip, and stand in for the live one under Reduce Motion or if its art fails to load.
enum ScreensaverStill {
    @MainActor private static var cache: [ScreensaverStyle: NSImage] = [:]

    @MainActor
    static func image(_ style: ScreensaverStyle) -> NSImage? {
        if let image = cache[style] { return image }
        let name = "hero-\(style.rawValue)"
        #if SWIFT_PACKAGE
        let image = Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "ScreensaverStyles").flatMap(NSImage.init(contentsOf:))
        #else
        // The Xcode project flattens resources into Contents/Resources.
        let image = Bundle.main.image(forResource: name)
        #endif
        cache[style] = image
        return image
    }
}

/// The Screensaver page's slideshow: one design large, arrows and dots to move through the
/// others, what it is and a way to use it, and a strip of all of them underneath.
struct ScreensaverGallery: View {
    @Binding var browsing: ScreensaverStyle
    /// The design LobsterOne shows (or will, once installed).
    let chosen: ScreensaverStyle
    let installed: Bool
    /// False when macOS is known to show another screensaver, so a preview would show that one.
    let canPreview: Bool
    let use: (ScreensaverStyle) -> Void
    let preview: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    /// Which way the last move went, so the next design slides in from that side.
    @State private var forward = true
    @FocusState private var focused: Bool

    private let styles = ScreensaverStyle.allCases

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            hero
            dots.padding(.top, 10)
            details.padding(.top, 6)
            strip.padding(.top, 16)
        }
    }

    // MARK: Hero

    private var hero: some View {
        ZStack {
            Color(nsColor: SaverBackdrop.color)
            heroDesign(browsing)
                .id(browsing)
                .transition(slide)
        }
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
        .overlay { arrows }
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.06)).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
        .onHover { hovering = $0 }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { step(-1); return .handled }
        .onKeyPress(.rightArrow) { step(1); return .handled }
        .onTapGesture { focused = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Preview of \(browsing.title), design \(index + 1) of \(styles.count)")
        // VoiceOver moves through the designs by swiping up and down, whether or not the arrows show.
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
    }

    /// The design itself, moving. Under Reduce Motion it holds still, so the still stands in.
    @ViewBuilder
    private func heroDesign(_ style: ScreensaverStyle) -> some View {
        if reduceMotion || !SaverPreviewView.available {
            still(style)
        } else {
            LiveScreensaver(style: style, cornerRadius: 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityHidden(true)
        }
    }

    private func still(_ style: ScreensaverStyle) -> some View {
        Group {
            if let image = ScreensaverStill.image(style) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                Text(style.title)
                    .font(BrandFonts.sans(15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
    }

    private var slide: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                           removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity))
    }

    /// Shown on hover or while the slideshow has keyboard focus; VoiceOver also has the
    /// adjustable action above.
    private var arrows: some View {
        HStack {
            arrow(-1)
            Spacer()
            arrow(1)
        }
        .padding(.horizontal, 14)
        .opacity(hovering || focused ? 1 : 0)
        .animation(.easeOut(duration: 0.18), value: hovering)
    }

    private func arrow(_ direction: Int) -> some View {
        Button { step(direction) } label: {
            LineGlyph(data: HorizonGlyphs.chevronDown, size: 16, lineWidth: 2.2)
                .rotationEffect(.degrees(direction < 0 ? 90 : -90))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(.black.opacity(0.5), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.14)))
                .contentShape(Circle())
        }
        .buttonStyle(LanternPress(depth: 0.92))
        .accessibilityLabel(direction < 0 ? "Previous design" : "Next design")
        .accessibilityValue(styles[wrapped(index + direction)].title)
    }

    // MARK: Under the hero

    private var dots: some View {
        HStack(spacing: 8) {
            ForEach(Array(styles.enumerated()), id: \.element) { offset, style in
                Button { go(to: style) } label: {
                    Capsule()
                        .fill(style == browsing ? LanternPalette.ink : LanternPalette.cardLineHover)
                        .frame(width: style == browsing ? 18 : 7, height: 7)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(style.title), design \(offset + 1) of \(styles.count)")
                .accessibilityAddTraits(style == browsing ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: browsing)
    }

    private var details: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(browsing.title)
                    .font(BrandFonts.sans(20, weight: .bold))
                    .tracking(-0.2)
                Text(browsing.summary)
                    .font(BrandFonts.sans(13))
                    .foregroundStyle(LanternPalette.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            if browsing == chosen {
                HStack(spacing: 10) {
                    if installed && canPreview {
                        LanternButton(title: "Preview full screen", action: preview)
                            .overlay(Capsule().strokeBorder(LanternPalette.cardLine).allowsHitTesting(false))
                            .accessibilityHint("Starts the screensaver now; move the mouse to stop it")
                    }
                    // Before install the choice is only what Install will use, so it isn't "showing".
                    LanternTag(text: installed ? "SHOWING" : "CHOSEN", good: installed)
                }
            } else {
                LanternButton(title: "Use this design", primary: true) { use(browsing) }
                    .accessibilityLabel("Use \(browsing.title)")
            }
        }
        .foregroundStyle(LanternPalette.text)
        .frame(minHeight: 48)
    }

    // MARK: Film strip

    private var strip: some View {
        HStack(alignment: .top, spacing: 16) {
            ForEach(styles, id: \.self) { style in
                Button { go(to: style) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        still(style)
                            .aspectRatio(16 / 10, contentMode: .fit)
                            .background(Color(nsColor: SaverBackdrop.color))
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(style == browsing ? PopoverPalette.brand : .clear, lineWidth: 2)
                                    .padding(-4))
                        HStack(spacing: 5) {
                            Text(style.title)
                                .font(BrandFonts.sans(12, weight: style == browsing ? .bold : .medium))
                                .foregroundStyle(style == browsing ? LanternPalette.text : LanternPalette.secondary)
                                .lineLimit(1)
                            if style == chosen && installed {
                                Circle().fill(PopoverPalette.seagrass).frame(width: 6, height: 6)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(LanternPress(depth: 0.97))
                .frame(width: 112)
                .accessibilityLabel("\(style.title)\(style == chosen && installed ? ", showing" : "")")
                .accessibilityAddTraits(style == browsing ? .isSelected : [])
            }
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Moving

    private var index: Int { styles.firstIndex(of: browsing) ?? 0 }

    private func wrapped(_ i: Int) -> Int { (i % styles.count + styles.count) % styles.count }

    private func step(_ direction: Int) {
        move(to: styles[wrapped(index + direction)], forward: direction > 0)
    }

    private func go(to style: ScreensaverStyle) {
        guard style != browsing else { return }
        move(to: style, forward: (styles.firstIndex(of: style) ?? 0) > index)
    }

    private func move(to style: ScreensaverStyle, forward: Bool) {
        self.forward = forward
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.9)) {
            browsing = style
        }
    }
}

/// The screensaver's ground colour, so a still never shows a light edge while it loads or slides.
private enum SaverBackdrop {
    static let color = NSColor(srgbRed: 0x1F / 255, green: 0x1A / 255, blue: 0x17 / 255, alpha: 1)
}
