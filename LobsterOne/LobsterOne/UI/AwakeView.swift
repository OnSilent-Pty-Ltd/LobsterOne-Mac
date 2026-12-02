import AppKit
import SwiftUI

/// The Awake window's drawings, cut from one generated sheet (`Resources/Awake`) in the same hand
/// as the Disk window's.
struct AwakeArt: View {
    enum Kind: String { case lighthouse, lamp, moon, hourglass, chair, battery, logbook, windows }

    let kind: Kind
    var width: CGFloat = 150

    var body: some View {
        SpotArt(name: "awake-\(kind.rawValue)", folder: "Awake", width: width)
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

/// The Awake window: what is keeping this Mac awake, the rules that decide it, and the limits on them.
@MainActor
final class AwakeWindow {
    static let shared = AwakeWindow()
    private var window: NSWindow?

    func show(model: AwakeModel) {
        window?.close()
        let host = NSHostingController(rootView: AwakeView(model: model))
        host.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable]
        window.title = "Awake"
        window.titlebarAppearsTransparent = true
        window.backgroundColor = PopoverPalette.backgroundNS
        window.isReleasedWhenClosed = false
        self.window = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

struct AwakeView: View {
    enum Page: Hashable { case overview, sessions, agents, timer, apps, lid, limits, log }

    @ObservedObject var model: AwakeModel
    @State var page: Page = .overview
    @State var question: DiskQuestion?

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 244)
            Rectangle().fill(PopoverPalette.divider).frame(width: 1)
            pane
                .padding(.horizontal, 28)
                .padding(.top, 12)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: AppWindow.fitted.width, height: AppWindow.fitted.height)
        .background(PopoverPalette.background)
        .foregroundStyle(PopoverPalette.text)
        .font(DiskFont.sans(14))
        .overlay { if let question { DiskDialog(question: question) { self.question = nil } } }
        .animation(.easeOut(duration: 0.15), value: question?.id)
    }

    private func ask(_ question: DiskQuestion) { self.question = question }

    @ViewBuilder
    private var pane: some View {
        switch page {
        case .overview: overview
        case .sessions: AwakeSessionsPane(model: model)
        case .agents: AwakeAgentsPane(model: model)
        case .timer: AwakeTimerPane(model: model)
        case .apps: AwakeAppsPane(model: model)
        case .lid: AwakeLidPane(model: model, ask: ask)
        case .limits: AwakeLimitsPane(model: model)
        case .log: AwakeLogPane(model: model)
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        let settings = model.settings
        let working = model.working.count
        return VStack(alignment: .leading, spacing: 2) {
            sidebarRow(.overview, symbol: "moon", title: "Overview")

            DiskSidebarGroup(title: "Right now")
            sidebarRow(.sessions, symbol: "terminal", title: "Sessions",
                       value: working > 0 ? "\(working) working" : nil,
                       note: model.others.isEmpty ? nil : AwakeFormat.count(model.others.count, "other app", "other apps"),
                       flag: working == 0 && !model.waiting.isEmpty)

            DiskSidebarGroup(title: "Stay awake")
            sidebarRow(.agents, symbol: "bolt", title: "Agents", note: settings.agents ? "On" : "Off")
            sidebarRow(.timer, symbol: "timer", title: "Timer", value: timerValue)
            sidebarRow(.apps, symbol: "macwindow", title: "Apps",
                       note: settings.apps.contains(where: \.on) ? "On" : "Off")
            if model.lidAvailable {
                sidebarRow(.lid, symbol: "laptopcomputer", title: "Lid closed",
                           note: settings.helper == .notSetUp ? "Set up" : settings.lidClosed ? "On" : "Off")
            }

            DiskSidebarGroup(title: "Stay safe")
            sidebarRow(.limits, symbol: "battery.50percent", title: "Limits")

            DiskSidebarGroup(title: "Kept")
            sidebarRow(.log, symbol: "book", title: "Log")

            Spacer(minLength: 0)
            HStack(spacing: 7) {
                Image(systemName: model.power.onPower ? "powerplug" : "battery.50percent")
                    .font(.system(size: 11, weight: .medium))
                Text(model.power.onPower ? "On power \u{00B7} \(model.power.battery)%" : "On battery \u{00B7} \(model.power.battery)%")
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(DiskFont.sans(12))
            .foregroundStyle(PopoverPalette.secondary)
            .frame(height: 28)
            .padding(.leading, 10)
        }
        .padding(.horizontal, 10)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(PopoverPalette.card)
    }

    private var timerValue: String? {
        guard case .timer(let until) = model.hold else { return nil }
        return until.map { AwakeFormat.duration($0.timeIntervalSince(model.now)) } ?? "On"
    }

    private func sidebarRow(_ target: Page, symbol: String, title: String, value: String? = nil, note: String? = nil, flag: Bool = false) -> some View {
        DiskSidebarRow(symbol: symbol, title: title, selected: page == target, value: value, note: note, flag: flag) { page = target }
    }

    // MARK: Overview

    /// One statement, one button, and what stands behind the statement. Everything else has its own page.
    private var overview: some View {
        let headline = AwakeHeadline(model)
        return VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(headline.label)
                        .font(DiskFont.sans(13.5))
                        .foregroundStyle(PopoverPalette.secondary)
                    Text(headline.big)
                        .font(DiskFont.sans(44, weight: .semibold))
                        .tracking(-0.03 * 44)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if !headline.line.isEmpty {
                        Text(headline.line)
                            .font(DiskFont.sans(13.5))
                            .foregroundStyle(PopoverPalette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 8) { actions }
                        .padding(.top, 12)
                }
                Spacer(minLength: 0)
                AwakeArt(kind: model.hold.isHolding || !model.others.isEmpty ? .lighthouse : .moon,
                         width: model.hold.isHolding || !model.others.isEmpty ? 132 : 170)
            }
            .padding(.top, 8)

            if model.hold.isHolding {
                VStack(alignment: .leading, spacing: 10) {
                    if case .quiet(let since, let until) = model.hold {
                        AwakeCountdownBar(since: since, until: until, now: model.now)
                    }
                    HStack(spacing: 6) { facts }
                }
            }

            let tools = AwakeSession.Tool.allCases.filter { tool in model.sessions.contains { $0.tool == tool && $0.state != .ended } }
            if !tools.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    DiskSectionTitle(text: "Agents")
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(tools.enumerated()), id: \.element) { index, tool in
                            if index > 0 { Rectangle().fill(PopoverPalette.divider).frame(height: 1) }
                            let status = Self.status(model.sessions.filter { $0.tool == tool && $0.state != .ended })
                            DiskNavRow(symbol: "terminal", title: tool.name, trailing: status.text, warn: status.warn) { page = .sessions }
                        }
                    }
                    .background(PopoverPalette.card, in: RoundedRectangle(cornerRadius: 14))
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                DiskSectionTitle(text: "Rules")
                VStack(alignment: .leading, spacing: 0) {
                    DiskNavRow(symbol: "bolt", title: "While agents work",
                               trailing: model.settings.agents ? "\(model.settings.quietMinutes) min after the last one" : "Off") { page = .agents }
                    Rectangle().fill(PopoverPalette.divider).frame(height: 1)
                    DiskNavRow(symbol: "macwindow", title: "While apps are open", trailing: appsStatus) { page = .apps }
                    Rectangle().fill(PopoverPalette.divider).frame(height: 1)
                    if model.lidAvailable {
                        DiskNavRow(symbol: "laptopcomputer", title: "With the lid closed",
                                   trailing: lidStatus, warn: model.settings.helper == .notSetUp) { page = .lid }
                        Rectangle().fill(PopoverPalette.divider).frame(height: 1)
                    }
                    DiskNavRow(symbol: "battery.50percent", title: "Limits", trailing: limitsStatus) { page = .limits }
                }
                .background(PopoverPalette.card, in: RoundedRectangle(cornerRadius: 14))
            }
            .padding(.top, 6)
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch model.hold {
        case .none:
            DiskPill(title: "Keep awake", filled: true) { model.act(.keepAwake(until: nil)) }
            DiskPill(title: "For a set time") { page = .timer }
        case .quiet:
            DiskPill(title: "Keep awake", filled: true) { model.act(.keepAwake(until: nil)) }
            DiskPill(title: "Let it sleep") { model.act(.letSleep) }
        default:
            DiskPill(title: "Let it sleep", filled: true) { model.act(.letSleep) }
        }
    }

    /// Where the Mac stands: the lid, and the power.
    @ViewBuilder
    private var facts: some View {
        if model.hold.isHolding {
            if model.lidAvailable, model.survivesLid {
                DiskChip(text: "You can close the lid", tone: .good, tick: true)
            } else {
                DiskChip(text: "Sleeps if you close the lid", tone: .plain)
            }
        }
        if model.hold == .agents, !model.waiting.isEmpty, case .hold(let minutes) = model.settings.waiting {
            DiskChip(text: "\(model.waiting.count) waiting on you: up to \(minutes) min more", tone: .warn)
        }
        if let floor = model.settings.batteryFloor, !model.power.onPower, model.hold.isHolding {
            DiskChip(text: "Stops at \(floor)%", tone: model.power.battery - floor <= 10 ? .warn : .plain)
        }
    }

    private var lidStatus: String {
        if model.settings.helper == .notSetUp { return "Set up" }
        guard model.settings.lidClosed else { return "Off" }
        return model.settings.lidOnPowerOnly ? "On power only" : "On"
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

    /// One tool's sessions in a few words; a warning when all it has is waiting on the person.
    static func status(_ sessions: [AwakeSession]) -> (text: String, warn: Bool) {
        let working = sessions.filter { $0.state == .working }.count
        let waiting = sessions.filter { $0.state == .waiting }.count
        if working > 0 {
            return ("\(working) working" + (waiting > 0 ? " \u{00B7} \(waiting) waiting" : ""), false)
        }
        if waiting > 0 { return ("\(waiting) waiting on you", true) }
        return ("Finished", false)
    }
}
