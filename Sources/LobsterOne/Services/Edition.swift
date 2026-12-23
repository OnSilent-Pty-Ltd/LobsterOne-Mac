import Combine
import Foundation

/// A focused download of the app, about one feature. Every edition is the same signed app under
/// another name: "LobsterOne Screensaver.app" is the screensaver's. The name is all that differs,
/// and it survives updates, because Sparkle installs over the app where it stands.
enum Edition: String, CaseIterable {
    case screensaver

    /// The feature it is about, the only one open until someone signs in.
    var feature: ShellFeature {
        switch self {
        case .screensaver: .screensaver
        }
    }

    /// Its screen in the setup guide.
    var setupStep: SetupGuide.Step {
        switch self {
        case .screensaver: .screensaver
        }
    }

    /// The edition an app's file name asks for; nil for LobsterOne itself. Finder's own additions
    /// ("LobsterOne Screensaver 2.app", "… copy.app") keep it.
    init?(appName: String) {
        var words = appName.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        if words.last == "app" { words.removeLast() }
        guard words.first == "lobsterone", let match = Self.allCases.first(where: { words.dropFirst().contains($0.rawValue) })
        else { return nil }
        self = match
    }
}

/// What of the app is open. All of it, except in a focused edition nobody has signed in to: then
/// only that edition's feature, and nothing else runs. Once everything is open it stays open.
@MainActor
final class Toolbox: ObservableObject {
    static let shared = Toolbox()

    nonisolated static let unlockedKey = "toolboxUnlocked"
    nonisolated static let focusKey = "editionFocus"
    nonisolated static let originKey = "editionOrigin"
    nonisolated static let metKey = "editionsMet"

    /// The editions this Mac is held to; empty when everything is open.
    @Published private(set) var focus: [Edition]
    /// The edition opened for the first time at this launch, whose feature should be shown.
    private(set) var arrived: Edition?
    private let defaults: UserDefaults

    /// Everything is open until `launch` says otherwise.
    init(focus: [Edition] = [], defaults: UserDefaults = .standard) {
        self.focus = focus
        self.defaults = defaults
    }

    var isOpen: Bool { focus.isEmpty }

    /// Settings is always there; the rest only when it is open.
    func offers(_ feature: ShellFeature) -> Bool {
        isOpen || feature == .settings || focus.contains { $0.feature == feature }
    }

    /// Works out what is open, once, before anything starts. LobsterOne under its own name opens
    /// everything, as does an account or a Mac already set up with the full app. A second edition
    /// adds its feature to the first's.
    func launch(appName: String, signedIn: Bool) {
        // Asked first: on a Mac with an edition on it, setup has been seen too.
        let held = (defaults.stringArray(forKey: Self.focusKey) ?? []).compactMap(Edition.init(rawValue:))
        let setUpBefore = held.isEmpty && !SetupGuide.isNewMac(defaults)
        guard let edition = Edition(appName: appName) else { return unlock() }

        var met = defaults.stringArray(forKey: Self.metKey) ?? []
        if !met.contains(edition.rawValue) {
            met.append(edition.rawValue)
            defaults.set(met, forKey: Self.metKey)
            arrived = edition
        }
        if signedIn || setUpBefore || defaults.bool(forKey: Self.unlockedKey) { return unlock() }

        focus = held.contains(edition) ? held : held + [edition]
        defaults.set(focus.map(\.rawValue), forKey: Self.focusKey)
        if defaults.string(forKey: Self.originKey) == nil { defaults.set(edition.rawValue, forKey: Self.originKey) }
    }

    #if DEBUG
    /// Holds the app to an edition without saving anything, for offscreen renders in tests.
    func hold(to focus: [Edition]) { self.focus = focus }
    #endif

    /// Opens everything, for good. Signing in does this.
    func unlock() {
        if !defaults.bool(forKey: Self.unlockedKey) { defaults.set(true, forKey: Self.unlockedKey) }
        if defaults.object(forKey: Self.focusKey) != nil { defaults.removeObject(forKey: Self.focusKey) }
        if !focus.isEmpty { focus = [] }
    }
}

/// Tells the API which edition brought this Mac, sent with each status poll, so it is known which
/// one leads to accounts. Nothing is sent for a Mac that began with LobsterOne itself.
enum EditionReport {
    static let headerName = "X-LobsterOne-Edition"

    static func headerValue(_ defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: Toolbox.originKey).flatMap(Edition.init(rawValue:))?.rawValue
    }
}
