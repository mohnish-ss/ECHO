import Foundation

/// Detects which project an event belongs to: fast rules first, then the on-device model.
@MainActor
final class ProjectDetectionService {
    private let llmService: NativeLLMService

    init(llmService: NativeLLMService) {
        self.llmService = llmService
    }

    /// Detect project from event using hybrid approach
    func detectProject(from event: Event, existingProjects: [String]) async -> (name: String, category: String) {
        if let result = ProjectRules.detect(
            appName: event.source,
            windowTitle: event.windowName ?? "",
            text: [event.text, event.readableOCRText ?? ""].joined(separator: "\n"),
            existingProjects: existingProjects
        ) {
            return result
        }

        do {
            return try await llmService.classifyProject(event: event, existingProjects: existingProjects)
        } catch {
            print("⚠️ LLM classification failed: \(error)")
            return ("General", "Other")
        }
    }
}

/// Rule-based project detection. Pure functions, so they can be unit tested.
///
/// Matching is case-insensitive, but names are extracted from the original text so
/// detected projects keep their real capitalization (e.g. "MyApp", not "myapp").
nonisolated enum ProjectRules {
    /// Apps that should never create projects
    static let sourceBlacklist: Set<String> = [
        "finder", "system settings", "system preferences", "systemuiserver",
        "control center", "notification center", "dock", "loginwindow",
        "screencaptureui", "screenshotui", "screenshot",
        "activity monitor", "disk utility", "keychain access",
        "font book", "preview", "textedit", "calculator",
        "app store", "software update", "about this mac"
    ]

    /// Path components that are NOT project names
    static let pathBlacklist: Set<String> = [
        "users", "library", "applications", "system", "documents",
        "desktop", "downloads", "developer", "volumes", "private",
        "usr", "bin", "var", "tmp", "etc", "opt", "home",
        "node_modules", "build", "dist", "vendor", ".git",
        "packages", "pods", "carthage", "deriveddata",
        "xcode", "contents", "resources", "frameworks",
        "src", "lib", "app", "sources", "projects"
    ]

    static let systemNames: Set<String> = [
        "macos", "darwin", "apple", "appkit", "uikit", "swiftui",
        "general", "unknown", "untitled", "new project", "configuration"
    ]

    /// Returns a project and category, ("General", "Other") for apps that never hold
    /// projects, or nil when the rules can't decide (the caller then asks the model).
    static func detect(appName: String, windowTitle: String, text: String, existingProjects: [String]) -> (name: String, category: String)? {
        let app = appName.lowercased()
        let lowerText = text.lowercased()
        let lowerWindow = windowTitle.lowercased()

        if sourceBlacklist.contains(where: { app.contains($0) }) {
            return ("General", "Other")
        }

        // Existing projects first
        for projectName in existingProjects {
            let lowerProject = projectName.lowercased()
            guard !lowerProject.isEmpty else { continue }

            if lowerText.contains("/\(lowerProject)/") || lowerText.contains("/\(lowerProject)-") {
                return (projectName, "Coding")
            }
            if lowerWindow.contains(lowerProject) {
                return (projectName, categoryForApp(app))
            }
        }

        // New projects from common patterns (using original-case text)
        if app.contains("xcode"),
           let name = extractXcodeProject(from: windowTitle), isValidProjectName(name) {
            return (name, "Coding")
        }

        if app.contains("code") || app.contains("cursor"),
           let name = extractCodeProject(from: text), isValidProjectName(name) {
            return (name, "Coding")
        }

        if let name = extractFromPath(text), isValidProjectName(name) {
            return (name, "Coding")
        }

        return nil
    }

    static func categoryForApp(_ appName: String) -> String {
        let app = appName.lowercased()
        func matches(_ keywords: [String]) -> Bool { keywords.contains { app.contains($0) } }

        if matches(["xcode", "code", "cursor", "terminal", "iterm", "warp", "android studio", "intellij"]) {
            return "Coding"
        }
        if matches(["figma", "sketch", "photoshop", "illustrator"]) {
            return "Design"
        }
        if matches(["notes", "notion", "obsidian", "pages", "microsoft word"]) {
            return "Writing"
        }
        if matches(["safari", "chrome", "firefox", "arc"]) {
            return "Research"
        }
        return "Other"
    }

    /// "MyProject — Edited" -> "MyProject"
    static func extractXcodeProject(from windowTitle: String) -> String? {
        let name = windowTitle.components(separatedBy: " — ").first?.trimmingCharacters(in: .whitespaces)
        return name?.isEmpty == false ? name : nil
    }

    /// Project folder from paths like ".../MyApp/src/..." or ".../Projects/MyApp/..."
    static func extractCodeProject(from text: String) -> String? {
        let patterns = [
            #"/([^/\s]+)/src/"#,
            #"/([^/\s]+)/lib/"#,
            #"/([^/\s]+)/app/"#,
            #"/projects/([^/\s]+)/"#,
            #"/documents/([^/\s]+)/"#
        ]

        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else { continue }
            let name = String(text[range])
            if !pathBlacklist.contains(name.lowercased()) {
                return name
            }
        }
        return nil
    }

    /// First capitalized, space-free path component that looks like a project folder
    static func extractFromPath(_ text: String) -> String? {
        // Only look at things that actually look like paths
        let tokens = text.components(separatedBy: .whitespacesAndNewlines).filter { $0.contains("/") }
        for token in tokens {
            for component in token.components(separatedBy: "/") {
                if component.count > 2,
                   component.first?.isUppercase == true,
                   !component.contains("."),
                   isValidProjectName(component) {
                    return component
                }
            }
        }
        return nil
    }

    /// Validate that a detected name is actually a project and not a system folder
    static func isValidProjectName(_ name: String) -> Bool {
        let lower = name.lowercased()
        if pathBlacklist.contains(lower) { return false }
        if name.count < 3 { return false }
        // Short all-caps names are usually acronyms, not projects
        if name.count < 5 && name == name.uppercased() { return false }
        if systemNames.contains(lower) { return false }
        // OCR noise like "ECH(4naeOS-App": only letters, digits, space, - _ . and mostly letters
        let allowed = CharacterSet.letters.union(.decimalDigits).union(CharacterSet(charactersIn: " -_."))
        guard name.unicodeScalars.allSatisfy(allowed.contains) else { return false }
        let letters = name.unicodeScalars.filter(CharacterSet.letters.contains).count
        if Double(letters) < Double(name.unicodeScalars.count) * 0.7 { return false }
        return true
    }
}
