import SwiftUI

/// The Disk window's drawings: a thin ink line, one Lobster fill, and room around them. Drawn in
/// code, so they follow light and dark with the rest of the window and add nothing to the bundle.
struct DiskArt: View {
    enum Kind { case box, branches, sheets, clock, bubbles, stack, hammer, parcel }

    let kind: Kind
    var width: CGFloat = 150

    /// Every drawing is laid out in this box and scaled to `width`.
    private static let design = CGSize(width: 160, height: 110)

    var body: some View {
        Canvas { context, size in
            let scale = size.width / Self.design.width
            context.scaleBy(x: scale, y: scale)
            var pen = Pen(context: context)
            switch kind {
            case .box: Self.box(&pen)
            case .branches: Self.branches(&pen)
            case .sheets: Self.sheets(&pen)
            case .clock: Self.clock(&pen)
            case .bubbles: Self.bubbles(&pen)
            case .stack: Self.stack(&pen)
            case .hammer: Self.hammer(&pen)
            case .parcel: Self.parcel(&pen)
            }
        }
        .frame(width: width, height: width * Self.design.height / Self.design.width)
        .accessibilityHidden(true)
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

        func ground() { line(CGPoint(x: 22, y: 96), CGPoint(x: 138, y: 96), soft: true) }
    }

    private static func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    /// An open box with something bright lifting out of it: space given back.
    private static func box(_ pen: inout Pen) {
        pen.ground()
        pen.context.fill(pen.circle(80, 30, 10), with: pen.accent)
        pen.line(p(100, 22), p(106, 16))
        pen.line(p(60, 22), p(54, 16))
        pen.line(p(80, 12), p(80, 6))
        pen.solid(pen.rect(50, 52, 60, 44, radius: 3))
        pen.line(p(50, 52), p(36, 40), p(66, 40), p(80, 52))
        pen.line(p(110, 52), p(124, 40), p(94, 40), p(80, 52))
        pen.line(p(72, 70), p(88, 70), soft: true)
    }

    /// A trunk and three checkouts growing off it, one of them lit.
    private static func branches(_ pen: inout Pen) {
        pen.ground()
        var left = Path()
        left.move(to: p(80, 72))
        left.addCurve(to: p(44, 44), control1: p(80, 56), control2: p(44, 60))
        pen.stroke(left)
        var right = Path()
        right.move(to: p(80, 72))
        right.addCurve(to: p(116, 44), control1: p(80, 56), control2: p(116, 60))
        pen.stroke(right)
        pen.line(p(80, 96), p(80, 34))
        pen.solid(pen.rect(34, 26, 20, 20))
        pen.solid(pen.rect(70, 14, 20, 20), accent: true)
        pen.solid(pen.rect(106, 26, 20, 20))
        pen.context.fill(pen.circle(80, 96, 3.5), with: pen.ink)
    }

    /// Loose sheets, the top one written on.
    private static func sheets(_ pen: inout Pen) {
        pen.ground()
        let sheet = pen.rect(0, 0, 52, 66, radius: 4)
        pen.solid(sheet.applying(CGAffineTransform(translationX: 42, y: 26).rotated(by: -0.16)))
        pen.solid(sheet.applying(CGAffineTransform(translationX: 66, y: 22).rotated(by: 0.12)))
        pen.solid(pen.rect(54, 22, 52, 68, radius: 4))
        var fold = Path()
        fold.addLines([p(92, 22), p(106, 36), p(92, 36)])
        fold.closeSubpath()
        pen.solid(fold, accent: true)
        pen.line(p(63, 46), p(92, 46), soft: true)
        pen.line(p(63, 56), p(97, 56), soft: true)
        pen.line(p(63, 66), p(84, 66), soft: true)
    }

    /// A clock, and a mark for the thing it does when the time comes.
    private static func clock(_ pen: inout Pen) {
        pen.ground()
        pen.solid(pen.circle(80, 56, 34))
        for (x, y, dx, dy) in [(80.0, 26.0, 0.0, 5.0), (110.0, 56.0, -5.0, 0.0), (80.0, 86.0, 0.0, -5.0), (50.0, 56.0, 5.0, 0.0)] {
            pen.line(p(x, y), p(x + dx, y + dy), soft: true)
        }
        pen.line(p(80, 56), p(80, 36))
        pen.line(p(80, 56), p(95, 64))
        pen.context.fill(pen.circle(80, 56, 3.5), with: pen.ink)
        pen.solid(pen.circle(112, 26, 10), accent: true)
    }

    /// Two turns of a conversation.
    private static func bubbles(_ pen: inout Pen) {
        pen.ground()
        var first = pen.rect(28, 20, 72, 36, radius: 11)
        first.addLines([p(44, 56), p(40, 66), p(54, 56)])
        pen.solid(first)
        pen.line(p(40, 33), p(86, 33), soft: true)
        pen.line(p(40, 43), p(72, 43), soft: true)
        var second = pen.rect(62, 50, 70, 34, radius: 11)
        second.addLines([p(118, 84), p(122, 93), p(108, 84)])
        pen.solid(second, accent: true)
    }

    /// Versions on top of one another, the newest on top.
    private static func stack(_ pen: inout Pen) {
        pen.ground()
        pen.solid(pen.rect(44, 74, 72, 18, radius: 4))
        pen.solid(pen.rect(44, 52, 72, 18, radius: 4))
        pen.solid(pen.rect(44, 30, 72, 18, radius: 4), accent: true)
        pen.line(p(54, 83), p(78, 83), soft: true)
        pen.line(p(54, 61), p(84, 61), soft: true)
    }

    /// A hammer resting against something built.
    private static func hammer(_ pen: inout Pen) {
        pen.ground()
        pen.solid(pen.rect(34, 58, 46, 38, radius: 3))
        pen.line(p(34, 72), p(80, 72), soft: true)
        pen.line(p(57, 58), p(57, 96), soft: true)
        pen.line(p(96, 94), p(112, 44))
        pen.solid(pen.rect(0, 0, 34, 14, radius: 3).applying(CGAffineTransform(translationX: 98, y: 26).rotated(by: 0.31)), accent: true)
    }

    /// A parcel, taped.
    private static func parcel(_ pen: inout Pen) {
        pen.ground()
        pen.solid(pen.rect(46, 40, 68, 56, radius: 4))
        pen.line(p(46, 58), p(114, 58))
        pen.solid(pen.rect(72, 40, 16, 30, radius: 2), accent: true)
        pen.line(p(58, 82), p(76, 82), soft: true)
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
