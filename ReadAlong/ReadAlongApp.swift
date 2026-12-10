import SwiftUI
import SwiftData

@main
struct ReadAlongApp: App {
    var body: some Scene {
        WindowGroup {
            ScriptListView()
                .preferredColorScheme(.dark)
        }
        // Saves scripts on the phone. If you add the iCloud (CloudKit) capability
        // in Xcode, SwiftData syncs them to iCloud automatically. See README.
        .modelContainer(for: [Script.self, PromptSession.self])
    }
}
