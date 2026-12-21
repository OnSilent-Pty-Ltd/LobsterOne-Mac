import AppKit
import QuartzCore

/// The rain's winter coat. Quiet snow falls all the time, faster and thicker while work is
/// going on; each model response sends a flurry of larger flakes in its colour, swaying down
/// to settle on a drift along the bottom that grows with the day's tokens.
///
/// Lives in the rain view's layer, under its panels. Every fall is a Core Animation
/// animation and the quiet snow is an emitter, so the GPU does the moving; `flurry` and
/// `ground` only start things.
final class Snowfall {
    private final class Flake {
        /// Moves along the fall; holds the crystal, which spins, and the label, which does not.
        let holder = CALayer()
        let crystal = CALayer()
        let label = CATextLayer()
        var endsAt: CFTimeInterval = 0

        init() {
            let still: [String: CAAction] = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "opacity": NSNull(),
                                             "hidden": NSNull(), "string": NSNull(), "transform": NSNull()]
            holder.actions = still
            crystal.actions = still
            label.actions = still
            holder.addSublayer(crystal)
            holder.addSublayer(label)
            label.alignmentMode = .center
        }
    }

    /// 0 when quiet, 1 when busy: how hard the quiet snow falls.
    var activity = 0.0 {
        didSet {
            guard abs(activity - oldValue) > 0.02 else { return }
            emitter.birthRate = Float(0.5 + 1.3 * activity)
            emitter.velocity = Float(0.8 + 0.7 * activity)
        }
    }

    /// Flakes from responses on screen at once, so a huge response cannot white out the screen.
    private static let liveCap = 160
    /// Flakes per response: one per this many tokens, within the bounds below.
    private static let tokensPerFlake = 160
    private static let flurryCap = 14

    private let theme: SaverTheme
    private let emitter = CAEmitterLayer()
    private let drift = CAShapeLayer()
    private let driftBack = CAShapeLayer()
    private var flakes: [Flake] = []
    private var images: [TokenRainView.Tint: [CGImage]] = [:]
    private var bounds = CGRect.zero
    private var unit: CGFloat = 1
    private var scale: CGFloat = 2
    /// How high the drift stands, as a share of the screen's height.
    private var depth: CGFloat = 0
    private var driftMinute = -1

    init(in parent: CALayer, below sibling: CALayer, theme: SaverTheme) {
        self.theme = theme
        emitter.emitterShape = .line
        emitter.emitterMode = .outline
        emitter.renderMode = .unordered
        emitter.birthRate = 0.5
        parent.insertSublayer(emitter, below: sibling)
        for shape in [driftBack, drift] {
            shape.actions = ["path": NSNull(), "position": NSNull(), "bounds": NSNull()]
            parent.insertSublayer(shape, below: sibling)
        }
        driftBack.fillColor = NSColor.rgb(0x7F9BB3, 0.38).cgColor
        drift.fillColor = NSColor.rgb(0xD3E4F2, 0.92).cgColor
        drift.strokeColor = NSColor.rgb(0xFFFFFF, 0.55).cgColor
    }

    func remove() {
        emitter.removeFromSuperlayer()
        drift.removeFromSuperlayer()
        driftBack.removeFromSuperlayer()
        flakes.forEach { $0.holder.removeFromSuperlayer() }
        flakes = []
    }

    /// The screen's size changed, or the snow just started.
    func resize(_ bounds: CGRect, unit: CGFloat, scale: CGFloat) {
        self.bounds = bounds
        self.unit = unit
        self.scale = scale
        images = Dictionary(uniqueKeysWithValues: TokenRainView.Tint.allCases.map { tint in
            (tint, (0..<3).compactMap { Self.crystal(variant: $0, colours: theme.colours(tint), size: 64, scale: scale, glow: true) })
        })
        flakes.forEach { $0.holder.removeFromSuperlayer() }
        flakes = []

        emitter.frame = bounds
        emitter.emitterPosition = CGPoint(x: bounds.midX, y: bounds.maxY + 24 * unit)
        emitter.emitterSize = CGSize(width: bounds.width * 1.3, height: 1)
        emitter.emitterCells = quietCells()
        // Start as if it had been snowing a while, not from an empty sky.
        emitter.beginTime = CACurrentMediaTime() - 40

        drift.frame = bounds
        driftBack.frame = bounds
        drift.lineWidth = max(1, 1.5 * unit)
        shapeDrift(animated: false)
    }

    /// Small, dim flakes and specks, drifting down on a slight wind.
    private func quietCells() -> [CAEmitterCell] {
        let dim = NSColor.rgb(0xA9BED0)
        let sources: [(CGImage?, Float, CGFloat)] = [
            (Self.crystal(variant: 2, colours: .init(head: dim, near: dim, trail: dim, label: dim), size: 24, scale: scale, glow: false), 7, 0.5),
            (Self.crystal(variant: 1, colours: .init(head: dim, near: dim, trail: dim, label: dim), size: 32, scale: scale, glow: false), 2.5, 0.42),
        ]
        let perWidth = Float(max(bounds.width, 1) / 1440)
        return sources.map { image, rate, size in
            let cell = CAEmitterCell()
            cell.contents = image
            cell.birthRate = rate * perWidth
            cell.lifetime = Float(bounds.height / (22 * max(unit, 0.1))) + 10
            cell.velocity = 30 * unit
            cell.velocityRange = 14 * unit
            // Straight down, give or take, in a layer whose y runs upwards.
            cell.emissionLongitude = -.pi / 2
            cell.emissionRange = .pi / 14
            cell.xAcceleration = 2.5 * unit
            cell.yAcceleration = -1.5 * unit
            cell.scale = size * unit / CGFloat(scale)
            cell.scaleRange = cell.scale * 0.55
            cell.spinRange = 1.2
            cell.alphaRange = 0.45
            cell.alphaSpeed = -0.008
            cell.contentsScale = scale
            return cell
        }
    }

    // MARK: - Flurries

    /// One response: a few flakes per hundred tokens, in its colour, from near one spot. A
    /// response of 0 tokens (the trickle between responses) sends a single small flake.
    func flurry(tokens: Int, tint: TokenRainView.Tint) {
        guard bounds.width > 0, let parent = emitter.superlayer else { return }
        let now = CACurrentMediaTime()
        let busy = flakes.filter { $0.endsAt > now }.count
        let wanted = tokens == 0 ? 1 : min(Self.flurryCap, max(2, tokens / Self.tokensPerFlake))
        let count = min(wanted, Self.liveCap - busy)
        guard count > 0 else { return }
        // Bigger responses, bigger flakes.
        let heft = tokens == 0 ? 0.0 : min(1, Double(tokens) / 3000)
        let centre = CGFloat.random(in: bounds.width * 0.06...bounds.width * 0.94)

        for order in 0..<count {
            let flake = flakes.first { $0.endsAt <= now } ?? {
                let made = Flake()
                parent.insertSublayer(made.holder, below: drift)
                flakes.append(made)
                return made
            }()
            let x = centre + CGFloat.random(in: -220...220) * unit
            fall(flake, x: x, tint: tint, heft: heft, delay: Double(order) * 0.11 + .random(in: 0...0.08),
                 label: order == 0 && tokens > 0 ? tokens : nil)
        }
    }

    private func fall(_ flake: Flake, x startX: CGFloat, tint: TokenRainView.Tint, heft: Double, delay: CFTimeInterval, label tokens: Int?) {
        let size = unit * CGFloat(14 + 20 * heft) * .random(in: 0.8...1.2)
        let top = bounds.maxY + size
        // Settles on the drift, give or take.
        let end = driftHeight(at: startX) - size * 0.2
        let speed = unit * .random(in: 58...86)
        let duration = CFTimeInterval((top - end) / speed)
        let begin = CACurrentMediaTime() + delay
        let sway = unit * .random(in: 16...44)
        let swings = Double.random(in: 1.4...2.6) * duration / 8
        let phase = Double.random(in: 0...(2 * .pi))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        flake.holder.removeAllAnimations()
        flake.crystal.removeAllAnimations()
        flake.holder.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        flake.crystal.frame = flake.holder.bounds
        flake.crystal.contents = images[tint]?.randomElement()
        flake.holder.zPosition = 1
        flake.label.isHidden = tokens == nil
        if let tokens {
            let fontSize = max(10, 13 * unit)
            flake.label.string = NSAttributedString(string: "+\(TokenRainView.amount(tokens))", attributes: [
                .font: SaverFonts.mono(fontSize, .semibold), .foregroundColor: theme.colours(tint).label])
            flake.label.contentsScale = scale
            flake.label.frame = CGRect(x: size / 2 - 50 * unit, y: -fontSize * 1.7, width: 100 * unit, height: fontSize * 1.4)
        }

        // Down and side to side.
        let path = CGMutablePath()
        let steps = 48
        for step in 0...steps {
            let t = Double(step) / Double(steps)
            let point = CGPoint(x: startX + sway * CGFloat(sin(phase + t * swings * 2 * .pi)),
                                y: top - CGFloat(t) * (top - end))
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        flake.holder.position = CGPoint(x: startX + sway * CGFloat(sin(phase + swings * 2 * .pi)), y: end)
        flake.holder.opacity = 0
        let move = CAKeyframeAnimation(keyPath: "position")
        move.path = path
        move.calculationMode = .paced
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = Double.random(in: 0.6...1.6) * .pi * (Bool.random() ? 1 : -1)
        spin.duration = duration
        spin.beginTime = begin
        flake.crystal.add(spin, forKey: "spin")
        // Fades in at the top, rests on the drift for a moment, melts into it.
        let rest: CFTimeInterval = 2.5
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = [0, NSNumber(value: 0.04), NSNumber(value: duration / (duration + rest)), 1]
        let group = CAAnimationGroup()
        move.duration = duration
        fade.duration = duration + rest
        group.animations = [move, fade]
        group.duration = duration + rest
        group.beginTime = begin
        group.fillMode = .backwards
        flake.holder.add(group, forKey: "fall")
        CATransaction.commit()
        flake.endsAt = begin + duration + rest
    }

    // MARK: - The drift

    /// Today's tokens so far: nothing is a dusting, a few million a deep drift.
    func ground(tokens: Int) {
        let share = log10(max(Double(tokens), 2000) / 2000) / log10(2500)
        let wanted = CGFloat(min(max(share, 0), 1))
        let minute = SaverStage.minute(of: Date())
        guard abs(wanted - depth) > 0.004 || minute / 30 != driftMinute / 30 else { return }
        depth = wanted
        driftMinute = minute
        shapeDrift(animated: true)
    }

    /// The drift's height at `x`: a dusting plus today's depth, in gentle hills. The hills
    /// shift every half hour, so the edge never sits on the same pixels.
    private func driftHeight(at x: CGFloat, back: Bool = false) -> CGFloat {
        guard bounds.width > 0 else { return 0 }
        let base = bounds.height * (0.012 + 0.1 * depth) * (back ? 1.22 : 1)
        let t = Double(x / bounds.width) * 2 * .pi
        let shift = Double(driftMinute / 30) * 0.7 + (back ? 1.9 : 0)
        let hills = 0.55 * sin(t * 1.3 + shift) + 0.3 * sin(t * 2.9 + shift * 1.7) + 0.15 * sin(t * 6.1 + shift * 0.6)
        return max(2 * unit, base * CGFloat(1 + 0.32 * hills))
    }

    private func shapeDrift(animated: Bool) {
        guard bounds.width > 0 else { return }
        for (shape, back) in [(driftBack, true), (drift, false)] {
            let path = CGMutablePath()
            let steps = 64
            path.move(to: CGPoint(x: bounds.minX - 10, y: bounds.minY - 10))
            for step in 0...steps {
                let x = bounds.minX - 10 + (bounds.width + 20) * CGFloat(step) / CGFloat(steps)
                path.addLine(to: CGPoint(x: x, y: bounds.minY + driftHeight(at: x, back: back)))
            }
            path.addLine(to: CGPoint(x: bounds.maxX + 10, y: bounds.minY - 10))
            path.closeSubpath()
            if animated, let from = shape.path {
                let grow = CABasicAnimation(keyPath: "path")
                grow.fromValue = from
                grow.toValue = path
                grow.duration = 3
                grow.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                shape.add(grow, forKey: "grow")
            }
            shape.path = path
        }
    }

    // MARK: - Crystals

    /// A snow crystal, drawn once and scaled by its layer. 0: six arms with branches; 1: a
    /// six-pointed star; 2: a soft round speck.
    static func crystal(variant: Int, colours: SaverTheme.Tint, size: CGFloat, scale: CGFloat, glow: Bool) -> CGImage? {
        let pixels = Int(size * scale)
        guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        let centre = CGPoint(x: size / 2, y: size / 2)
        let radius = size * (glow ? 0.34 : 0.42)
        if glow {
            context.setShadow(offset: .zero, blur: size * 0.16, color: colours.trail.withAlphaComponent(0.95).cgColor)
        }

        if variant == 2 {
            let colours = [colours.head.cgColor, colours.near.withAlphaComponent(0.6).cgColor, colours.trail.withAlphaComponent(0).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colours as CFArray, locations: [0, 0.45, 1]) {
                context.drawRadialGradient(gradient, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: radius, options: [])
            }
            return context.makeImage()
        }

        context.setLineCap(.round)
        context.setStrokeColor(colours.head.cgColor)
        context.setLineWidth(max(1, radius * (variant == 0 ? 0.11 : 0.15)))
        for arm in 0..<6 {
            let angle = CGFloat(arm) * .pi / 3 + .pi / 2
            let tip = CGPoint(x: centre.x + cos(angle) * radius, y: centre.y + sin(angle) * radius)
            context.move(to: centre)
            context.addLine(to: tip)
            if variant == 0 {
                for (along, length) in [(0.45, 0.3), (0.7, 0.22)] as [(CGFloat, CGFloat)] {
                    let base = CGPoint(x: centre.x + cos(angle) * radius * along, y: centre.y + sin(angle) * radius * along)
                    for side in [-1.0, 1.0] as [CGFloat] {
                        let branch = angle + side * .pi / 4
                        context.move(to: base)
                        context.addLine(to: CGPoint(x: base.x + cos(branch) * radius * length, y: base.y + sin(branch) * radius * length))
                    }
                }
            }
        }
        context.strokePath()
        if variant == 1 {
            context.setFillColor(colours.near.cgColor)
            context.fillEllipse(in: CGRect(x: centre.x - radius * 0.2, y: centre.y - radius * 0.2, width: radius * 0.4, height: radius * 0.4))
        }
        return context.makeImage()
    }
}
