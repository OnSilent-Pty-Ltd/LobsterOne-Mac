import AppIntents
import Foundation

/// Kudos from the desktop. The widget holds no credentials, so it leaves word for the app,
/// which sends them; the card says so at once.
struct GiveKudosIntent: AppIntent {
    static var title: LocalizedStringResource { "Give kudos" }
    static var isDiscoverable: Bool { false }

    @Parameter(title: "Post")
    var post: String

    init() {}

    init(post: String) {
        self.post = post
    }

    func perform() async throws -> some IntentResult {
        try WidgetStore.shared?.leaveKudos(for: post)
        DistributedNotificationCenter.default().postNotificationName(WidgetStore.knock, object: nil, deliverImmediately: true)
        return .result()
    }
}
