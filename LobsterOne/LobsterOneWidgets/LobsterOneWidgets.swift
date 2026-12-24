import SwiftUI
import WidgetKit

/// The desktop widgets. They only draw: everything they show is in the file the app writes
/// (WidgetFeed.swift), and the drawing itself is in Widgets/, shared with the app and its tests.
@main
struct LobsterOneWidgets: WidgetBundle {
    var body: some Widget {
        ChaseWidget()
        CodingNowWidget()
        KudosWidget()
        MomentWidget()
        CrewLogWidget()
        DayWidget()
        SessionWidget()
    }
}

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    var kudosWaiting = false
}

struct SnapshotProvider: TimelineProvider {
    let kind: WidgetKind

    func placeholder(in context: Context) -> SnapshotEntry { SnapshotEntry(date: Date(), snapshot: .sample()) }

    /// The gallery shows the sample until there is something of your own.
    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        let entry = entry(at: Date())
        let isEmpty = entry.snapshot?.signedIn != true || !(entry.snapshot?.fills(kind) ?? false)
        completion(context.isPreview && isEmpty ? SnapshotEntry(date: Date(), snapshot: .sample()) : entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let now = Date(), first = entry(at: now)
        // A widget just added needs what the app has not read yet: say so, and it answers at once.
        if let missing = WidgetSnapshot.missing(first.snapshot, for: kind) {
            WidgetStore.shared?.ask(missing, for: kind)
            DistributedNotificationCenter.default().postNotificationName(WidgetStore.knock, object: nil, deliverImmediately: true)
        }
        let later = moments(after: now, in: first.snapshot).map {
            SnapshotEntry(date: $0, snapshot: first.snapshot, kudosWaiting: first.kudosWaiting)
        }
        // The app asks for a redraw when something changes. When nothing does, this picks up that it
        // has been heard from since, before the tile would call its figures old.
        completion(Timeline(entries: [first] + later, policy: .after(now.addingTimeInterval(30 * 60))))
    }

    private func entry(at date: Date) -> SnapshotEntry {
        let snapshot = WidgetStore.shared?.read()
        let waiting = snapshot?.moment.map { WidgetStore.shared?.hasWaitingKudos(for: $0.id) ?? false } ?? false
        return SnapshotEntry(date: date, snapshot: snapshot, kudosWaiting: waiting)
    }

    /// When the tile should change with no news at all: an orange or ink Chase going back to
    /// normal, the session resetting or moving along, and midnight ending the day.
    private func moments(after now: Date, in snapshot: WidgetSnapshot?) -> [Date] {
        var out: [Date] = []
        if kind == .chase, let at = snapshot?.race?.event?.at { out.append(at.addingTimeInterval(ChaseStory.eventLasts + 1)) }
        if kind == .session {
            out += (1...3).map { now.addingTimeInterval(Double($0) * 15 * 60) }
            if let reset = snapshot?.session?.resetsAt { out.append(reset.addingTimeInterval(1)) }
        }
        if [.chase, .day, .crewLog].contains(kind), let midnight = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)) {
            out.append(midnight.addingTimeInterval(1))
        }
        if [.chase, .codingNow, .crewLog, .session].contains(kind), let updated = snapshot?.updatedAt {
            out.append(updated.addingTimeInterval(WidgetSnapshot.freshFor + 1))
        }
        return out.filter { $0 > now }.sorted()
    }
}

private struct EntryView: View {
    let kind: WidgetKind
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        WidgetTile(kind: kind, size: family == .systemSmall ? .small : family == .systemLarge ? .large : .medium,
                   snapshot: entry.snapshot, date: entry.date, faces: WidgetStore.shared?.facesFolder, kudosWaiting: entry.kudosWaiting)
            .widgetURL(kind.url)
    }
}

private func tile(_ kind: WidgetKind, _ sizes: [WidgetFamily]) -> some WidgetConfiguration {
    StaticConfiguration(kind: kind.rawValue, provider: SnapshotProvider(kind: kind)) { EntryView(kind: kind, entry: $0) }
        .configurationDisplayName(kind.title)
        .description(kind.about)
        .supportedFamilies(sizes)
        .contentMarginsDisabled()
}

struct ChaseWidget: Widget {
    var body: some WidgetConfiguration {
        tile(.chase, [.systemSmall, .systemMedium, .systemLarge])
    }
}

struct CodingNowWidget: Widget {
    var body: some WidgetConfiguration {
        tile(.codingNow, [.systemSmall, .systemMedium])
    }
}

struct KudosWidget: Widget {
    var body: some WidgetConfiguration {
        tile(.kudos, [.systemSmall, .systemMedium])
    }
}

struct MomentWidget: Widget {
    var body: some WidgetConfiguration {
        tile(.moment, [.systemMedium])
    }
}

struct CrewLogWidget: Widget {
    var body: some WidgetConfiguration {
        tile(.crewLog, [.systemLarge])
    }
}

struct DayWidget: Widget {
    var body: some WidgetConfiguration {
        tile(.day, [.systemSmall, .systemMedium])
    }
}

struct SessionWidget: Widget {
    var body: some WidgetConfiguration {
        tile(.session, [.systemSmall])
    }
}
