# ECHO

ECHO is a macOS productivity tracking application built with SwiftUI that monitors your activity, tracks time spent across projects, and provides intelligent insights through OCR and local LLM analysis.

## Features

- **Activity Dashboard** — Real-time view of your daily productivity stats
- **Timeline View** — Detailed timeline of your work sessions with app-level detail
- **Screen Capture & OCR** — Automatic screenshots with Apple Vision text extraction
- **Smart Compilation** — Deduplicates, filters transient events, and merges similar content
- **Project Detection** — Automatically classifies work into coding, academic, and research projects
- **Ask ECHO** — Chat with an on-device LLM about your activity history
- **Profile & Stats** — Weekly breakdown, top apps, active streak tracking

## Getting Started

1. Open `ECHO-macOS-App.xcodeproj` in Xcode
2. Build and run (⌘R)
3. Grant permissions when prompted (see below)

## Requirements

- macOS 26.2+ (Tahoe)
- Xcode 26.0+
- Apple Silicon Mac (M1/M2/M3/M4 or newer) with Apple Intelligence enabled

## Permissions

The app needs one macOS permission:

- **Screen Recording** — System Settings → Privacy & Security → Screen Recording → Enable ECHO

## Privacy

- Everything stays on your Mac: OCR runs through Apple Vision and summaries through Apple's on-device Foundation Models.
- ECHO never captures its own window, or any app on the **Excluded Apps** list in Settings (password managers and System Settings are excluded by default).
- Captures are skipped while you're idle (5+ minutes without input) or the screen is locked.
- Events, including their screen text, are deleted after the retention period chosen in Settings (30 days by default).
- **Delete All Data** removes events, projects, pending captures and the Ask ECHO chat history.

> **Tip:** If permissions reset after rebuilding, disable App Sandbox in Xcode (Target → Signing & Capabilities → remove App Sandbox), then clean build (⌘⇧K).

## Project Structure

```
ECHO-macOS-App/
├── ECHO_macOS_AppApp.swift      # App entry (single window)
├── ContentView.swift            # Root navigation
├── Models/
│   ├── Event.swift              # Core event data model (SwiftData)
│   ├── Project.swift            # Project data model
│   └── OCRModels.swift          # OCR text recognition models
├── Services/
│   ├── ActivityManager.swift    # Main orchestrator — capture, compile, stats
│   ├── ActivityStats.swift      # Shared active-time / streak / weekly math
│   ├── CaptureCompiler.swift    # Capture dedupe + similar-window merging
│   ├── NativeLLMService.swift   # On-device LLM (Apple Foundation Models) & chat
│   ├── OCREngine.swift          # Apple Vision OCR
│   ├── PrivacySettings.swift    # Excluded apps, retention, chat history storage
│   ├── ProjectDetectionService.swift  # Project classification (rules + model)
│   └── WindowManager.swift      # Screen capture & window z-order mapping
├── Views/
│   ├── SidebarView.swift        # Sidebar + theme colors
│   ├── DashboardView.swift      # Activity dashboard
│   ├── TimelineView.swift       # Event timeline
│   ├── AskView.swift            # LLM chat interface
│   ├── ProjectsView.swift       # Project list
│   ├── ProjectDetailView.swift  # Individual project detail
│   ├── ProfileView.swift        # User profile + weekly stats
│   ├── SettingsView.swift       # App settings
│   └── EditProfileSheet.swift   # Profile edit modal
└── Assets.xcassets/             # App icons and images
```

## Tests

Run the unit tests with ⌘U. They cover the time-tracking math, capture deduplication and the rule-based project detection.

## License

MIT License
