import AppKit
import QuartzCore

/// Today's leaderboard as a station departure board, like the menu bar's: fixed slots, and
/// characters that flip in place. It turns from lines to PRs to active time, and every flap
/// whose character changes folds shut and opens on the new one, a beat after its neighbour,
/// so the board cascades. Eight lines, blank ones included, as on a real board.
///
/// All Core Animation: a flip is two keyframe animations on the GPU, so the board costs
/// nothing between turns.
final class FlapBoard: NSView {
    /// How long each board stays up before the next.
    static let boardDuration: CFTimeInterval = 30
    static let lines = 8

    // Everything in units; `unit` turns them into points.
    private static let pad: CGFloat = 24
    private static let cellWidth: CGFloat = 24
    private static let cellHeight: CGFloat = 36
    private static let cellGap: CGFloat = 2
    private static let lineGap: CGFloat = 5
    private static let rankCells = 3
    private static let nameCells = 10
    private static let valueCells = 6
    private static let rankGap: CGFloat = 16
    private static let nameGap: CGFloat = 12
    private static let headingHeight: CGFloat = 14
    private static let titleGap: CGFloat = 18
    private static let headingGap: CGFloat = 8
    private static let footerGap: CGFloat = 16
    private static let footerHeight: CGFloat = 14

    private static var lineWidth: CGFloat {
        run(rankCells) + rankGap + run(nameCells) + nameGap + run(valueCells)
    }

    /// The title runs the full width of the lines.
    private static var titleCells: Int { Int((lineWidth + cellGap) / (cellWidth + cellGap)) }

    private static func run(_ count: Int) -> CGFloat {
        CGFloat(count) * (cellWidth + cellGap) - cellGap
    }

    /// The board's size at a unit of 1.
    static var sizeInUnits: CGSize {
        CGSize(width: lineWidth + 2 * pad,
               height: pad + cellHeight + titleGap + headingHeight + headingGap
                   + CGFloat(lines) * cellHeight + CGFloat(lines - 1) * lineGap
                   + footerGap + footerHeight + pad)
    }

    var unit: CGFloat = 1 {
        didSet { if unit != oldValue { needsLayout = true } }
    }

    var theme = SaverTheme.rain {
        didSet {
            layer?.backgroundColor = theme.board.board.cgColor
            render(animated: false)
        }
    }

    private var boards: [ScreensaverSnapshot.Leaderboard] = []
    private var index = 0
    private var shownAt = CACurrentMediaTime()
    private var titleFlaps: [BoardFlap] = []
    private var rows: [[BoardFlap]] = []
    private let headings = (rank: CATextLayer(), user: CATextLayer(), unit: CATextLayer())
    private let footer = (left: CATextLayer(), right: CATextLayer())
    private var laidOutUnit: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = theme.board.board.cgColor
        layer?.masksToBounds = true
        layer?.shadowOpacity = 0
        for text in [headings.rank, headings.user, headings.unit, footer.left, footer.right] {
            text.actions = ["contents": NSNull(), "string": NSNull(), "bounds": NSNull(), "position": NSNull()]
            layer?.addSublayer(text)
        }
        titleFlaps = (0..<Self.titleCells).map { _ in BoardFlap(in: layer!) }
        rows = (0..<Self.lines).map { _ in
            (0..<(Self.rankCells + Self.nameCells + Self.valueCells)).map { _ in BoardFlap(in: layer!) }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override var isFlipped: Bool { true }

    // MARK: - Feeding it

    /// New boards. A board that changed flips its changed flaps; the same board stays put.
    func show(_ boards: [ScreensaverSnapshot.Leaderboard]) {
        let key = self.boards.indices.contains(index) ? Self.key(self.boards[index]) : nil
        self.boards = boards
        // Stay on the same board when it is still there.
        index = boards.firstIndex { Self.key($0) == key } ?? 0
        render(animated: true)
    }

    /// Turns to the next board every `boardDuration`.
    func tick() {
        let now = CACurrentMediaTime()
        guard boards.count > 1, now - shownAt >= Self.boardDuration else { return }
        index = (index + 1) % boards.count
        render(animated: true)
    }

    private static func key(_ board: ScreensaverSnapshot.Leaderboard) -> String {
        board.key ?? "lines_net"
    }

    // MARK: - Layout

    override func layout() {
        super.layout()
        guard unit != laidOutUnit else { return }
        laidOutUnit = unit
        let u = unit
        let scale = window?.backingScaleFactor ?? 2
        layer?.cornerRadius = 14 * u
        let step = (Self.cellWidth + Self.cellGap) * u
        let cell = CGSize(width: Self.cellWidth * u, height: Self.cellHeight * u)
        var y = Self.pad * u

        for (i, flap) in titleFlaps.enumerated() {
            flap.frame(CGRect(origin: CGPoint(x: Self.pad * u + CGFloat(i) * step, y: y), size: cell), unit: u, scale: scale)
        }
        y += (Self.cellHeight + Self.titleGap) * u

        let rankX = Self.pad * u
        let nameX = rankX + (Self.run(Self.rankCells) + Self.rankGap) * u
        let valueX = nameX + (Self.run(Self.nameCells) + Self.nameGap) * u
        let headingFont = SaverFonts.mono(11 * u, .semibold)
        let headingHeight = Self.headingHeight * u
        place(headings.rank, CGRect(x: rankX, y: y, width: Self.run(Self.rankCells) * u, height: headingHeight), font: headingFont, align: .right, scale: scale)
        place(headings.user, CGRect(x: nameX, y: y, width: Self.run(Self.nameCells) * u, height: headingHeight), font: headingFont, align: .left, scale: scale)
        place(headings.unit, CGRect(x: valueX, y: y, width: Self.run(Self.valueCells) * u, height: headingHeight), font: headingFont, align: .right, scale: scale)
        y += (Self.headingHeight + Self.headingGap) * u

        for line in rows {
            for (i, flap) in line.enumerated() {
                let x: CGFloat
                if i < Self.rankCells {
                    x = rankX + CGFloat(i) * step
                } else if i < Self.rankCells + Self.nameCells {
                    x = nameX + CGFloat(i - Self.rankCells) * step
                } else {
                    x = valueX + CGFloat(i - Self.rankCells - Self.nameCells) * step
                }
                flap.frame(CGRect(origin: CGPoint(x: x, y: y), size: cell), unit: u, scale: scale)
            }
            y += (Self.cellHeight + Self.lineGap) * u
        }
        y += (Self.footerGap - Self.lineGap) * u
        let width = Self.lineWidth * u
        place(footer.left, CGRect(x: rankX, y: y, width: width / 2, height: Self.footerHeight * u), font: headingFont, align: .left, scale: scale)
        place(footer.right, CGRect(x: rankX + width / 2, y: y, width: width / 2, height: Self.footerHeight * u), font: headingFont, align: .right, scale: scale)
        render(animated: false)
    }

    private func place(_ text: CATextLayer, _ frame: CGRect, font: NSFont, align: CATextLayerAlignmentMode, scale: CGFloat) {
        text.frame = frame
        text.font = font
        text.fontSize = font.pointSize
        text.alignmentMode = align
        text.contentsScale = scale
    }

    // MARK: - Drawing

    /// Puts the current board on the flaps. `animated` flips what changed, in a cascade.
    private func render(animated: Bool) {
        shownAt = CACurrentMediaTime()
        let board = boards.indices.contains(index) ? boards[index] : nil
        let colours = theme.board
        let key = board.map(Self.key) ?? "lines_net"

        let heading = board == nil ? "LEADERBOARD" : "\(Self.title(key)) TODAY"
        for (i, character) in Self.fit(heading, titleFlaps.count).enumerated() {
            titleFlaps[i].set(character, colour: colours.text, fill: colours.cell, delay: Double(i) * 0.02, animated: animated)
        }

        let entries = board?.entries.sorted { $0.rank < $1.rank } ?? []
        for (slot, line) in rows.enumerated() {
            let delay = 0.25 + Double(slot) * 0.07
            let entry = entries.indices.contains(slot) ? entries[slot] : nil
            let you = entry?.isYou ?? false
            let colour = you ? colours.you : colours.text
            let fill = you ? colours.youCell : colours.cell
            var text: String
            var muted = false
            if let entry {
                text = Self.fit("\(entry.rank)", Self.rankCells, trailing: true)
                    + Self.fit(you ? "YOU" : Self.boardName(entry.name), Self.nameCells)
                    + Self.fit(Self.value(key, entry.value), Self.valueCells, trailing: true)
            } else if slot == 3, board == nil || entries.isEmpty {
                // A board with nobody on it yet, or none read yet: say so in the middle.
                text = Self.fit("", Self.rankCells) + Self.fit(board == nil ? "NO BOARD YET" : "NOBODY YET", Self.nameCells)
                    + Self.fit("", Self.valueCells)
                muted = true
            } else {
                text = String(repeating: " ", count: line.count)
            }
            for (i, character) in text.enumerated() where i < line.count {
                line[i].set(character, colour: muted ? colours.muted : colour, fill: fill,
                            delay: delay + Double(i) * 0.018, animated: animated)
            }
        }

        let mutedColour = colours.muted.cgColor
        headings.rank.string = "RANK"
        headings.user.string = "USER"
        headings.unit.string = Self.unit(key)
        for text in [headings.rank, headings.user, headings.unit, footer.left, footer.right] {
            text.foregroundColor = mutedColour
        }
        // Which board of how many, as dots; and how many are on it.
        footer.left.string = boards.count > 1
            ? boards.indices.map { $0 == index ? "\u{25CF}" : "\u{25CB}" }.joined(separator: " ")
            : ""
        footer.right.string = board.map { "\($0.totalUsers) ON THE BOARD" } ?? ""
    }

    static func title(_ key: String) -> String {
        switch key {
        case "prs": "PULL REQUESTS"
        case "active_seconds": "ACTIVE TIME"
        default: "LINES SHIPPED"
        }
    }

    static func unit(_ key: String) -> String {
        switch key {
        case "prs": "PRS"
        case "active_seconds": "TIME"
        default: "LINES"
        }
    }

    /// As the menu bar's board prints it: lines and PRs counted, time as "3h 7m".
    static func value(_ key: String, _ value: Double) -> String {
        if key == "active_seconds" {
            let minutes = Int(max(value, 0) / 60)
            return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
        }
        let whole = Int(value.rounded())
        if abs(whole) >= 100_000 { return (whole < 0 ? "-" : "") + SevenDayBurn.formatTokens(abs(whole)) }
        return whole.formatted(.number.grouping(.automatic))
    }

    /// Names in capitals, accents folded so every flap has a plain letter.
    static func boardName(_ name: String) -> String {
        name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en")).uppercased()
    }

    static func fit(_ text: String, _ count: Int, trailing: Bool = false) -> String {
        let cut = String(text.prefix(count))
        let pad = String(repeating: " ", count: count - cut.count)
        return trailing ? pad + cut : cut + pad
    }
}

/// One flap: a card with a seam across the middle and a character on it. Two faces, so a
/// flip can fold the old character shut and open on the new one without waiting on a timer.
private final class BoardFlap {
    private let card = CALayer()
    /// Holds the faces and folds; the card and seam stay still.
    private let flap = CALayer()
    private let faces = [CATextLayer(), CATextLayer()]
    private let seam = CALayer()
    private var front = 0
    private var character: Character = " "
    private var colour: NSColor?
    private var font = SaverFonts.mono(20, .semibold)

    init(in parent: CALayer) {
        let still: [String: CAAction] = ["contents": NSNull(), "string": NSNull(), "bounds": NSNull(), "position": NSNull(),
                                         "opacity": NSNull(), "backgroundColor": NSNull(), "transform": NSNull()]
        card.actions = still
        flap.actions = still
        seam.actions = still
        parent.addSublayer(card)
        card.addSublayer(flap)
        for face in faces {
            face.actions = still
            face.alignmentMode = .center
            flap.addSublayer(face)
        }
        faces[1].opacity = 0
        card.addSublayer(seam)
    }

    func frame(_ rect: CGRect, unit: CGFloat, scale: CGFloat) {
        card.frame = rect
        card.cornerRadius = 3 * unit
        flap.frame = card.bounds
        font = SaverFonts.mono(rect.height * 0.56, .semibold)
        let line = ceil(font.ascender - font.descender + font.leading)
        for face in faces {
            face.contentsScale = scale
            face.frame = CGRect(x: 0, y: (rect.height - line) / 2, width: rect.width, height: line)
            face.string = face.string.map { _ in Self.text(character, font, colour ?? .white) }
        }
        seam.frame = CGRect(x: 0, y: rect.height / 2 - max(1, unit) / 2, width: rect.width, height: max(1, unit))
    }

    /// Shows `new`. When the character changes and `animated`, the flap folds shut after
    /// `delay`, takes the new character and opens again.
    func set(_ new: Character, colour: NSColor, fill: NSColor, delay: CFTimeInterval, animated: Bool) {
        card.backgroundColor = fill.cgColor
        seam.backgroundColor = card.superlayer?.backgroundColor
        guard new != character || colour != self.colour else { return }
        let changed = new != character
        character = new
        self.colour = colour
        let text = Self.text(new, font, colour)
        guard changed, animated else {
            faces[front].string = text
            return
        }

        let old = faces[front], next = faces[1 - front]
        front = 1 - front
        next.string = text
        old.opacity = 0
        next.opacity = 1

        // Fold in 0.09 s, open in 0.15 s, as on the menu bar's board.
        let begin = CACurrentMediaTime() + delay
        let duration: CFTimeInterval = 0.24
        let shut = 0.09 / duration
        let fold = CAKeyframeAnimation(keyPath: "transform.scale.y")
        fold.values = [1, 0.04, 1]
        fold.keyTimes = [0, NSNumber(value: shut), 1]
        fold.timingFunctions = [CAMediaTimingFunction(name: .easeIn), CAMediaTimingFunction(name: .easeOut)]
        fold.duration = duration
        fold.beginTime = begin
        flap.add(fold, forKey: "fold")

        for (face, values) in [(old, [1, 0]), (next, [0, 1])] {
            let swap = CAKeyframeAnimation(keyPath: "opacity")
            swap.values = values
            swap.keyTimes = [0, NSNumber(value: shut)]
            swap.calculationMode = .discrete
            swap.duration = duration
            swap.beginTime = begin
            swap.fillMode = .backwards
            face.add(swap, forKey: "swap")
        }
    }

    private static func text(_ character: Character, _ font: NSFont, _ colour: NSColor) -> NSAttributedString {
        NSAttributedString(string: String(character), attributes: [.font: font, .foregroundColor: colour])
    }
}
