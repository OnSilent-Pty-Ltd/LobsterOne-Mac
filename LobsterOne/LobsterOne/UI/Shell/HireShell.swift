import AppKit
import SwiftUI

/// The pieces of Crew › Hire: the arch at any size, a tile in the line-up, the copyable first
/// job, and the scene's second line.

/// A portrait in an arch, like `CrewArch` on Today, but at any width: large in the scene, small
/// in the line-up. A dashed empty arch with a plus stands for someone not written yet.
struct HireArch: View {
    let face: String?
    let name: String
    var width: CGFloat
    var height: CGFloat
    /// The empty arch for "Someone new", drawn instead of a portrait.
    var empty = false
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: width / 2, topTrailingRadius: width / 2)
        Group {
            if empty {
                LineGlyph(data: HorizonGlyphs.plus, size: width * 0.34, lineWidth: 2)
                    .foregroundStyle(PopoverPalette.brandText)
                    .frame(width: width, height: height)
                    .background(LanternPalette.cardQuiet, in: shape)
                    .overlay(shape.inset(by: 0.75).stroke(LanternPalette.cardLineHover, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
            } else {
                portrait
                    .frame(width: width, height: height)
                    .clipShape(shape)
                    // No outline: a soft glow behind the arch lifts the cream portrait off a cream ground.
                    .background(shape.fill(LanternPalette.card).shadow(color: .black.opacity(0.13), radius: width / 9))
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var portrait: some View {
        // Resampled to the arch's height once, so the ink lines stay dark (see CrewPortrait).
        if let face, let image = CrewPortrait.image(face, pixels: Int((height * displayScale).rounded())) {
            Image(decorative: image, scale: displayScale)
                .resizable()
                .scaledToFill()
        } else {
            Text(String(name.prefix(1)).uppercased())
                .font(BrandFonts.sans(width * 0.42, weight: .semibold))
                .foregroundStyle(PopoverPalette.brandText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(PopoverPalette.blush)
        }
    }
}

/// One person in the line-up: arch, name, and their job or that they are already on the crew.
struct HireTile: View {
    let face: String?
    let name: String
    let job: String
    var selected = false
    var hired = false
    var empty = false
    let action: () -> Void
    @State private var hovering = false

    static let width: CGFloat = 104

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                HireArch(face: face, name: name, width: 62, height: 74, empty: empty)
                    .opacity(hired ? 0.6 : 1)
                    .padding(.bottom, 9)
                Text(name)
                    .font(BrandFonts.sans(13.5, weight: .semibold))
                    .foregroundStyle(hired ? LanternPalette.secondary : LanternPalette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if hired {
                    LanternTag(text: "ON THE CREW", good: true)
                        .scaleEffect(0.9)
                        .padding(.top, 2)
                } else {
                    Text(job)
                        .font(BrandFonts.sans(11.5))
                        .foregroundStyle(LanternPalette.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .padding(.top, 1)
                        .padding(.bottom, 3)
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 14)
            .padding(.bottom, 12)
            .frame(width: Self.width)
            .background(background, in: RoundedRectangle(cornerRadius: 14))
            // The picked one also gets a short orange mark, so it reads without colour contrast alone.
            .overlay(alignment: .bottom) {
                Capsule()
                    .fill(PopoverPalette.brand)
                    .frame(width: selected ? 26 : 0, height: 3)
                    .padding(.bottom, 4)
            }
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(LanternPress(depth: 0.97))
        .onHover { hovering = $0 }
        .accessibilityLabel(hired ? "\(name), \(job), already on the crew" : "\(name), \(job)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var background: Color {
        if selected { return LanternPalette.ground }
        return hovering ? LanternPalette.cardQuiet : .clear
    }
}

/// What to say in Claude Code, in the code face, with a button that copies it.
struct HireFirstJob: View {
    let text: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: 8) {
            Text(text)
                .font(BrandFonts.mono(12))
                .textSelection(.enabled)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: copy) {
                HStack(spacing: 5) {
                    LineGlyph(data: copied ? HorizonGlyphs.check : HorizonGlyphs.copy, size: 13, lineWidth: 2)
                    Text(copied ? "Copied" : "Copy")
                }
                .font(BrandFonts.sans(12, weight: .semibold))
                .foregroundStyle(copied ? PopoverPalette.successText : LanternPalette.text)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(LanternPalette.card, in: Capsule())
                .overlay(Capsule().strokeBorder(LanternPalette.cardLine))
                .contentShape(Capsule())
            }
            .buttonStyle(LanternPress())
            .accessibilityLabel(copied ? "Copied" : "Copy \(text)")
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(LanternPalette.cardQuiet, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(LanternPalette.cardLine))
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}

/// The scene's quiet stand-in for the dark button when the one picked is already hired.
struct HireOnCrew: View {
    var body: some View {
        HStack(spacing: 6) {
            LineGlyph(data: HorizonGlyphs.check, size: 13, lineWidth: 2.4)
            Text("On the crew")
        }
        .font(BrandFonts.sans(13.5, weight: .semibold))
        .foregroundStyle(PopoverPalette.successText)
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(PopoverPalette.successBackground, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

@MainActor
enum HireHeadline {
    /// The scene's second line: the person's own words when they fit the scene's two lines at
    /// full size, else who they are in town. Shrinking the type per person would make the
    /// line-up jumpy, so a long quote moves to the card instead.
    static func accent(quote: String, townJob: String) -> (text: String, isQuote: Bool) {
        let quoted = "\u{201C}\(quote)\u{201D}"
        if lines(quoted) <= 2 { return (quoted, true) }
        return (townJob.prefix(1).uppercased() + townJob.dropFirst() + ".", false)
    }

    private static var cache: [String: Int] = [:]

    /// Lines the text takes at the scene's headline size in its 400 point column.
    private static func lines(_ text: String) -> Int {
        if let known = cache[text] { return known }
        let font = BrandFonts.nsSans(46, weight: .heavy)
        let string = NSAttributedString(string: text, attributes: [.font: font, .kern: -0.03 * 46])
        let box = string.boundingRect(with: CGSize(width: 400, height: 1000), options: [.usesLineFragmentOrigin, .usesFontLeading])
        let line = NSLayoutManager().defaultLineHeight(for: font)
        let count = max(1, Int((box.height / line).rounded()))
        cache[text] = count
        return count
    }
}
