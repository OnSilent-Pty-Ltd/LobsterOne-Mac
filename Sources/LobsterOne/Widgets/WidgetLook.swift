import AppKit
import SwiftUI
import WidgetKit

/// The widgets' colours. In full colour they follow the brand in light and dark; when macOS
/// draws widgets in one tint (clear, tinted, or behind a window) only light and dark carry
/// meaning, so everything becomes white at a few strengths.
struct WidgetLook {
    enum Mood { case plain, orange, ink }

    var dark: Bool
    var flat: Bool
    var mood: Mood = .plain

    private func pick(_ light: UInt32, _ dark: UInt32, orange: Color? = nil, ink: UInt32? = nil, flat opacity: Double) -> Color {
        if flat { return .white.opacity(opacity) }
        switch mood {
        case .orange: return orange ?? Color(widget: light)
        case .ink: return Color(widget: ink ?? dark)
        case .plain: return Color(widget: self.dark ? dark : light)
        }
    }

    var ground: Color {
        switch mood {
        case .orange: Color(widget: 0xC84B20)
        case .ink: Color(widget: 0x1A1614)
        case .plain: Color(widget: dark ? 0x1C1815 : 0xFFFFFF)
        }
    }
    var text: Color { pick(0x1A1614, 0xFFFFFF, orange: .white, ink: 0xFFFFFF, flat: 1) }
    var secondary: Color { pick(0x5A534C, 0xCFC6BC, orange: .white, ink: 0xE6DED4, flat: 0.85) }
    /// You: your line, your dots, your name.
    var you: Color { pick(0xC84B20, 0xF0733C, orange: .white, ink: 0xF0733C, flat: 1) }
    var youText: Color { pick(0xB23F17, 0xF58A58, orange: .white, ink: 0xF58A58, flat: 1) }
    /// Everyone else's lines.
    var other: Color { pick(0xB9ADA0, 0x6E645B, orange: .white.opacity(0.5), ink: 0xFFFFFF, flat: 0.5) }
    var dot: Color { pick(0xCFC4B7, 0x574D45, flat: 0.4) }
    var rule: Color { pick(0xE6DED3, 0x3A322C, flat: 0.25) }
    var band: Color { pick(0xF8F1EB, 0x28211D, flat: 0.12) }
    /// The gap between a face and what it lies on.
    var ring: Color { flat ? .black.opacity(0.4) : ground }
    var live: Color { pick(0x2F8F62, 0x6FD3A1, orange: .white, ink: 0x6FD3A1, flat: 1) }
    /// Text on a filled button.
    var onYou: Color { flat ? Color(widget: 0x1A1614) : dark && mood == .plain ? Color(widget: 0x1A1614) : .white }
}

extension Color {
    init(widget hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

private struct WidgetLookKey: EnvironmentKey { static let defaultValue = WidgetLook(dark: false, flat: false) }
private struct WidgetFacesKey: EnvironmentKey { static let defaultValue: URL? = nil }

extension EnvironmentValues {
    var look: WidgetLook {
        get { self[WidgetLookKey.self] }
        set { self[WidgetLookKey.self] = newValue }
    }
    /// The folder the photos are in.
    var faces: URL? {
        get { self[WidgetFacesKey.self] }
        set { self[WidgetFacesKey.self] = newValue }
    }
}

/// A person's photo, or their initial on a colour of their own.
struct WidgetPhoto: View {
    let person: WidgetSnapshot.Person
    @Environment(\.faces) private var faces
    @Environment(\.look) private var look

    var body: some View {
        GeometryReader { geo in
            if let image {
                Group {
                    if #available(macOS 15, *) {
                        // Real colours even in a clear or tinted widget: desaturated photos can come out
                        // as negatives, and a face you can't recognise is no use.
                        Image(nsImage: image).resizable().widgetAccentedRenderingMode(.fullColor)
                    } else {
                        Image(nsImage: image).resizable()
                    }
                }
                .scaledToFill()
                // In a frame wider than the photo the top stays: that's where the head is.
                .frame(width: geo.size.width, height: geo.size.height, alignment: geo.size.width > geo.size.height ? .top : .center)
                .clipped()
            } else {
                ZStack {
                    look.flat ? Color.white.opacity(0.22) : Self.tint(person.id)
                    Text(person.firstName.prefix(1).uppercased())
                        .font(BrandFonts.sans(min(geo.size.width, geo.size.height) * 0.44, weight: .heavy))
                        .foregroundStyle(.white)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private var image: NSImage? {
        guard let photo = person.photo else { return nil }
        if photo.hasPrefix(Self.bundled) { return Self.sample(photo) }
        return faces.flatMap { NSImage(contentsOf: $0.appendingPathComponent(photo)) }
    }

    /// Marks a photo that ships with the app, for the sample's people.
    static let bundled = "widget-face-"

    /// SPM keeps the folder in its resource bundle; the Xcode targets flatten it.
    private static func sample(_ name: String) -> NSImage? {
        #if SWIFT_PACKAGE
        Bundle.module.url(forResource: name, withExtension: "jpg", subdirectory: "WidgetFaces").flatMap(NSImage.init(contentsOf:))
        #else
        Bundle.main.url(forResource: name, withExtension: "jpg").flatMap(NSImage.init(contentsOf:))
        #endif
    }

    private static let tints: [UInt32] = [0x3F7D66, 0x4A6A80, 0x9A5F17, 0x7A4B6A, 0x5A534C, 0x8A3A4B, 0x4B5A9A]

    /// Always the same colour for the same person.
    private static func tint(_ id: String) -> Color {
        Color(widget: tints[Int(id.utf8.reduce(UInt32(7)) { $0 &* 31 &+ UInt32($1) } % UInt32(tints.count))])
    }
}

/// A round photo with a ring: orange around you. `live` adds the coding-now dot, `emoji` a reaction.
struct WidgetFace: View {
    let person: WidgetSnapshot.Person
    var size: CGFloat
    var live = false
    var emoji: String?
    @Environment(\.look) private var look

    var body: some View {
        WidgetPhoto(person: person)
            .frame(width: size, height: size)
            .clipShape(Circle())
            .background {
                if person.isYou {
                    Circle().fill(look.ring).padding(-4.5)
                    Circle().fill(look.you).padding(-2.5)
                } else {
                    Circle().fill(look.ring).padding(-2.5)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if live {
                    Circle().fill(look.live)
                        .frame(width: size * 0.28, height: size * 0.28)
                        .background(Circle().fill(look.ring).padding(-2))
                        .offset(x: 1, y: 1)
                }
                if let emoji {
                    Text(emoji).font(.system(size: max(13, size * 0.42))).fixedSize().offset(x: 6, y: 6)
                }
            }
            .accessibilityHidden(true)
    }
}

/// A line through points that eases without overshooting: a running total never appears to dip
/// where it did not.
struct WidgetCurve: Shape {
    var points: [CGPoint]
    /// Closed down to this height, for the shade under a line.
    var floor: CGFloat?

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let first = points.first, points.count > 1 else { return path }
        let slopes = Self.slopes(points)
        path.move(to: first)
        for i in 0..<(points.count - 1) {
            let (a, b) = (points[i], points[i + 1]), third = (b.x - a.x) / 3
            path.addCurve(to: b, control1: CGPoint(x: a.x + third, y: a.y + slopes[i] * third),
                          control2: CGPoint(x: b.x - third, y: b.y - slopes[i + 1] * third))
        }
        if let floor, let last = points.last {
            path.addLine(to: CGPoint(x: last.x, y: floor))
            path.addLine(to: CGPoint(x: first.x, y: floor))
            path.closeSubpath()
        }
        return path
    }

    /// Fritsch–Carlson style slopes: flat at every turn, harmonic mean elsewhere.
    static func slopes(_ p: [CGPoint]) -> [CGFloat] {
        let d = zip(p, p.dropFirst()).map { $1.x > $0.x ? ($1.y - $0.y) / ($1.x - $0.x) : 0 }
        return p.indices.map { i in
            if i == 0 { return d.first ?? 0 }
            if i == p.count - 1 { return d.last ?? 0 }
            return d[i - 1] * d[i] <= 0 ? 0 : 2 * d[i - 1] * d[i] / (d[i - 1] + d[i])
        }
    }
}

/// Your line with the shade fading out under it.
struct WidgetArea: View {
    let points: [CGPoint]
    let floor: CGFloat
    @Environment(\.look) private var look

    var body: some View {
        WidgetCurve(points: points, floor: floor)
            .fill(LinearGradient(colors: [look.you.opacity(0.34), look.you.opacity(0.02)], startPoint: .top, endPoint: .bottom))
    }
}

struct WidgetLine: View {
    let points: [CGPoint]
    var isYou = false
    @Environment(\.look) private var look

    var body: some View {
        WidgetCurve(points: points)
            .stroke(isYou ? look.you : look.other, style: StrokeStyle(lineWidth: isYou ? 4 : 2.5, lineCap: .round, lineJoin: .round))
            .widgetAccentable(isYou)
    }
}

/// The figure and the line under it, top left on almost every tile.
struct WidgetHead: View {
    let figure: String
    let line: String
    var detail: String?
    var size: CGFloat = 36
    @Environment(\.look) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(figure)
                .font(BrandFonts.sans(size, weight: .heavy))
                .tracking(-size * 0.04)
                .lineLimit(size < 30 ? 2 : 1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
                .fixedSize(horizontal: false, vertical: true)
            Text(line)
                .font(BrandFonts.sans(13, weight: .semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
            if let detail {
                Text(detail)
                    .font(BrandFonts.sans(12, weight: .medium))
                    .foregroundStyle(look.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .foregroundStyle(look.text)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A tile with nothing to draw yet: what it is for, and what would fill it.
struct WidgetEmpty: View {
    let title: String
    let text: String
    @Environment(\.look) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Spacer(minLength: 0)
            Text(title)
                .font(BrandFonts.sans(19, weight: .heavy))
                .tracking(-0.5)
                .foregroundStyle(look.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(text)
                .font(BrandFonts.sans(12.5, weight: .medium))
                .foregroundStyle(look.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .accessibilityElement(children: .combine)
    }
}
