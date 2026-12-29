import Foundation
import AVFoundation
import Testing
@testable import LobsterOne

/// On GitHub's runners macOS sometimes never answers when asked for its devices. The tests that ask then
/// hold their threads for good, and with three of them the whole run hangs.
private let hasDevices: ConditionTrait = .enabled(if: ProcessInfo.processInfo.environment["CI"] == nil, "Asks macOS for its microphones")

@Test(hasDevices) func unknownMicrophoneFallsBackToTheDefault() {
    let device = DictationMicrophones.captureDevice(forUID: "com.lobsterone.tests.no-such-microphone")
    #expect(device?.uniqueID == AVCaptureDevice.default(for: .audio)?.uniqueID)
}

@Test(hasDevices) func connectedMicrophonesResolveToThemselves() {
    // Whatever is plugged in on the machine running the tests; none at all is fine too.
    for microphone in DictationMicrophones.available() {
        #expect(!microphone.name.isEmpty)
        #expect(DictationMicrophones.captureDevice(forUID: microphone.uid)?.uniqueID == microphone.uid)
    }
}
