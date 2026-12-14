import SwiftUI
import SwiftData

@main
struct ECHO_macOS_AppApp: App {
    /// One capture pipeline for the whole app, no matter how the window is opened or reopened
    @State private var activityManager = ActivityManager()

    var sharedModelContainer: ModelContainer = {
        let schema = Schema([
            Event.self,
            Project.self,
        ])
        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)

        do {
            return try ModelContainer(for: schema, configurations: [modelConfiguration])
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()

    var body: some Scene {
        // `Window` (not `WindowGroup`) so there's only ever one ECHO window
        Window("ECHO", id: "main") {
            ContentView(activityManager: activityManager)
        }
        .modelContainer(sharedModelContainer)
    }
}
