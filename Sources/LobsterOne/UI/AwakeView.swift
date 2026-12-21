import AppKit
import SwiftUI

/// The Awake window's drawings, cut from one generated sheet (`Resources/Awake`) in the same hand
/// as the Disk window's.
struct AwakeArt: View {
    enum Kind: String { case lighthouse, lamp, moon, hourglass, chair, battery, logbook, windows }

    let kind: Kind
    var width: CGFloat = 150
    var glow = false

    var body: some View {
        SpotArt(name: "awake-\(kind.rawValue)", folder: "Awake", width: width, glow: glow)
    }

    /// Width over height of each drawing as cut, to fit one into a frame.
    static func aspect(_ kind: Kind) -> CGFloat {
        switch kind {
        case .lighthouse: 0.77
        case .lamp: 1.19
        case .moon: 1.14
        case .hourglass: 0.90
        case .chair: 0.89
        case .battery: 0.97
        case .logbook: 1.24
        case .windows: 1.30
        }
    }
}

/// What the window and the card say about the present moment, in one place so they agree.
@MainActor
struct AwakeHeadline {
    /// The small line over the figure.
    let label: String
    /// The figure itself.
    let big: String
    /// What happens next.
    let line: String
    /// The same, short enough for the popover.
    let short: String

    init(_ model: AwakeModel) {
        let quiet = model.settings.quietMinutes
        let others = AwakeFormat.names(model.others.map(\.name))
        let verb = model.others.count == 1 ? "keeps" : "keep"
        switch model.hold {
        case .none where !others.isEmpty:
            // Not ours, but the Mac is not free to sleep either, and saying so would be wrong.
            label = "Kept awake by"
            big = model.others.count == 1 ? others : AwakeFormat.count(model.others.count, "app", "other apps")
            line = "LobsterOne is not holding your Mac awake."
            short = "Not by LobsterOne"
        case .none:
            label = "Nothing is keeping it up"
            big = "Free to sleep"
            line = ""
            short = "Sleeps as usual"
        case .agents:
            let count = model.working.count
            label = "Staying awake for"
            big = AwakeFormat.count(count, "agent", "agents")
            line = others.isEmpty ? "Sleeps \(quiet) minutes after the last one finishes."
                                  : "LobsterOne lets go \(quiet) minutes after the last one finishes. \(others) \(verb) it up after that."
            short = "Sleeps \(quiet) min after the last one"
        case .quiet(let since, let until):
            label = others.isEmpty ? "All done. Sleeps in" : "All done. LobsterOne lets go in"
            big = AwakeFormat.duration(until.timeIntervalSince(model.now))
            line = others.isEmpty ? "Quiet since \(AwakeFormat.clock(since)). New work starts the wait again."
                                  : "\(others) \(verb) it up after that."
            short = "Quiet since \(AwakeFormat.clock(since))"
        case .timer(let until):
            if let until {
                label = "Staying awake until \(AwakeFormat.clock(until))"
                big = AwakeFormat.duration(until.timeIntervalSince(model.now))
                line = "Whatever the agents do."
                short = "Until \(AwakeFormat.clock(until))"
            } else {
                label = "Staying awake"
                big = "Until you say"
                line = "Or until a limit steps in."
                short = "Until you turn it off"
            }
        case .apps(let names):
            label = "Staying awake while it is open"
            big = names.first ?? "An app"
            line = "Sleeps as usual once it is closed."
            short = "Sleeps once it is closed"
        }
    }
}

/// How much of the quiet wait has passed.
struct AwakeCountdownBar: View {
    let since: Date
    let until: Date
    let now: Date

    var body: some View {
        let total = max(1, until.timeIntervalSince(since))
        let done = min(1, max(0, now.timeIntervalSince(since) / total))
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(PopoverPalette.track)
                Capsule().fill(PopoverPalette.brand).frame(width: max(8, geo.size.width * done))
            }
        }
        .frame(height: 8)
        .accessibilityLabel("Wait before sleep")
        .accessibilityValue("\(Int(done * 100)) percent")
    }
}

extension AwakeHeadline {
    /// The scene's two lines: what holds the Mac, then what happens next, in the brand colour.
    static func lantern(_ model: AwakeModel) -> (top: String, accent: String) {
        let others = AwakeFormat.names(model.others.map(\.name))
        let one = model.others.count == 1
        switch model.hold {
        case .none where !others.isEmpty:
            return (one ? others : AwakeFormat.count(model.others.count, "other app", "other apps"),
                    one ? "keeps the light on." : "keep the light on.")
        case .none:
            return ("Free to sleep.", "Nothing holds it up.")
        case .agents:
            return ("Awake for " + AwakeFormat.count(model.working.count, "agent", "agents") + ",", "until they finish.")
        case .quiet(_, let until):
            let left = AwakeFormat.duration(until.timeIntervalSince(model.now))
            return ("All done.", others.isEmpty ? "Sleeps in \(left)." : "Lets go in \(left).")
        case .timer(let until?):
            return ("Awake until \(AwakeFormat.clock(until)),", "\(AwakeFormat.duration(until.timeIntervalSince(model.now))) to go.")
        case .timer(nil):
            return ("Staying awake", "until you say.")
        case .apps(let names):
            return ("Awake while", "\(names.first ?? "an app") is open.")
        }
    }
}

/// Awake's pages in the app window: a scene first, then one page per rule.
struct AwakeView: View {
    enum Page: Hashable { case overview, sessions, agents, timer, apps, lid, limits, log }

    @ObservedObject var model: AwakeModel
    @Binding var page: Page
    let ask: (DiskQuestion) -> Void

    var body: some View {
        if page == .overview {
            ScrollView { overview }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .lanternActionBar(barNote) { actions }
        } else {
            pane
                .padding(.horizontal, LanternPage.side)
                .padding(.top, LanternPage.top)
                .padding(.bottom, LanternPage.bottom)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder
    private var pane: some View {
        switch page {
        case .overview: EmptyView()
        case .sessions: AwakeSessionsPane(model: model)
        case .agents: AwakeAgentsPane(model: model)
        case .timer: AwakeTimerPane(model: model)
        case .apps: AwakeAppsPane(model: model)
        case .lid: AwakeLidPane(model: model, ask: ask)
        case .limits: AwakeLimitsPane(model: model)
        case .log: AwakeLogPane(model: model)
        }
    }

    // MARK: Overview

    /// What holds the Mac, said once, with the way to change it; then the rules as cards.
    private var overview: some View {
        let words = AwakeHeadline.lantern(model)
        let lit = model.hold.isHolding || !model.others.isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            DashboardHeader(leading: AnyView(AwakeArt(kind: lit ? .lighthouse : .moon, width: 112, glow: model.hold.isHolding)
                                                .frame(width: 120, height: 112, alignment: .bottom)),
                            overline: "AWAKE \u{00B7} THIS MAC", top: words.top, accent: words.accent,
                            extra: headerExtra)

            VStack(alignment: .leading, spacing: 10) {
                LanternSectionHeader(title: "Stay awake when\u{2026}", link: "See sessions") { page = .sessions }
                LanternList {
                    LanternListRow(title: "Agents are working", caption: agentsCaption, divided: false, open: { page = .agents }) {
                        art(.lamp)
                    } accessory: {
                        AwakeSwitch(label: "Stay awake while agents work", isOn: $model.settings.agents)
                    }
                    LanternListRow(title: "Apps are open", caption: appsCaption, open: { page = .apps }) {
                        art(.windows)
                    } accessory: {
                        LanternTag(text: appsStatus.uppercased(), good: appsStatus != "Off")
                    }
                    LanternListRow(title: "Within limits", caption: limitsCaption, open: { page = .limits }) {
                        art(.battery)
                    } accessory: {
                        LanternTag(text: limitsStatus == "None" ? "NONE" : "ALWAYS ON", good: limitsStatus != "None")
                    }
                }
            }
            .padding(.horizontal, 32)
            .padding(.top, 22)
            .padding(.bottom, 28)
        }
    }

    /// A drawing sized to sit at the start of a row.
    private func art(_ kind: AwakeArt.Kind) -> some View {
        AwakeArt(kind: kind, width: min(46, 40 * AwakeArt.aspect(kind)))
    }

    /// Under the headline: the timer's countdown, and the facts that matter while held.
    private var headerExtra: AnyView? {
        guard model.hold.isHolding else { return nil }
        return AnyView(VStack(alignment: .leading, spacing: 8) {
            if case .quiet(let since, let until) = model.hold {
                AwakeCountdownBar(since: since, until: until, now: model.now).frame(width: 300)
            }
            if model.hold.isHolding { factLine }
        })
    }

    /// The bar's actions: the quieter choices first, the call to action last.
    @ViewBuilder
    private var actions: some View {
        switch model.hold {
        case .none:
            LanternButton(title: "For a set time") { page = .timer }
            LanternButton(title: "1 h") { model.act(.keepAwake(until: Date().addingTimeInterval(3600))) }
            LanternButton(title: "Keep awake", cta: true) { model.act(.keepAwake(until: nil)) }
        case .quiet:
            LanternButton(title: "Let it sleep") { model.act(.letSleep) }
            LanternButton(title: "Keep awake", cta: true) { model.act(.keepAwake(until: nil)) }
        default:
            LanternButton(title: "Let it sleep", cta: true) { model.act(.letSleep) }
        }
    }

    /// What the bar's call to action does.
    private var barNote: String {
        switch model.hold {
        case .none: "Keeps this Mac awake until you let it sleep."
        case .quiet: "Awake for now, on a timer. Keep it awake for good, or let it sleep."
        default: "This Mac is kept awake. Let it sleep when you're done."
        }
    }

    /// Where the Mac stands, most pressing first: an agent waiting on the person, the battery
    /// floor, then the lid.
    private var facts: [(text: String, tone: DiskChip.Tone, tick: Bool)] {
        var facts: [(text: String, tone: DiskChip.Tone, tick: Bool)] = []
        if model.hold == .agents, !model.waiting.isEmpty, case .hold(let minutes) = model.settings.waiting {
            facts.append(("\(model.waiting.count) waiting on you: up to \(minutes) min more", .warn, false))
        }
        if let floor = model.settings.batteryFloor, !model.power.onPower {
            facts.append(("Stops at \(floor)%", model.power.battery - floor <= 10 ? .warn : .plain, false))
        }
        if model.lidAvailable, model.survivesLid {
            facts.append(("You can close the lid", .good, true))
        } else {
            facts.append(("Sleeps if you close the lid", .plain, false))
        }
        return facts
    }

    /// As many facts as fit beside the drawing, on one line; the most pressing stay.
    private var factLine: some View {
        let facts = facts
        return ViewThatFits(in: .horizontal) {
            ForEach((1...facts.count).reversed(), id: \.self) { count in
                HStack(spacing: 6) {
                    ForEach(facts.prefix(count), id: \.text) { DiskChip(text: $0.text, tone: $0.tone, tick: $0.tick) }
                }
                .fixedSize()
            }
        }
        .frame(maxWidth: 400, alignment: .leading)
    }

    private var agentsCaption: String {
        model.settings.agents ? "Until \(model.settings.quietMinutes) min after the last one finishes."
                              : "Off. The Mac sleeps as usual while they work."
    }

    private var appsCaption: String {
        let on = model.settings.apps.filter(\.on).map(\.name)
        return on.isEmpty ? "Pick apps that should hold it, like Xcode." : "\(AwakeFormat.names(on)) hold it while open."
    }

    private var limitsCaption: String {
        switch (model.settings.batteryFloor, model.settings.longestHours) {
        case (let floor?, let hours?): "Lets go below \(floor)% battery or after \(hours) h."
        case (let floor?, nil): "Lets go below \(floor)% battery."
        case (nil, let hours?): "Lets go after \(hours) h."
        case (nil, nil): "Nothing stops it once it is holding."
        }
    }

    private var appsStatus: String {
        let on = model.settings.apps.filter(\.on)
        return on.isEmpty ? "Off" : on.count == 1 ? on[0].name : "\(on.count) apps"
    }

    private var limitsStatus: String {
        var parts: [String] = []
        if let floor = model.settings.batteryFloor { parts.append("Below \(floor)%") }
        if let hours = model.settings.longestHours { parts.append("after \(hours) h") }
        return parts.isEmpty ? "None" : parts.joined(separator: " \u{00B7} ")
    }
}
