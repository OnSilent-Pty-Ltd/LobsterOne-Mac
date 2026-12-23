import Foundation
import Testing
@testable import LobsterOne

private func scratch() -> UserDefaults { UserDefaults(suiteName: "EditionTests-\(UUID().uuidString)")! }
private let full = "LobsterOne.app", saver = "LobsterOne Screensaver.app"

@Test(arguments: [
    ("LobsterOne.app", nil), ("LobsterOne 2.app", nil), ("LobsterOne copy.app", nil), ("Screensaver.app", nil),
    ("LobsterOneScreensaver.app", nil), ("xctest", nil), ("", nil),
    ("LobsterOne Screensaver.app", Edition.screensaver), ("LobsterOne-Screensaver.app", .screensaver),
    ("lobsterone screensaver 2.app", .screensaver), ("LobsterOne Screensaver copy.app", .screensaver),
] as [(String, Edition?)])
func editionIsReadFromTheAppsName(name: String, edition: Edition?) {
    #expect(Edition(appName: name) == edition)
}

@MainActor @Test func aFocusedEditionOnANewMacOpensOnlyItsFeature() {
    let defaults = scratch()
    let toolbox = Toolbox(defaults: defaults)
    toolbox.launch(appName: saver, signedIn: false)
    #expect(toolbox.focus == [.screensaver])
    #expect(toolbox.arrived == .screensaver)
    #expect(toolbox.offers(.screensaver) && toolbox.offers(.settings))
    for feature in ShellFeature.allCases where feature != .screensaver && feature != .settings { #expect(!toolbox.offers(feature)) }
    #expect(EditionReport.headerValue(defaults) == "screensaver")
}

@MainActor @Test func aFocusedEditionStaysFocusedAfterItsSetupAndAChangedSetting() {
    let defaults = scratch()
    Toolbox(defaults: defaults).launch(appName: saver, signedIn: false)
    SetupGuide.markSeen(defaults)
    defaults.set("matrix", forKey: "screensaverStyle")
    let next = Toolbox(defaults: defaults)
    next.launch(appName: saver, signedIn: false)
    #expect(next.focus == [.screensaver])
    #expect(next.arrived == nil)
}

@MainActor @Test func signingInOpensEverythingForGood() {
    let defaults = scratch()
    let toolbox = Toolbox(defaults: defaults)
    toolbox.launch(appName: saver, signedIn: false)
    toolbox.unlock()
    #expect(toolbox.isOpen)
    // Signed out again, next launch: still open, and still known to have come from the screensaver.
    let next = Toolbox(defaults: defaults)
    next.launch(appName: saver, signedIn: false)
    #expect(next.isOpen)
    #expect(EditionReport.headerValue(defaults) == "screensaver")
}

@MainActor @Test func lobsterOneItselfIsAlwaysOpenAndReportsNoEdition() {
    let defaults = scratch()
    let toolbox = Toolbox(defaults: defaults)
    toolbox.launch(appName: full, signedIn: false)
    #expect(toolbox.isOpen && toolbox.arrived == nil)
    #expect(EditionReport.headerValue(defaults) == nil)
    // A focused edition added later takes nothing away.
    let later = Toolbox(defaults: defaults)
    later.launch(appName: saver, signedIn: false)
    #expect(later.isOpen && later.arrived == .screensaver)
    #expect(EditionReport.headerValue(defaults) == nil)
}

@MainActor @Test func aMacSetUpBeforeEditionsExistedLosesNothing() {
    for setUp in [{ (d: UserDefaults) in SetupGuide.markSeen(d) }, { $0.set(true, forKey: DictationController.enabledKey) }] {
        let defaults = scratch()
        setUp(defaults)
        let toolbox = Toolbox(defaults: defaults)
        toolbox.launch(appName: saver, signedIn: false)
        #expect(toolbox.isOpen)
    }
    let signedIn = Toolbox(defaults: scratch())
    signedIn.launch(appName: saver, signedIn: true)
    #expect(signedIn.isOpen)
}

@MainActor @Test func theFullAppOverAFocusedEditionOpensEverything() {
    let defaults = scratch()
    Toolbox(defaults: defaults).launch(appName: saver, signedIn: false)
    let toolbox = Toolbox(defaults: defaults)
    toolbox.launch(appName: full, signedIn: false)
    #expect(toolbox.isOpen)
}

@MainActor @Test func onlyInstalledCopiesAreOfferedForRemoval() {
    func urls(_ paths: String...) -> [URL] { paths.map { URL(fileURLWithPath: $0) } }
    let copies = urls("/Applications/LobsterOne.app", "/Applications/LobsterOne Screensaver.app", "/Users/me/Applications/LobsterOne.app",
                      "/Volumes/LobsterOne/LobsterOne.app", "/Users/me/Downloads/LobsterOne.app", "/Users/me/ApplicationsOld/LobsterOne.app")
    let this = URL(fileURLWithPath: "/Applications/LobsterOne Screensaver.app")
    #expect(OtherCopies.removable(copies, this: this, kept: [], home: "/Users/me")
            == urls("/Applications/LobsterOne.app", "/Users/me/Applications/LobsterOne.app"))
    #expect(OtherCopies.removable(copies, this: this, kept: ["/Applications/LobsterOne.app"], home: "/Users/me")
            == urls("/Users/me/Applications/LobsterOne.app"))
    // Opened from the disk image: the installed copy must stay.
    #expect(OtherCopies.removable(copies, this: URL(fileURLWithPath: "/Volumes/LobsterOne Screensaver/LobsterOne Screensaver.app"),
                                  kept: [], home: "/Users/me").isEmpty)
}
