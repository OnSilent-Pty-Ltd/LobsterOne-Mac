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

    var body: some View {
        if let ink = Self.image(kind, "ink"), let fill = Self.image(kind, "fill"), ink.size.width > 0 {
            ZStack {
                Image(nsImage: fill).resizable().renderingMode(.template).foregroundStyle(PopoverPalette.brand)
                Image(nsImage: ink).resizable().renderingMode(.template).foregroundStyle(PopoverPalette.text)
            }
            .frame(width: width, height: width * ink.size.height / ink.size.width)
            .accessibilityHidden(true)
        }
    }

    @MainActor private static var cache: [String: NSImage] = [:]

    @MainActor
    private static func image(_ kind: Kind, _ layer: String) -> NSImage? {
        let name = "disk-\(kind.rawValue)-\(layer)"
        if let known = cache[name] { return known }
        #if SWIFT_PACKAGE
        let url = Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "Disk")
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
struct DiskEmpty: View {
    let art: DiskArt.Kind
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 6) {
            DiskArt(kind: art, width: 170)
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
