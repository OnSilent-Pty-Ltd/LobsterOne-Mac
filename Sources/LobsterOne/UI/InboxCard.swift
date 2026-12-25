import SwiftUI

/// The popover's "What's new" card, above the page tabs: who did what, newest messages first,
/// then the bell. One row on its own needs no heading; more get "What's new", the unread total
/// and See all. A message row opens its thread; the rest open the web's notifications.
struct InboxCard: View {
    let items: [InboxItem]
    /// Unread notifications and messages together, for the pill.
    let total: Int
    let now: Date
    let openThread: (String) -> Void
    let openNotifications: () -> Void
    let openMessages: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsHeading {
                heading
            }
            ForEach(items) { item in
                InboxRow(item: item, now: now, roomy: !showsHeading) { open(item) }
            }
        }
        .padding(4)
        .lanternGroup(12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("What's new, \(total) unread")
    }

    private var showsHeading: Bool { items.count > 1 || total > items.count }

    private var heading: some View {
        HStack(spacing: 7) {
            Text("WHAT\u{2019}S NEW")
                .font(BrandFonts.sans(11, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(PopoverPalette.secondary)
            Text(total > 99 ? "99+" : "\(total)")
                .font(BrandFonts.sans(11, weight: .bold))
                .foregroundStyle(PopoverPalette.onBrand)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(PopoverPalette.brand, in: Capsule())
            Spacer(minLength: 4)
            Button(action: seeAll) {
                Text("See all \u{203A}")
                    .font(BrandFonts.sans(12, weight: .bold))
                    .foregroundStyle(PopoverPalette.brandText)
            }
            .buttonStyle(.plain)
            .help("Open your notifications on lobsterone.ai")
        }
        .padding(.horizontal, 10)
        .padding(.top, 7)
        .padding(.bottom, 3)
    }

    /// See all goes where most of the rows are: the inbox when only messages are listed.
    private func seeAll() {
        if items.allSatisfy(\.isMessage) { openMessages() } else { openNotifications() }
    }

    private func open(_ item: InboxItem) {
        if case .message(let threadId) = item.kind { openThread(threadId) } else { openNotifications() }
    }
}

private struct InboxRow: View {
    let item: InboxItem
    let now: Date
    /// A lone row gets a little more air, as it is the whole card.
    let roomy: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                InboxAvatar(item: item)
                VStack(alignment: .leading, spacing: 2) {
                    headline
                        .font(BrandFonts.sans(12.5))
                        .foregroundStyle(PopoverPalette.text)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail = item.detail {
                        Text(detail)
                            .font(BrandFonts.sans(11.5))
                            .italic(item.isMessage)
                            .foregroundStyle(PopoverPalette.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    if item.isMessage {
                        Text("Reply")
                            .font(BrandFonts.sans(11.5, weight: .bold))
                            .foregroundStyle(PopoverPalette.brandText)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 2)
                            .background(PopoverPalette.blush, in: Capsule())
                            .padding(.top, 3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(InboxItem.age(item.at, now: now))
                    .font(BrandFonts.sans(11))
                    .foregroundStyle(PopoverPalette.tertiary)
                    .padding(.top, 1)
                Circle()
                    .fill(PopoverPalette.brand)
                    .frame(width: 6, height: 6)
                    .padding(.top, 6)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, roomy ? 10 : 8)
            .background(hovering ? PopoverPalette.blush : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(LanternPress(depth: 0.99))
        .onHover { hovering = $0 }
        .accessibilityLabel(accessibilityText)
    }

    private var headline: Text {
        if let person = item.person {
            return Text(person).fontWeight(.bold) + Text(" " + item.action)
        }
        // "You're #7 on the weekly Lines board": the rank is the news, so it is bold.
        if item.kind == .rank, let hash = item.action.range(of: #"#\d+"#, options: .regularExpression) {
            return Text(String(item.action[..<hash.lowerBound]))
                + Text(String(item.action[hash])).fontWeight(.bold)
                + Text(String(item.action[hash.upperBound...]))
        }
        let badge = "Achievement unlocked: "
        if item.kind == .achievement, item.action.hasPrefix(badge) {
            return Text(badge) + Text(String(item.action.dropFirst(badge.count))).fontWeight(.bold)
        }
        return Text(item.action)
    }

    private var accessibilityText: String {
        [item.person, item.action, item.detail, InboxItem.age(item.at, now: now) + " ago"]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

/// A person's picture or initial with the emoji on its corner; an emoji alone when no person.
private struct InboxAvatar: View {
    let item: InboxItem
    private let size: CGFloat = 30

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let person = item.person {
                face(person)
                if let emoji = item.emoji {
                    Text(emoji)
                        .font(.system(size: 9))
                        .frame(width: 16, height: 16)
                        .background(LanternPalette.card, in: Circle())
                        .offset(x: 4, y: 4)
                }
            } else {
                Text(item.emoji ?? "\u{2728}")
                    .font(.system(size: 14))
                    .frame(width: size, height: size)
                    .background(PopoverPalette.blush, in: Circle())
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func face(_ person: String) -> some View {
        let initial = Text(InboxItem.initial(person))
            .font(BrandFonts.sans(13, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Self.tint(for: person), in: Circle())
        if let url = item.avatarURL {
            RemoteFace(url: url, size: size) { initial }
        } else {
            initial
        }
    }

    /// The same colour for the same name, from a few warm Horizon tones.
    static func tint(for name: String) -> Color {
        let tones: [UInt32] = [0x3F7D66, 0x5A6FB0, 0x8A5BA8, 0xC84B20, 0xA0742A, 0x2E7A8C]
        let sum = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return Color(nsColor: NSColor(hex: tones[sum % tones.count]))
    }
}

/// A person's picture in a circle, or `initial` until it is here. In place of `AsyncImage`, which
/// reads a picture of any size.
private struct RemoteFace<Initial: View>: View {
    let url: URL
    let size: CGFloat
    @ViewBuilder let initial: Initial
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFill().frame(width: size, height: size).clipShape(Circle())
            } else {
                initial
            }
        }
        .task(id: url) { image = await Self.load(url, side: Int(size * 3)) }
    }

    private static func load(_ url: URL, side: Int) async -> NSImage? {
        await Task.detached(priority: .utility) { () -> NSImage? in
            guard let data = await RemotePhoto.data(for: URLRequest(url: url)),
                  let small = RemotePhoto.scaled(data, side: side) else { return nil }
            return NSImage(cgImage: small, size: .zero)
        }.value
    }
}
