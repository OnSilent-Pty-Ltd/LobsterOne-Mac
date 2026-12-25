import AppKit
import SwiftUI

/// The Disk window's drawings: a thin ink line, one Lobster fill, and room around them. Each is two
/// pictures laid over one another, the line and the fill, both stencils: the app colours them, so
/// they follow light and dark with the rest of the window. Cut from one generated sheet
/// (`Resources/Disk`), which is why they share a hand.
struct DiskArt: View {
    enum Kind: String { case box, branches, sheets, clock, bubbles, stack, hammer, parcel }

    let kind: Kind
    var width: CGFloat = 150
    var glow = false

    var body: some View {
        SpotArt(name: "disk-\(kind.rawValue)", folder: "Disk", width: width, glow: glow)
    }
}

/// One drawing from a set under `Resources/<folder>`, stored as `<name>-ink.png` and `<name>-fill.png`.
struct SpotArt: View {
    let name: String
    let folder: String
    var width: CGFloat = 150
    /// The fill breathes slowly, for a drawing of something at work: a lit lighthouse, a box being emptied.
    var glow = false
    @State private var dim = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isOnScreen) private var onScreen

    var body: some View {
        if let ink = Self.image(name + "-ink", folder), let fill = Self.image(name + "-fill", folder), ink.size.width > 0 {
            ZStack {
                Image(nsImage: fill).resizable().renderingMode(.template).foregroundStyle(PopoverPalette.brand)
                    .opacity(dim ? 0.45 : 1)
                Image(nsImage: ink).resizable().renderingMode(.template).foregroundStyle(PopoverPalette.text)
            }
            .frame(width: width, height: width * ink.size.height / ink.size.width)
            .accessibilityHidden(true)
            .onAppear { breathe(glow && onScreen) }
            .onChange(of: glow && onScreen) { _, on in breathe(on) }
        }
    }

    private func breathe(_ on: Bool) {
        guard on, !reduceMotion else {
            withAnimation(.easeOut(duration: 0.3)) { dim = false }
            return
        }
        withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { dim = true }
    }

    @MainActor private static var cache: [String: NSImage] = [:]

    @MainActor
    private static func image(_ name: String, _ folder: String) -> NSImage? {
        if let known = cache[name] { return known }
        #if SWIFT_PACKAGE
        let url = Bundle.module.url(forResource: name, withExtension: "png", subdirectory: folder)
        #else
        // The Xcode project flattens resources into Contents/Resources.
        let url = Bundle.main.url(forResource: name, withExtension: "png")
        #endif
        guard let url, let image = NSImage(contentsOf: url) else { return nil }
        cache[name] = image
        return image
    }
}

/// A page's quiet state: a drawing, a line and a sentence, centred in the space the list would take.
struct DiskEmpty<Art: View>: View {
    let title: String
    let text: String
    @ViewBuilder var art: Art

    var body: some View {
        VStack(spacing: 6) {
            art
                .padding(.bottom, 10)
            Text(title).font(DiskFont.sans(16, weight: .semibold))
            Text(text)
                .font(DiskFont.sans(13))
                .foregroundStyle(PopoverPalette.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 400)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 60)
    }
}

extension DiskEmpty where Art == DiskArt {
    init(art: DiskArt.Kind, title: String, text: String) {
        self.init(title: title, text: text) { DiskArt(kind: art, width: 170) }
    }
}
