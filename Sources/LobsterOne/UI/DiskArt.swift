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

    /// The three things every drawing is made of.
    struct Pen {
        var context: GraphicsContext
        let ink = GraphicsContext.Shading.color(PopoverPalette.text)
        let soft = GraphicsContext.Shading.color(PopoverPalette.lineStrong)
        let accent = GraphicsContext.Shading.color(PopoverPalette.brand)
        let paper = GraphicsContext.Shading.color(PopoverPalette.background)
        let style = StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)

        func line(_ points: CGPoint..., soft: Bool = false) {
            var path = Path()
            path.addLines(points)
            context.stroke(path, with: soft ? self.soft : ink, style: style)
        }

        func stroke(_ path: Path, soft: Bool = false) {
            context.stroke(path, with: soft ? self.soft : ink, style: style)
        }

        /// A shape that hides what is behind it, then gets its outline.
        func solid(_ path: Path, accent filled: Bool = false) {
            context.fill(path, with: filled ? accent : paper)
            context.stroke(path, with: ink, style: style)
        }

        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, radius: CGFloat = 5) -> Path {
            Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: radius)
        }

        func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
            Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        }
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
            Text(title).font(BrandFonts.sans(16, weight: .semibold))
            Text(text)
                .font(BrandFonts.sans(13))
                .foregroundStyle(PopoverPalette.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 340)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 60)
    }
}

/// Sharing as a picture: the main checkout and three worktrees. Apart, each holds its own copy;
/// shared, the worktrees are empty frames on a line to the first.
struct SharingDiagram: View {
    let shared: Bool

    var body: some View {
        Canvas { context, size in
            let scale = size.width / 200
            context.scaleBy(x: scale, y: scale)
            let pen = DiskArt.Pen(context: context)
            if shared {
                pen.line(CGPoint(x: 38, y: 30), CGPoint(x: 176, y: 30))
            }
            pen.solid(pen.rect(10, 14, 32, 32, radius: 6), accent: true)
            for x in [78.0, 118.0, 158.0] {
                let box = pen.rect(x, 18, 24, 24, radius: 5)
                if shared {
                    pen.solid(box)
                } else {
                    context.fill(box, with: .color(PopoverPalette.bar))
                    pen.stroke(box)
                }
            }
        }
        .frame(width: 200, height: 60)
        .accessibilityHidden(true)
    }
}
