import AppKit
import SwiftUI

/// The popover's leaderboard as a station departure board: fixed slots, and characters that
/// flip in place when a rank, a name or a figure changes. Seven lines, you in the middle.

/// The board is dark in both appearances: it is an object on the card, like a sign on a wall.
enum BoardPalette {
    static let board = Color(nsColor: PopoverPalette.dynamic(light: 0x1A1614, dark: 0x120F0D))
    static let cell = Color(nsColor: PopoverPalette.dynamic(light: 0x2A2420, dark: 0x221D1A))
    static let youCell = Color(nsColor: PopoverPalette.dynamic(light: 0x3A2A22, dark: 0x33241D))
    static let seam = Color(nsColor: PopoverPalette.dynamic(light: 0x1A1614, dark: 0x120F0D))
    static let text = Color(nsColor: PopoverPalette.dynamic(light: 0xF2EDE6, dark: 0xF2EDE6))
    static let you = Color(nsColor: PopoverPalette.dynamic(light: 0xF39B70, dark: 0xF39B70))
    static let muted = Color(nsColor: PopoverPalette.dynamic(light: 0x9A9088, dark: 0x8A8078))
    static let up = Color(nsColor: PopoverPalette.dynamic(light: 0x7FC79A, dark: 0x7FC79A))
    static let down = Color(nsColor: PopoverPalette.dynamic(light: 0xFF9A8C, dark: 0xFF9A8C))
}

/// The boards the popover cycles through, in order. Lines first.
enum BoardMetric {
    static let all = ["lines_net", "prs", "active_seconds"]

    static func tab(_ metric: String) -> String {
        metric == "active_seconds" ? "Active" : DashboardRaceBoard.label(metric)
    }

    /// The heading over the figures, short enough to sit over them.
    static func unit(_ metric: String) -> String {
        switch metric {
        case "lines_net": "LINES"
        case "prs": "PRS"
        case "active_seconds": "TIME"
        default: DashboardRank.title(metric).uppercased()
        }
    }
}

// MARK: - Flaps

/// One character on a flap. When it changes, the flap folds shut, takes the new character and
/// opens again, after `delay` so a whole board cascades rather than flashing at once.
struct FlapCell: View {
    let character: Character
    var color: Color = BoardPalette.text
    var fill: Color = BoardPalette.cell
    var delay: Double = 0
    var width: CGFloat = 11
    var height: CGFloat = 18
    @State private var shown: Character
    @State private var open: CGFloat = 1
    @State private var flipping: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(character: Character, color: Color = BoardPalette.text, fill: Color = BoardPalette.cell,
         delay: Double = 0, width: CGFloat = 11, height: CGFloat = 18) {
        self.character = character
        self.color = color
        self.fill = fill
        self.delay = delay
        self.width = width
        self.height = height
        _shown = State(initialValue: character)
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 2).fill(fill)
            Text(String(shown))
                .font(BrandFonts.mono(12.5, weight: .semibold))
                .foregroundStyle(color)
                .scaleEffect(x: 1, y: open, anchor: .center)
                .brightness(Double(open - 1) * 0.5)
            Rectangle().fill(BoardPalette.seam).frame(height: 1)
        }
        .frame(width: width, height: height)
        .onChange(of: character) { _, new in flip(to: new) }
    }

    /// Fold, take the new character, open. Timed by the task, not by the animation finishing:
    /// an animation in a popover that is off screen may never report that it finished, and the
    /// flap would keep its old character. A newer flip cancels this one, so the last one wins.
    private func flip(to new: Character) {
        flipping?.cancel()
        guard new != shown || open < 1 else { return }
        if reduceMotion {
            shown = new
            open = 1
            return
        }
        flipping = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            if Task.isCancelled { return }
            withAnimation(.easeIn(duration: 0.09)) { open = 0.04 }
            try? await Task.sleep(for: .seconds(0.09))
            if Task.isCancelled { return }
            shown = new
            withAnimation(.easeOut(duration: 0.15)) { open = 1 }
        }
    }
}

/// A run of flaps showing `text`, padded or cut to `count` characters.
struct FlapText: View {
    let text: String
    let count: Int
    var trailing = false
    var color: Color = BoardPalette.text
    var fill: Color = BoardPalette.cell
    var delay: Double = 0
    var cellWidth: CGFloat = 11

    var body: some View {
        let characters = Array(Self.fit(text, count, trailing: trailing))
        HStack(spacing: 1) {
            ForEach(0..<count, id: \.self) { i in
                FlapCell(character: characters[i], color: color, fill: fill,
                         delay: delay + Double(i) * 0.012, width: cellWidth)
            }
        }
    }

    static func fit(_ text: String, _ count: Int, trailing: Bool) -> String {
        let cut = String(text.prefix(count))
        let pad = String(repeating: " ", count: count - cut.count)
        return trailing ? pad + cut : cut + pad
    }
}

// MARK: - Board

/// Seven lines of today's board around you. `moves` says, by name, how many places each person
/// climbed (positive) or dropped since the last read.
struct DepartureBoard: View {
    let metric: String
    let race: DashboardRace?
    /// Shown in the middle line in place of rows: "READING", "SIGN IN", and the like.
    let message: String?
    let moves: [String: Int]
    /// Today's reactions on this board. Nil leaves the reaction column out.
    var reactions: BoardReactions? = nil
    /// The person whose emoji strip is open under the board, by user id.
    var reacting: String? = nil
    /// A line's reaction slot was pressed (never yours).
    var onReactTap: ((DashboardRace.Row) -> Void)? = nil
    @State private var hoveredSlot: Int?

    /// The most lines the board holds: you, and the span above and below.
    static let lines = DashboardDecode.nearYouSpan * 2 + 1
    /// Lines while a message stands in for the rows, so it sits in a board, not a strip.
    private static let messageLines = 3
    private static let rankCells = 3
    private static let valueCells = 6
    private static let cellWidth: CGFloat = 11
    private static let lineHeight: CGFloat = 18
    private static let lineSpacing: CGFloat = 3
    /// Gaps between the columns. Rank and name sit further apart, so "1 AMIR" reads as a place
    /// and a name, not a count.
    private static let rankGap: CGFloat = 10
    private static let nameGap: CGFloat = 6
    private static let moveGap: CGFloat = 4
    private static let headingHeight: CGFloat = 12
    private static let headingGap: CGFloat = 6
    /// The reaction slot after the move flap: an emoji and a count.
    private static let reactionWidth: CGFloat = 36
    private static let reactionGap: CGFloat = 5

    var body: some View {
        GeometryReader { geo in
            let nameCells = Self.nameCells(width: geo.size.width - (reactions == nil ? 0 : Self.reactionWidth + Self.reactionGap))
            VStack(alignment: .leading, spacing: Self.headingGap) {
                headings(nameCells: nameCells)
                VStack(alignment: .leading, spacing: Self.lineSpacing) {
                    ForEach(Array(0..<lineCount), id: \.self) { slot in
                        line(slot, nameCells: nameCells)
                    }
                }
            }
        }
        .frame(height: Self.headingHeight + Self.headingGap
               + CGFloat(lineCount) * Self.lineHeight + CGFloat(lineCount - 1) * Self.lineSpacing, alignment: .top)
        .clipped()
        .animation(.easeInOut(duration: 0.25), value: lineCount)
        .padding(9)
        .background(BoardPalette.board, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityActions {
            if reactions != nil, let onReactTap, message == nil {
                ForEach(race?.rows.filter { !$0.isYou && !$0.userId.isEmpty } ?? [], id: \.userId) { row in
                    Button("React to \(row.name)") { onReactTap(row) }
                }
            }
        }
    }

    /// RANK, USER and the board's unit, each over its own column.
    private func headings(nameCells: Int) -> some View {
        HStack(spacing: 0) {
            Text("RANK").frame(width: Self.width(Self.rankCells), alignment: .trailing)
            Spacer().frame(width: Self.rankGap)
            Text("USER").frame(width: Self.width(nameCells), alignment: .leading)
            Spacer().frame(width: Self.nameGap)
            Text(BoardMetric.unit(metric)).frame(width: Self.width(Self.valueCells), alignment: .trailing)
        }
        .font(BrandFonts.mono(9.5, weight: .semibold))
        .foregroundStyle(BoardPalette.muted)
        .lineLimit(1)
        .frame(height: Self.headingHeight)
        .accessibilityHidden(true)
    }

    /// The width of a run of `count` flaps.
    private static func width(_ count: Int) -> CGFloat {
        CGFloat(count) * (cellWidth + 1) - 1
    }

    /// As many lines as there are people to show, up to `lines`; a board with fewer people is shorter.
    private var lineCount: Int {
        guard message == nil, let race, !race.rows.isEmpty else { return Self.messageLines }
        return min(Self.lines, race.rows.count)
    }

    /// As many name flaps as the width leaves after rank, figure, move and the gaps between.
    private static func nameCells(width: CGFloat) -> Int {
        let step = cellWidth + 1
        let fixed = CGFloat(rankCells + valueCells + 1) * step + rankGap + nameGap + moveGap
        return max(6, Int((width - fixed) / step))
    }

    @ViewBuilder
    private func line(_ slot: Int, nameCells: Int) -> some View {
        let delay = Double(slot) * 0.045
        let row = message == nil ? race?.rows[safe: slot] : nil
        let you = row?.isYou ?? false
        let color = you ? BoardPalette.you : BoardPalette.text
        let fill = you ? BoardPalette.youCell : BoardPalette.cell
        let text: (rank: String, name: String, value: String) = if let row {
            ("\(row.rank)", you ? "YOU" : Self.boardName(row.name), Self.value(metric, row.value))
        } else if let message, slot == lineCount / 2 {
            ("", message, "")
        } else {
            ("", "", "")
        }
        let move = row.flatMap { moves[$0.name] } ?? 0
        HStack(spacing: 0) {
            FlapText(text: text.rank, count: Self.rankCells, trailing: true, color: color, fill: fill, delay: delay)
            Spacer().frame(width: Self.rankGap)
            FlapText(text: text.name, count: nameCells, color: message == nil ? color : BoardPalette.muted,
                     fill: fill, delay: delay + 0.04)
            Spacer().frame(width: Self.nameGap)
            FlapText(text: text.value, count: Self.valueCells, trailing: true, color: color, fill: fill, delay: delay + 0.08)
            Spacer().frame(width: Self.moveGap)
            FlapCell(character: move > 0 ? "\u{25B2}" : move < 0 ? "\u{25BC}" : " ",
                     color: move > 0 ? BoardPalette.up : BoardPalette.down, fill: fill,
                     delay: delay + 0.1, width: Self.cellWidth)
            if reactions != nil {
                Spacer().frame(width: Self.reactionGap)
                reactionSlot(slot, row: row)
            }
        }
    }

    /// A line's reactions: the emoji I gave (else the most given) and how many in all, or a
    /// faint plus under the pointer. Pressing it opens the emoji strip under the board.
    private func reactionSlot(_ slot: Int, row: DashboardRace.Row?) -> some View {
        let id = row?.userId ?? ""
        let counts = reactions?.counts[id] ?? [:]
        let mine = reactions?.mine[id]
        let shown = mine ?? counts.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }?.key
        let total = counts.values.reduce(0, +)
        let canReact = row.map { !$0.isYou && !$0.userId.isEmpty } ?? false
        let open = canReact && reacting == id
        return Button {
            if let row, canReact { onReactTap?(row) }
        } label: {
            HStack(spacing: 2) {
                if total > 0, let shown {
                    Text(shown).font(.system(size: 11))
                    Text("\(total)")
                        .font(BrandFonts.mono(10, weight: .semibold))
                        .foregroundStyle(mine != nil ? BoardPalette.you : BoardPalette.muted)
                } else if canReact {
                    Text("+")
                        .font(BrandFonts.mono(12, weight: .semibold))
                        .foregroundStyle(BoardPalette.muted)
                        .opacity(hoveredSlot == slot || open ? 1 : 0)
                }
            }
            .frame(width: Self.reactionWidth, height: Self.lineHeight)
            .background(RoundedRectangle(cornerRadius: 4).fill(open || (canReact && hoveredSlot == slot) ? BoardPalette.cell : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canReact)
        .onHover { hoveredSlot = $0 ? slot : (hoveredSlot == slot ? nil : hoveredSlot) }
        .help(canReact ? "React to \(row?.name ?? "")" : "")
    }

    /// Names in capitals, accents folded so every flap has a plain letter.
    static func boardName(_ name: String) -> String {
        name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .init(identifier: "en"))
            .uppercased()
    }

    /// The figure as the board prints it: lines and PRs counted, time as "3h 7m".
    static func value(_ metric: String, _ value: Double) -> String {
        DashboardRaceBoard.value(metric, value)
    }

    private var accessibilityText: String {
        let title = "\(DashboardRaceBoard.label(metric)) today"
        if let message { return "\(title). \(message.capitalized)" }
        guard let race, !race.rows.isEmpty else { return title }
        let lines = race.rows.map { row in
            let move = moves[row.name].map { $0 > 0 ? ", up \($0)" : $0 < 0 ? ", down \(-$0)" : "" } ?? ""
            let given = reactions?.counts[row.userId]?.map { "\($0.value) \($0.key)" }.sorted().joined(separator: ", ") ?? ""
            return "\(row.rank), \(row.isYou ? "you" : row.name), \(DashboardRaceBoard.amount(metric, row.value))\(move)\(given.isEmpty ? "" : ", reactions \(given)")"
        }
        return ([title] + lines).joined(separator: ". ")
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

// MARK: - Swipe

/// Turns a horizontal trackpad swipe or mouse-wheel tilt over the view into one step left or
/// right. One gesture is one step, however far it travels; momentum after it is swallowed.
final class SwipeTracker {
    var onStep: ((Int) -> Void)?
    private var monitor: Any?
    private var travelled: CGFloat = 0
    private var stepped = false
    private var quietUntil = Date.distantPast

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self else { return event }
            return self.handle(event) ? nil : event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        travelled = 0
        stepped = false
    }

    deinit { stop() }

    /// True when the event was a horizontal swipe and is used up here.
    private func handle(_ event: NSEvent) -> Bool {
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        if !event.momentumPhase.isEmpty { return abs(dx) > abs(dy) }
        // A mouse wheel tilted sideways: no phases, one step per notch, then a short rest.
        if event.phase.isEmpty {
            guard abs(dx) > abs(dy), abs(dx) > 2, Date() > quietUntil else { return abs(dx) > abs(dy) }
            quietUntil = Date().addingTimeInterval(0.4)
            onStep?(dx < 0 ? 1 : -1)
            return true
        }
        if event.phase.contains(.began) {
            travelled = 0
            stepped = false
        }
        travelled += dx
        let horizontal = abs(travelled) > abs(dy) * 1.5
        if horizontal, !stepped, abs(travelled) > 36 {
            stepped = true
            // Fingers moving left (content moving left) goes to the next board.
            onStep?(travelled < 0 ? 1 : -1)
        }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            travelled = 0
            stepped = false
        }
        return horizontal || stepped
    }
}
