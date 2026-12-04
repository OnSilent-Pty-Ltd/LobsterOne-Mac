import AppKit
import SwiftUI

/// The pieces of the Sounds page: a pack's picture at any size, a tile in the gallery, and the
/// sound a pack is introduced by in the scene.

/// A pack's cover as a print: the whole picture, rounded, with a soft glow behind it so the
/// cream art lifts off the cream scene. The art is landscape with drawings near its edges (Red
/// Alert's airship), so it is shown whole rather than cropped into an arch like a portrait.
struct SoundPackArt: View {
    let pack: SoundPack
    var width: CGFloat
    var radius: CGFloat = 12
    var glow = true

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        ZStack {
            LanternPalette.cardQuiet
            if let art = SoundPackCover.art(pack.id) {
                Image(nsImage: art).resizable().interpolation(.high).scaledToFill()
            }
        }
        .frame(width: width, height: (width * 2 / 3).rounded())
        .clipShape(shape)
        .overlay(shape.strokeBorder(LanternPalette.cardLine))
        .background(shape.fill(LanternPalette.card).shadow(color: .black.opacity(glow ? 0.13 : 0), radius: width / 14))
        .accessibilityHidden(true)
    }
}

/// One pack in the gallery: its picture and name. The one the scene shows gets the cream fill;
/// the one in use is named so and gets a short orange mark, so it reads without colour alone.
struct SoundPackTile: View {
    let pack: SoundPack
    var showing = false
    var inUse = false
    /// What the pack in use is called under its name: "Chosen" while sounds are off.
    var inUseTitle = "In use"
    let play: () -> Void
    let action: () -> Void
    @State private var hovering = false

    static let width: CGFloat = 140
    static let artWidth: CGFloat = 120

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                SoundPackArt(pack: pack, width: Self.artWidth, radius: 9, glow: false)
                    .padding(.bottom, 9)
                Text(pack.name)
                    .font(BrandFonts.sans(13.5, weight: .semibold))
                    .foregroundStyle(LanternPalette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(inUseTitle)
                    .font(BrandFonts.sans(11.5, weight: .semibold))
                    .foregroundStyle(PopoverPalette.brandText)
                    .padding(.top, 1)
                    .padding(.bottom, 3)
                    .opacity(inUse ? 1 : 0)
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 10)
            .frame(width: Self.width)
            .background(background, in: RoundedRectangle(cornerRadius: 14))
            .overlay(alignment: .bottom) {
                Capsule()
                    .fill(PopoverPalette.brand)
                    .frame(width: inUse ? 26 : 0, height: 3)
                    .padding(.bottom, 4)
            }
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(LanternPress(depth: 0.97))
        // The play button sits over the picture, outside the tile's own button, so a click on it
        // plays the sample without also showing the pack.
        .overlay(alignment: .top) {
            if hovering {
                Button(action: play) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(PopoverPalette.brandText)
                        .offset(x: 1)
                        .frame(width: 32, height: 32)
                        .background(PopoverPalette.background, in: Circle())
                        .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                        .contentShape(Circle())
                }
                .buttonStyle(LanternPress())
                .frame(width: Self.artWidth, height: Self.artWidth * 2 / 3)
                .padding(.top, 10)
                .help("Play a sample")
                .accessibilityLabel("Play a sample of the \(pack.name) pack")
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .onHover { hovering = $0 }
        .help(pack.detail)
        .accessibilityLabel(inUse ? "\(pack.name) pack, \(inUseTitle.lowercased()). \(pack.detail)" : "\(pack.name) pack. \(pack.detail)")
        .accessibilityAddTraits(showing ? .isSelected : [])
        // Hover is out of reach for VoiceOver and the keyboard, so the sample is an action too.
        .accessibilityAction(named: "Play a sample", play)
    }

    private var background: Color {
        if showing { return LanternPalette.ground }
        return hovering ? LanternPalette.cardQuiet : .clear
    }
}

/// The scene's quiet stand-in for the dark button when the pack shown is the one in use.
/// "Chosen" while sounds are off, since nothing is in use then.
struct SoundPackInUse: View {
    var title = "In use"

    var body: some View {
        HStack(spacing: 6) {
            LineGlyph(data: HorizonGlyphs.check, size: 13, lineWidth: 2.4)
            Text(title)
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
enum SoundPackHeadline {
    /// How wide the scene's second line may run before it meets the picture, at the narrowest
    /// page (the window at its smallest, sidebar open).
    static let room: CGFloat = 320

    /// The moment whose sound introduces a pack in the scene, and plays as its sample: the
    /// first, in this order, whose name fits the scene's second line at full size. Asking for
    /// permission comes first because it is the sound people hear most and notice most.
    static func cue(for pack: SoundPack) -> SoundCue {
        let order: [SoundCue] = [.needsPermission, .finished, .waiting, .sessionStart, .planApproved]
        return order.first { width(line(pack.sound(for: $0))) <= room }
            ?? order.min { width(line(pack.sound(for: $0))) < width(line(pack.sound(for: $1))) } ?? .finished
    }

    /// "Unit ready." for the set of Unit ready 1 to 3; a name that ends in a question mark keeps it.
    static func line(_ sound: SoundChoice) -> String {
        var name = sound.familyLabel
        if name.hasPrefix("Garry: ") { name = String(name.dropFirst("Garry: ".count)) }
        return name.last.map { ".?!".contains($0) } == true ? name : name + "."
    }

    private static var cache: [String: CGFloat] = [:]

    /// The text's width on one line at the scene's headline size.
    private static func width(_ text: String) -> CGFloat {
        if let known = cache[text] { return known }
        let font = BrandFonts.nsSans(46, weight: .heavy)
        let width = NSAttributedString(string: text, attributes: [.font: font, .kern: -0.03 * 46]).size().width
        cache[text] = width
        return width
    }
}
