import Foundation

/// Clearing by itself: for each kind of leftover, a switch and a number of days. With the switch on,
/// what the Disk window already calls safe is cleared once it has also been left alone that long.
/// Every switch is off until the person turns it on; nothing here widens what counts as safe.
nonisolated enum DiskAutoClean {
    enum Target: String, CaseIterable, Sendable {
        case worktrees, scratch, version, build, npx, simulator

        init(_ kind: DiskItem.Kind) {
            switch kind {
            case .scratch: self = .scratch
            case .version: self = .version
            case .build: self = .build
            case .npx: self = .npx
            case .simulator: self = .simulator
            }
        }
    }

    /// What the days menu offers.
    static let choices = [7, 14, 30, 60, 90]
    static let defaultDays = 30

    static func enabledKey(_ target: Target) -> String { "diskAutoClean.\(target.rawValue).enabled" }
    static func daysKey(_ target: Target) -> String { "diskAutoClean.\(target.rawValue).days" }
    private static func lastKey(_ target: Target) -> String { "diskAutoClean.\(target.rawValue).last" }

    /// The days to wait, or nil while the switch is off.
    static func days(_ target: Target, defaults: UserDefaults = .standard) -> Int? {
        guard defaults.bool(forKey: enabledKey(target)) else { return nil }
        let days = defaults.integer(forKey: daysKey(target))
        return choices.contains(days) ? days : defaultDays
    }

    /// Whether something last used at `lastUsed` has waited long enough. An unknown date never has.
    static func isDue(_ lastUsed: Date?, days: Int, now: Date) -> Bool {
        lastUsed.map { now.timeIntervalSince($0) >= TimeInterval(days) * 86_400 } ?? false
    }

    /// What the last run by itself cleared, to say so on the page.
    struct Record: Equatable, Sendable {
        let date: Date
        let count: Int
        let bytes: Int
    }

    static func record(_ record: Record, for target: Target, defaults: UserDefaults = .standard) {
        defaults.set([record.date.timeIntervalSince1970, Double(record.count), Double(record.bytes)], forKey: lastKey(target))
    }

    static func last(_ target: Target, defaults: UserDefaults = .standard) -> Record? {
        guard let values = defaults.array(forKey: lastKey(target)) as? [Double], values.count == 3 else { return nil }
        return Record(date: Date(timeIntervalSince1970: values[0]), count: Int(values[1]), bytes: Int(values[2]))
    }

    /// The first release had one switch, for merged worktrees after a week. Whoever turned it on keeps that.
    static func migrate(defaults: UserDefaults = .standard) {
        let old = "worktreesAutoRemove"
        guard defaults.object(forKey: old) != nil else { return }
        if defaults.bool(forKey: old), defaults.object(forKey: enabledKey(.worktrees)) == nil {
            defaults.set(true, forKey: enabledKey(.worktrees))
            defaults.set(7, forKey: daysKey(.worktrees))
        }
        defaults.removeObject(forKey: old)
    }
}
