import AppKit
import Combine
import Foundation
import ImageIO
import UniformTypeIdentifiers
import WidgetKit

/// Keeps the desktop widgets' file in step: reads what the placed widgets need, fetches the photos,
/// tells macOS which ones to redraw, and sends the kudos given from them.
///
/// Costs nothing for anyone without a widget: it asks macOS which are placed before every read,
/// and reads only those parts. Uses the signed-in session, as DashboardService does. Tokens are
/// never logged.
@MainActor
final class WidgetFeed {
    private let store: WidgetStore?
    private let keychain: KeychainService
    private let auth: AuthService
    private let session: URLSession
    private let placedKinds: () async -> Set<WidgetKind>
    private let reload: (WidgetKind) -> Void

    private var snapshot: WidgetSnapshot?
    private var timer: Timer?
    private var knocks: NSObjectProtocol?
    private var reading = false
    private var readAgain = false
    private var lastReload: [WidgetKind: Date] = [:]
    /// Tiles whose figures crept on too soon after a redraw: redrawn with a later save, once due.
    private var pending: Set<WidgetKind> = []
    /// When a widget that had nothing at all was last redrawn for asking.
    private var lastAnswered: [WidgetKind: Date] = [:]
    /// Moves on at every sign-in and sign-out, so work begun for one account can tell it is over.
    private var era = 0
    /// The menu bar's figures, for Your day and Session. Set from outside with each poll.
    private var today: DashboardToday?
    /// The local day those figures were read on; they carry no date of their own.
    private var todayRead: String?
    private var quota: QuotaState?

    static let interval: TimeInterval = 5 * 60
    /// macOS rations redraws, so figures that only crept on wait for this; news does not.
    static let quietReload: TimeInterval = 10 * 60
    /// How long a post you cheered stays up to say so.
    static let photoLasts: TimeInterval = 24 * 60 * 60
    nonisolated static let kudosLinger: TimeInterval = 10 * 60

    init(store: WidgetStore? = .shared, keychain: KeychainService? = nil, auth: AuthService? = nil, session: URLSession = .shared,
         placedKinds: @escaping () async -> Set<WidgetKind> = WidgetFeed.placed,
         reload: @escaping (WidgetKind) -> Void = { WidgetCenter.shared.reloadTimelines(ofKind: $0.rawValue) }) {
        self.store = store
        self.keychain = keychain ?? KeychainService()
        self.auth = auth ?? AuthService()
        self.session = session
        self.placedKinds = placedKinds
        self.reload = reload
    }

    /// The widgets on this Mac's desktop and in Notification Center.
    static func placed() async -> Set<WidgetKind> {
        await withCheckedContinuation { done in
            WidgetCenter.shared.getCurrentConfigurations { result in
                done.resume(returning: Set(((try? result.get()) ?? []).compactMap { WidgetKind(rawValue: $0.kind) }))
            }
        }
    }

    // MARK: On and off

    func start() {
        guard store != nil, timer == nil else { return }
        era += 1
        snapshot = store?.read().flatMap { $0.signedIn ? $0 : nil }
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
        timer?.tolerance = 30
        knocks = DistributedNotificationCenter.default().addObserver(forName: WidgetStore.knock, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
        Task { await refresh() }
    }

    /// Signed out: the file and the photos go, and the widgets say so.
    func signOut() {
        era += 1
        timer?.invalidate()
        timer = nil
        if let knocks { DistributedNotificationCenter.default().removeObserver(knocks) }
        knocks = nil
        snapshot = nil
        today = nil
        todayRead = nil
        quota = nil
        pending = []
        lastAnswered = [:]
        guard let store else { return }
        store.removeAll()
        do { try store.write(.signedOut()) } catch { DebugLog.shared.log("Widgets: could not write: \(error.localizedDescription)") }
        WidgetKind.allCases.forEach(reload)
    }

    func update(today: DashboardToday?, at now: Date = Date()) {
        // Before the check for a change: the same figures read again after midnight are today's.
        todayRead = WidgetTile.day(now)
        guard today != self.today else { return }
        self.today = today
        applyLocal()
    }

    func update(quota: QuotaState) {
        self.quota = quota
        applyLocal()
    }

    /// The parts that come from the menu bar's own poll need no request.
    private func applyLocal() {
        guard timer != nil, var next = snapshot else { return }
        fillLocal(&next)
        save(next)
    }

    private func fillLocal(_ next: inout WidgetSnapshot, now: Date = Date()) {
        if let quota, !quota.isOffline {
            next.session = quota.hasQuota
                ? .init(percent: quota.percentUsed, isReal: quota.isRealQuota, resetsAt: quota.anthropicState?.fiveHourResetsAt) : nil
        }
        // The server lists the others; whether you are at it is the menu bar's own rate.
        let working = quota.map { !$0.isOffline && $0.tokensPerMinute > 0 } ?? false
        next.now?.you = working ? next.race?.you?.person ?? next.log?.members.first(where: \.person.isYou)?.person : nil
        // After midnight the last poll's figures are yesterday's until the next one.
        if let today, var day = next.day, day.day == WidgetTile.day(now), todayRead == day.day {
            (day.lines, day.prs, day.activeSeconds) = (today.linesNet, today.prs, today.activeSeconds)
            next.day = day
        }
    }

    // MARK: Reading

    func refresh() async {
        guard let store, timer != nil else { return }
        // A knock during a read is answered after it, or a kudos could wait five minutes.
        if reading { readAgain = true; return }
        reading = true
        defer { reading = false }
        repeat {
            readAgain = false
            await sendKudos(store, era: era)
            await read(store, era: era)
        } while readAgain && timer != nil
    }

    private func read(_ store: WidgetStore, era: Int) async {
        let placed = await placedKinds()
        guard !placed.isEmpty, era == self.era, timer != nil else { return }
        let parts = Self.parts(for: placed)
        do {
            let answer: WidgetAnswer? = parts.isEmpty ? nil
                : try JSONDecoder().decode(WidgetAnswer.self, from: try await call("GET", Self.path(parts), era: era))
            let photos = await photos(for: answer?.photoURLs ?? [:], in: store)
            // Signed out while it was reading: nothing of the old account may be written back.
            guard era == self.era else {
                try? FileManager.default.removeItem(at: store.facesFolder)
                return
            }
            var next = answer?.snapshot(over: snapshot, photos: photos, at: Date()) ?? snapshot ?? WidgetSnapshot(updatedAt: Date())
            next.updatedAt = Date()
            next.signedIn = true
            fillLocal(&next)
            answerAsks(store, with: next)
            save(next)
            if answer != nil { prune(store, keeping: next) }
        } catch {
            DebugLog.shared.log("Widgets: could not read: \(error.localizedDescription)")
        }
    }

    static func path(_ parts: [String], timeZone: TimeZone = .current) -> String {
        let zone = timeZone.identifier.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return "/v1/social/widgets?parts=\(parts.joined(separator: ","))&tz=\(zone)"
    }

    /// Race also carries your photo and who is coding lights the green dots, so the tiles that show
    /// them ask for those too.
    static func parts(for kinds: Set<WidgetKind>) -> [String] {
        var parts = Set(kinds.compactMap(\.part))
        if kinds.contains(.chase) || kinds.contains(.crewLog) { parts.insert("now") }
        // Your own photo, for your seat.
        if kinds.contains(.codingNow) { parts.insert("race") }
        if kinds.contains(.day) { parts.formUnion(["race", "kudos"]) }
        return parts.sorted()
    }

    /// Widgets that came up empty are redrawn with this read, changed or not: the app may have had
    /// these figures all along. One that lacks a part is redrawn only when there is now something
    /// in it, and one that keeps finding no file only so often, so no widget can ask in circles.
    private func answerAsks(_ store: WidgetStore, with next: WidgetSnapshot, now: Date = Date()) {
        for (kind, missing) in store.waitingAsks() {
            store.clearAsk(for: kind)
            switch missing {
            case .part where !next.fills(kind): continue
            case .everything where now.timeIntervalSince(lastAnswered[kind] ?? .distantPast) < Self.quietReload: continue
            case .everything: lastAnswered[kind] = now
            case .part: break
            }
            pending.insert(kind)
            lastReload[kind] = nil
        }
    }

    // MARK: Writing

    private func save(_ next: WidgetSnapshot) {
        guard let store else { return }
        let old = snapshot
        do {
            try store.write(next)
            snapshot = next
        } catch {
            DebugLog.shared.log("Widgets: could not write: \(error.localizedDescription)")
            return
        }
        let now = Date()
        for (kind, isNews) in Self.changes(from: old, to: next) {
            pending.insert(kind)
            if isNews { lastReload[kind] = nil }
        }
        redrawDue(at: now)
    }

    var waitingToRedraw: Set<WidgetKind> { pending }

    /// Redraws what is waiting and may be drawn again.
    func redrawDue(at now: Date) {
        for kind in pending where now.timeIntervalSince(lastReload[kind] ?? .distantPast) >= Self.quietReload {
            lastReload[kind] = now
            pending.remove(kind)
            reload(kind)
        }
    }

    /// Which widgets look different now, and whether it is news (redrawn at once) or a figure
    /// that crept on (redrawn when it is due).
    static func changes(from old: WidgetSnapshot?, to new: WidgetSnapshot) -> [WidgetKind: Bool] {
        guard let old, old.signedIn == new.signedIn else {
            return Dictionary(uniqueKeysWithValues: WidgetKind.allCases.map { ($0, true) })
        }
        var out: [WidgetKind: Bool] = [:]
        func mark(_ kind: WidgetKind, _ changed: Bool, news: Bool) {
            if changed { out[kind] = (out[kind] ?? false) || news }
        }
        let people = old.now?.people != new.now?.people
        mark(.chase, old.race != new.race || people,
             news: old.race == nil || old.race?.event != new.race?.event || old.race?.members.map(\.person.id) != new.race?.members.map(\.person.id))
        // Others coming and going is news; your own stops and starts can wait their turn.
        mark(.codingNow, old.now != new.now, news: people || old.now?.total != new.now?.total || old.now?.following != new.now?.following)
        mark(.kudos, old.kudos != new.kudos, news: true)
        mark(.moment, old.moment != new.moment, news: old.moment?.id != new.moment?.id || old.moment?.hasKudos != new.moment?.hasKudos)
        mark(.crewLog, old.log != new.log || people, news: old.log == nil)
        mark(.day, old.day != new.day || old.kudos != new.kudos, news: old.day == nil)
        let percent = { (s: WidgetSnapshot.Session?) in s.map { Int($0.percent.rounded()) } }
        // The reported reset drifts by seconds between polls: the same window, not news.
        let sameWindow = switch (old.session?.resetsAt, new.session?.resetsAt) {
        case (nil, nil): true
        case (let a?, let b?): PaceNotifier.sameWindow(a.timeIntervalSince1970, b)
        default: false
        }
        mark(.session, percent(old.session) != percent(new.session) || !sameWindow || old.session?.isReal != new.session?.isReal,
             news: old.session == nil || !sameWindow)
        return out
    }

    // MARK: Kudos

    private func sendKudos(_ store: WidgetStore, era: Int) async {
        for id in store.waitingKudos() {
            guard era == self.era else { return }
            do {
                _ = try await call("POST", "/v1/social/kudos/\(id)", body: ["emoji": "\u{1F44F}"], era: era)
                guard era == self.era else { return }
                if var next = snapshot, next.moment?.id == id, next.moment?.hasKudos == false {
                    next.moment?.hasKudos = true
                    next.moment?.kudos += 1
                    next.moment?.kudosAt = Date()
                    // The file says so before the outbox stops saying it, so the card never flickers back.
                    save(next)
                }
                store.clearKudos(for: id)
            } catch Failure.http(let status) where (400..<500).contains(status) && status != 408 && status != 429 {
                // The post is gone, or can't be cheered: asking again won't help.
                store.clearKudos(for: id)
                reload(.moment)
            } catch {
                DebugLog.shared.log("Widgets: kudos not sent, will try again: \(error.localizedDescription)")
            }
        }
    }

    // MARK: Photos

    /// Fetches the photos not in hand and answers with each person's file. One that fails leaves
    /// the initial, and is tried again next time.
    private func photos(for urls: [String: URL], in store: WidgetStore) async -> [String: String] {
        var files: [String: String] = [:]
        await withTaskGroup(of: (String, String?).self) { group in
            for (id, url) in urls {
                let name = Self.photoName(url)
                let file = store.facesFolder.appendingPathComponent(name)
                // Some addresses (GitHub's) stay the same when the photo changes, so a day-old one is
                // fetched again; until then, and if that fails, the one in hand stays.
                if let made = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date {
                    files[id] = name
                    if Date().timeIntervalSince(made) < Self.photoLasts { continue }
                }
                group.addTask { [session] in
                    guard let (data, response) = try? await session.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)),
                          (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 5_000_000,
                          let small = Self.thumbnail(data) else { return (id, nil) }
                    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                             attributes: [.posixPermissions: 0o700])
                    return (id, (try? small.write(to: file, options: .atomic)) == nil ? nil : name)
                }
            }
            for await (id, name) in group { if let name { files[id] = name } }
        }
        return files
    }

    /// A name for the file from its address, so a new photo gets a new file.
    nonisolated static func photoName(_ url: URL) -> String {
        let hash = url.absoluteString.utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        return String(hash, radix: 16) + ".jpg"
    }

    /// Widgets have little memory to draw in, so a photo is kept only as large as the largest tile shows it.
    nonisolated static func thumbnail(_ data: Data, side: Int = 400) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(target) ? out as Data : nil
    }

    /// Photos of people no longer shown anywhere are deleted.
    private func prune(_ store: WidgetStore, keeping snapshot: WidgetSnapshot) {
        let wanted = Set(snapshot.people.compactMap(\.photo))
        for name in (try? FileManager.default.contentsOfDirectory(atPath: store.facesFolder.path)) ?? [] where !wanted.contains(name) {
            try? FileManager.default.removeItem(at: store.facesFolder.appendingPathComponent(name))
        }
    }

    // MARK: Requests

    enum Failure: Error {
        case signedOut
        case unauthorized
        case http(Int)
    }

    /// One call, with the session refreshed once when it has expired (they last an hour).
    private func call(_ method: String, _ path: String, body: [String: String]? = nil, era: Int) async throws -> Data {
        guard let tokens = try? keychain.getTokens() else { throw Failure.signedOut }
        do {
            return try await send(method, path, body: body, idToken: tokens.idToken)
        } catch Failure.unauthorized {
            let refreshed = try await auth.refreshTokens(refreshToken: tokens.refreshToken)
            // Signed out meanwhile: don't put the old session back.
            guard era == self.era else { throw Failure.signedOut }
            try? keychain.saveTokens(idToken: refreshed.id_token, refreshToken: tokens.refreshToken)
            return try await send(method, path, body: body, idToken: refreshed.id_token)
        }
    }

    private func send(_ method: String, _ path: String, body: [String: String]?, idToken: String) async throws -> Data {
        guard let url = URL(string: Constants.apiURL + path) else { throw Failure.http(0) }
        // The shared cache goes by address and not by who is asking: it must not answer for another account.
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = method
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        request.setValue(AppVersion.userAgent, forHTTPHeaderField: "User-Agent")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { throw Failure.unauthorized }
        guard (200...299).contains(status) else { throw Failure.http(status) }
        return data
    }
}

extension WidgetSnapshot {
    /// Everyone in it, for their photos.
    var people: [Person] {
        var all: [Person] = []
        if let race { all += race.members.map(\.person) }
        if let log { all += log.members.map(\.person) }
        if let now { all += now.people }
        if let kudos { all += kudos.people.map(\.person) }
        if let moment { all.append(moment.person) }
        return all
    }
}

/// GET /v1/social/widgets, read into the snapshot. A part that was not asked for is absent, and
/// what the snapshot had for it goes: no widget shows it.
struct WidgetAnswer: Decodable {
    struct Face: Decodable {
        let user_id: String
        let name: String
        let avatar_url: String?
        let is_you: Bool?
    }
    struct Race: Decodable {
        struct Member: Decodable { let rank: Int; let total: Double; let slots: [Double] }
        let size: Int
        let members: [Both<Member>]
    }
    struct Log: Decodable {
        struct Member: Decodable { let streak: Int; let days: [Double] }
        let days: [String]
        let members: [Both<Member>]
    }
    struct Now: Decodable { let scope: String; let total: Int; let people: [Face] }
    struct Kudos: Decodable {
        struct Board: Decodable { let period: String?; let metric: String }
        struct Cheer: Decodable { let emoji: String }
        let total: Int
        let title: String?
        let board: Board?
        let people: [Both<Cheer>]
    }
    struct Moment: Decodable {
        struct Data: Decodable { let rank: Int?; let level: Int? }
        let id: String
        let event_type: String
        let title: String
        let data: Data?
        let kudos_count: Int
        let has_kudos: Bool
    }
    struct Slots: Decodable { let tokens: [Double] }

    /// A person and what is said about them, side by side in one JSON object.
    struct Both<Rest: Decodable>: Decodable {
        let face: Face
        let rest: Rest
        init(from decoder: Decoder) throws {
            face = try Face(from: decoder)
            rest = try Rest(from: decoder)
        }
    }

    let day: String
    let race: Race?
    let log: Log?
    let now: Now?
    let kudos: Kudos?
    let moment: Both<Moment>?
    let day_slots: Slots?

    private var faces: [Face] {
        var all: [Face] = []
        if let race { all += race.members.map(\.face) }
        if let log { all += log.members.map(\.face) }
        if let now { all += now.people }
        if let kudos { all += kudos.people.map(\.face) }
        if let moment { all.append(moment.face) }
        return all
    }

    /// Person → photo address. https only.
    var photoURLs: [String: URL] {
        Dictionary(faces.compactMap { face in
            face.avatar_url.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? (face.user_id, $0) : nil }
        }, uniquingKeysWith: { a, _ in a })
    }

    func snapshot(over old: WidgetSnapshot?, photos: [String: String], at date: Date) -> WidgetSnapshot {
        func person(_ face: Face) -> WidgetSnapshot.Person {
            .init(id: face.user_id, name: face.name, isYou: face.is_you ?? false, photo: photos[face.user_id])
        }
        var next = WidgetSnapshot(updatedAt: date)
        next.session = old?.session
        if let race {
            var new = WidgetSnapshot.Race(day: day, size: race.size, members: race.members.map {
                .init(person: person($0.face), rank: $0.rest.rank, total: $0.rest.total, slots: $0.rest.slots)
            })
            new.event = WidgetSnapshot.Race.event(from: old?.race, to: new, at: date)
            next.race = new
        }
        if let log {
            next.log = .init(days: log.days, members: log.members.map { .init(person: person($0.face), streak: $0.rest.streak, lines: $0.rest.days) })
        }
        if let now {
            next.now = .init(following: now.scope == "following", total: now.total, people: now.people.map(person))
        }
        if let kudos {
            next.kudos = .init(total: kudos.total, reason: Self.reason(kudos), people: kudos.people.map { .init(person: person($0.face), emoji: $0.rest.emoji) })
        }
        if let old = old?.moment, old.hasKudos, let at = old.kudosAt, date.timeIntervalSince(at) < WidgetFeed.kudosLinger {
            // The next post is ready, but the one you just cheered gets a moment to say so.
            next.moment = old
        } else if let moment {
            let m = moment.rest
            next.moment = .init(id: m.id, person: person(moment.face), title: Self.title(m), medal: Self.medal(m), kudos: m.kudos_count, hasKudos: m.has_kudos)
        }
        if let day_slots {
            // The figures come from the menu bar's poll; until it answers, the race has your lines.
            let kept = old?.day?.day == day ? old?.day : nil
            next.day = .init(day: day, lines: kept?.lines ?? Int(next.race?.you?.total ?? 0), prs: kept?.prs ?? 0,
                             activeSeconds: kept?.activeSeconds ?? 0, slots: day_slots.tokens)
        }
        return next
    }

    static func title(_ moment: Moment) -> String {
        switch (moment.event_type, moment.data?.rank, moment.data?.level) {
        case ("rank_update", let rank?, _): "Ranked \(WidgetWords.ordinal(rank)) this week"
        case ("level_up", _, let level?): "Reached level \(level)"
        default: moment.title
        }
    }

    static func medal(_ moment: Moment) -> String? {
        switch (moment.event_type, moment.data?.rank, moment.data?.level) {
        case ("rank_update", let rank?, _): WidgetWords.ordinal(rank)
        case ("level_up", _, let level?): "Lv \(level)"
        default: nil
        }
    }

    /// What of yours was cheered: a post by its title, a place on a board by its name.
    static func reason(_ kudos: Kudos) -> String {
        if let title = kudos.title {
            if let match = title.firstMatch(of: #/^Ranked #(\d+) globally this week$/#), let rank = Int(match.1) {
                return "You ranked \(WidgetWords.ordinal(rank)) this week"
            }
            if let match = title.firstMatch(of: #/^Reached Level (\d+)/#) { return "You reached level \(match.1)" }
            return title
        }
        let what = switch kudos.board?.metric {
        case "lines_net": "For your lines"
        case "prs": "For your PRs"
        case "commits": "For your commits"
        case "active_seconds": "For your hours"
        case "xp": "For your XP"
        default: "For your place on the board"
        }
        let when = switch kudos.board?.period {
        case "today": " today"
        case "7d", "this_week": " this week"
        case "30d", "this_month": " this month"
        default: ""
        }
        return what + when
    }
}
