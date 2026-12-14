import SwiftUI
import SwiftData
import AppKit

/// Keeps ECHO (and tracking) running from the menu bar after the main window is closed.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

/// The selected sidebar section, shared by the window and the Go menu shortcuts.
@Observable
final class AppNavigation {
    var selection: NavigationItem? = .dashboard
}

@main
struct ECHO_macOS_AppApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    /// One capture pipeline for the whole app, no matter how the window is opened or reopened
    @State private var activityManager = ActivityManager()
    @State private var navigation = AppNavigation()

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
            ContentView(activityManager: activityManager, navigation: navigation)
                .frame(minWidth: 900, minHeight: 640)
        }
        .defaultSize(width: 1100, height: 760)
        .modelContainer(sharedModelContainer)
        .commands {
            CommandMenu("Go") {
                GoMenuItems(navigation: navigation)
            }
        }

        MenuBarExtra {
            MenuBarContent(activityManager: activityManager)
        } label: {
            Image(systemName: activityManager.isAutoCapturing ? "record.circle.fill" : "pause.circle")
                .accessibilityLabel(activityManager.isAutoCapturing ? "ECHO tracking" : "ECHO paused")
        }
    }
}

/// ⌘1–⌘6 switch sidebar sections, reopening the window if it was closed.
private struct GoMenuItems: View {
    let navigation: AppNavigation
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ForEach(Array(NavigationItem.allCases.enumerated()), id: \.element) { index, item in
            Button(item.rawValue) {
                navigation.selection = item
                openWindow(id: "main")
            }
            .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
        }
    }
}

/// The menu shown from ECHO's menu bar icon.
private struct MenuBarContent: View {
    let activityManager: ActivityManager
    @Environment(\.openWindow) private var openWindow

    private var statusLine: String {
        guard activityManager.isAutoCapturing else { return "Paused" }
        if let last = activityManager.lastCaptureAt,
           Date().timeIntervalSince(last) < DisplayFormat.idleAfter {
            return "Tracking · last capture \(DisplayFormat.elapsed(since: last)) ago"
        }
        return "Tracking · idle, waiting for activity"
    }

    var body: some View {
        Text(statusLine)
        Text("Today: \(ActivityStats.formatHours(activityManager.stats.hours)) active")

        Divider()

        Button(activityManager.isAutoCapturing ? "Pause Tracking" : "Resume Tracking") {
            if activityManager.isAutoCapturing {
                activityManager.stopTracking()
            } else {
                activityManager.startTracking()
            }
        }
        .keyboardShortcut("p")

        Button("Open ECHO") {
            openWindow(id: "main")
            NSApp.activate()
        }
        .keyboardShortcut("o")

        Divider()

        Button("Quit ECHO") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
