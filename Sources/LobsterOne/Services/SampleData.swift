import Foundation

/// Sample mode, for screenshots and the product reel: the app shows a made-up account and never
/// reads the person's own. Debug builds only; in a release build it is always off and the
/// figures behind it are not compiled in.
///
/// On with `LOBSTERONE_SAMPLE_DATA=1` in the environment or `-SampleData YES` as a launch
/// argument. Read once, at launch.
///
/// While it is on:
/// - The home folder is a fresh one under the temporary folder, filled with the sample crew, so
///   whatever reads or writes `~` (crew files, sound hooks, tool configs) never sees the real one.
/// - Every http and https request through `URLSession.shared` fails at once, and nothing that
///   signs in, polls, updates or uploads is started.
/// - The stores are filled from `SampleFixtures` and do not look again.
nonisolated enum SampleData {
    #if DEBUG
    /// The first look moves the home folder, so nothing built after it can see the real one.
    static let isOn: Bool = {
        let value = ProcessInfo.processInfo.environment["LOBSTERONE_SAMPLE_DATA"]?.lowercased()
        let arguments = ProcessInfo.processInfo.arguments
        let argument = arguments.firstIndex(of: "-SampleData").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1].lowercased() : nil }
        let on = [value, argument].contains { ["1", "yes", "true"].contains($0 ?? "") }
        if on { moveHome() }
        return on
    }()
    #else
    static let isOn = false
    #endif
}

#if DEBUG
extension SampleData {
    /// The stand-in home folder, made afresh at each launch.
    static let home = FileManager.default.temporaryDirectory.appendingPathComponent("LobsterOne-Sample/home", isDirectory: true)

    /// Settings the sample stores keep apart from the app's own, cleared at each launch.
    static let defaults: UserDefaults = {
        let name = "com.lobsterone.mac.sample"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }()

    /// The person's own home, for the one thing copied from it: the community library, which
    /// is public and the same for everyone.
    nonisolated(unsafe) private(set) static var realHome = ""

    /// Points the home folder at a fresh, empty one and shuts the network off. Stops the app
    /// rather than go on with the real home.
    private static func moveHome() {
        realHome = NSHomeDirectory()
        let fm = FileManager.default
        try? fm.removeItem(at: home)
        try? fm.createDirectory(at: home, withIntermediateDirectories: true)
        setenv("CFFIXED_USER_HOME", home.path, 1)
        // For the tools the app starts, which read HOME themselves.
        setenv("HOME", home.path, 1)
        guard NSHomeDirectory() == home.path, fm.homeDirectoryForCurrentUser.path == home.path else {
            fatalError("Sample mode: the home folder could not be moved, so the app stops rather than read the real one.")
        }
        URLProtocol.registerClass(SampleNetworkBlock.self)
    }

    /// Fills the sample home. Called at launch, before the stores first read it.
    @MainActor static func begin() {
        SampleFixtures.writeHome(realHome: realHome)
        DebugLog.shared.log("Sample mode: home is \(home.path); network off")
    }
}

/// Fails every web request in sample mode, and notes which, so a stray call shows in the log.
nonisolated final class SampleNetworkBlock: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        guard let scheme = request.url?.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let host = request.url?.host ?? "?"
        Task { @MainActor in DebugLog.shared.log("Sample mode: blocked a request to \(host)") }
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    override func stopLoading() {}
}
#endif
