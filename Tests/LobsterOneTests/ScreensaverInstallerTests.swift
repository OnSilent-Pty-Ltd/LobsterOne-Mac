import AppKit
import Testing
@testable import LobsterOne

@Test func installedSaverIsOnlyReplacedByANewerBuild() {
    #expect(ScreensaverInstaller.isNewer("142", than: "131"))
    #expect(ScreensaverInstaller.isNewer("131.10", than: "131.9"))
    #expect(ScreensaverInstaller.isNewer("131", than: nil))
    #expect(!ScreensaverInstaller.isNewer("131", than: "131"))
    #expect(!ScreensaverInstaller.isNewer("131.8", than: "131.9"))
}

@MainActor
@Test func everyScreensaverStillLoads() throws {
    for style in ScreensaverStyle.allCases {
        for snowing in [false, true] {
            let hero = try #require(ScreensaverStill.image(style, snowing: snowing), "\(style) snowing: \(snowing)")
            #expect(hero.size == NSSize(width: 1200, height: 750))
        }
        #expect(ScreensaverInstaller.previewImage(style)?.size == NSSize(width: 320, height: 180))
    }
}
