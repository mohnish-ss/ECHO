import Foundation
import FoundationModels

/// On-device LLM access through Apple Foundation Models.
///
/// The on-device model has a small context window (about 4K tokens for prompt + reply),
/// so every request uses a fresh `LanguageModelSession` and prompts are kept within a
/// character budget. Reusing one session would grow its transcript with every call
/// until requests start failing.
@MainActor
final class NativeLLMService {

    /// A previous question and answer, passed back so follow-up questions have context.
    struct ChatTurn {
        let question: String
        let answer: String
    }

    /// Rough character budget for activity data in an Ask prompt (~1.5K tokens).
    static let contextCharBudget = 6000

    // MARK: - Availability

    /// Prewarms the model so the first response is fast.
    func preloadModel() async {
        makeChatSession().prewarm()
    }

    /// Whether Apple Intelligence is available on this device.
    func checkConnection() async -> Bool {
        if case .available = SystemLanguageModel.default.availability {
            return true
        }
        return false
    }

    // MARK: - Chat / Query

    private func makeChatSession() -> LanguageModelSession {
        LanguageModelSession(instructions: Instructions { Self.systemPrompt })
    }

    /// Fast-path check for simple greetings and general chitchat
    private func isSimpleGreetingOrChitchat(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let greetings = ["hello", "hi", "hey", "greetings", "good morning", "good afternoon", "good evening", "howdy", "sup", "yo", "hi there", "hello echo", "hi echo"]
        if greetings.contains(q) { return true }

        let chitchat = ["who are you", "what are you", "what can you do", "help", "how do you work", "thanks", "thank you", "bye", "cool", "awesome", "ok", "okay"]
        if chitchat.contains(q) { return true }

        let words = q.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        if words.count <= 2 {
            let activityKeywords = ["today", "yesterday", "work", "worked", "app", "time", "project", "code", "file", "hours", "minutes", "summary", "activity", "browse", "view", "do", "did", "spend", "timeline"]
            let containsActivityKeyword = words.contains { word in
                activityKeywords.contains { word.contains($0) }
            }
            if !containsActivityKeyword {
                return true
            }
        }

        return false
    }

    /// Answer a natural-language question about the given events.
    func queryEvents(_ question: String, events: [Event], history: [ChatTurn] = []) async throws -> String {
        if isSimpleGreetingOrChitchat(question) {
            let session = LanguageModelSession(
                instructions: Instructions {
                    "You are ECHO, a helpful and friendly on-device productivity AI assistant for macOS. Answer the user's greeting or general question concisely in 1-2 sentences. Let them know you're ready to help analyze their work sessions, daily activity, and projects."
                }
            )
            return try await session.respond(to: question).content
        }

        do {
            let prompt = buildQueryPrompt(question, events: events, history: history, budget: Self.contextCharBudget)
            return try await makeChatSession().respond(to: prompt).content
        } catch let error as LanguageModelSession.GenerationError {
            // Retry once with much less activity data if the prompt was still too large
            guard case .exceededContextWindowSize = error else { throw error }
            let prompt = buildQueryPrompt(question, events: events, history: [], budget: Self.contextCharBudget / 3)
            return try await makeChatSession().respond(to: prompt).content
        }
    }

    private func buildQueryPrompt(_ question: String, events: [Event], history: [ChatTurn], budget: Int) -> String {
        var prompt = """
        [ACTIVITY_DATA]
        \(formatEventsAsContext(events, question: question, budget: budget))
        [/ACTIVITY_DATA]

        """

        if !history.isEmpty {
            prompt += "[EARLIER_CONVERSATION]\n"
            for turn in history {
                prompt += "User: \(turn.question.prefix(200))\nECHO: \(turn.answer.prefix(300))\n"
            }
            prompt += "[/EARLIER_CONVERSATION]\n\n"
        }

        prompt += """
        [QUESTION]
        \(question)
        [/QUESTION]

        Reply using the required format.
        """
        return prompt
    }

    // MARK: - Batch Summarization

    /// Generable struct for structured batch summary output
    @Generable
    struct ActivitySummaries {
        @Guide(description: "Array of concise 4-12 word activity labels, one per input activity, in the same order")
        var summaries: [String]
    }

    /// Most activities summarized in one model call
    private static let summaryChunkSize = 6
    /// Character budget for OCR text across one summary call
    private static let summaryOCRBudget = 4000

    /// Summarize captured window activities. Never throws: falls back to window titles.
    func batchSummarizeActivities(_ activities: [(appName: String, windowTitle: String, ocrText: String)]) async -> [String] {
        guard !activities.isEmpty else { return [] }

        var results: [String] = []
        var start = 0
        while start < activities.count {
            let chunk = Array(activities[start..<min(start + Self.summaryChunkSize, activities.count)])
            results += await summarizeChunk(chunk)
            start += Self.summaryChunkSize
        }
        return results
    }

    private func summarizeChunk(_ activities: [(appName: String, windowTitle: String, ocrText: String)]) async -> [String] {
        let fallbackSummaries = activities.map {
            Self.fallbackSummary(appName: $0.appName, windowTitle: $0.windowTitle, ocrText: $0.ocrText)
        }

        let perItemOCR = max(150, Self.summaryOCRBudget / activities.count)
        let activityList = activities.enumerated().map { index, activity in
            """
            \(index + 1).
            App: \(activity.appName)
            Window: \(activity.windowTitle.isEmpty ? "Unknown" : activity.windowTitle)
            OCR: \(activity.ocrText.prefix(perItemOCR).replacingOccurrences(of: "\n", with: " "))
            """
        }.joined(separator: "\n\n")

        let prompt = """
        Convert each OCR-backed screen capture into a concise productivity activity label.
        Each summary should be 4-12 words.
        Use the OCR text as the main evidence. Prefer concrete files, pages, code symbols, documents, assignments, tickets, or project names visible in OCR.
        Do not summarize as a generic app action when OCR reveals the real task.
        If OCR is empty or unreadable, use the window title and app as the fallback.
        Do not invent work that is not visible in the OCR, window title, or app.
        Return exactly \(activities.count) summaries in the same order.

        Activities:
        \(activityList)
        """

        do {
            let response = try await LanguageModelSession().respond(to: prompt, generating: ActivitySummaries.self)
            let summaries = response.content.summaries
            if summaries.count != activities.count {
                print("⚠️ AFM batch summary returned \(summaries.count) summaries for \(activities.count) activities; aligning by position")
            }
            return Self.alignSummaries(summaries, fallbacks: fallbackSummaries)
        } catch {
            print("⚠️ AFM batch summary failed: \(error)")
        }
        return fallbackSummaries
    }

    // MARK: - Project Classification

    /// Generable struct for structured project classification output
    @Generable
    struct ProjectClassification {
        @Guide(description: "Whether this activity is part of a sustained project")
        var isProject: Bool

        @Guide(description: "The project name, 1-3 words")
        var name: String

        @Guide(description: "One of: Coding, Communication, Entertainment, Browsing, Design, Writing, Research, Other")
        var category: String
    }

    /// Classify an activity into a project and category. Returns ("General", "Other") when it isn't a project.
    func classifyProject(event: Event, existingProjects: [String]) async throws -> (name: String, category: String) {
        let existingList = existingProjects.isEmpty ? "None yet" : existingProjects.prefix(30).joined(separator: ", ")

        let combinedContent = [event.text, event.readableOCRText ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        let safeContent = combinedContent.prefix(900).replacingOccurrences(of: "\n", with: " ")
        let prompt = """
        Classify this computer activity into a Project and Category.

        Activity:
        - App: \(event.source)
        - Window: \(event.windowName ?? "Unknown")
        - Content: \(safeContent)

        Existing Projects: \(existingList)

        A project is a sustained piece of work the user is actively building or studying.
        Examples: coding projects, course assignments, research, design work.
        NOT a project: general browsing, social media, entertainment, system utilities, communication apps.

        Categories: Coding, Communication, Entertainment, Browsing, Design, Writing, Research, Other

        If the activity matches an existing project, use that EXACT name.
        If it's a genuinely new project, create a concise 1-3 word name.
        If it's NOT a project, set isProject to false.
        """

        let response = try await LanguageModelSession().respond(to: prompt, generating: ProjectClassification.self)
        let result = response.content
        let name = result.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.isProject, !name.isEmpty else {
            return ("General", "Other")
        }
        return (name, result.category)
    }

    // MARK: - Helpers

    /// Pairs model summaries with activities by position. Extra summaries are dropped;
    /// missing or blank ones fall back to that activity's window title.
    static func alignSummaries(_ summaries: [String], fallbacks: [String]) -> [String] {
        fallbacks.indices.map { index in
            guard index < summaries.count else { return fallbacks[index] }
            let cleaned = cleanSummary(summaries[index])
            return cleaned.isEmpty ? fallbacks[index] : cleaned
        }
    }

    private static func cleanSummary(_ summary: String) -> String {
        summary
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }

    private static func fallbackSummary(appName: String, windowTitle: String, ocrText: String) -> String {
        let title = windowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty {
            return title
        }

        let text = ocrText
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            return String(text.prefix(120))
        }

        return appName
    }

    // MARK: - Context Formatting

    private static let systemPrompt = """
    You are ECHO, an on-device productivity analyst.
    Use ONLY facts present in ACTIVITY_DATA.

    Prioritize evidence in this order:
    1) OCR evidence lines
    2) event summaries and window titles
    3) app names, project labels, timestamps, and day totals

    Rules:
    - Never invent facts, times, projects, or outcomes.
    - If evidence is missing, say exactly what is missing.
    - Prefer concrete observations over generic advice.
    - For duration/count questions, use only values visible in ACTIVITY_DATA.
    - Keep default answers concise unless the user asks for detail.

    Required output format:
    Answer: <direct answer in 1-3 sentences>
    Evidence:
    - <time/app/project/window/ocr-backed fact>
    - <time/app/project/window/ocr-backed fact>

    If uncertain, add:
    Limitations: <what data is missing or ambiguous>
    """

    /// Builds the activity data block: a compact per-day overview for every day in scope,
    /// then individual events newest first until `budget` characters are used.
    private func formatEventsAsContext(_ events: [Event], question: String, budget: Int) -> String {
        guard !events.isEmpty else {
            return "[DATA]\nNo events recorded yet.\n[/DATA]"
        }

        let q = question.lowercased()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())

        // Questions about the past get the whole range; everything else is scoped to today
        let historicalKeywords = ["yesterday", "week", "past", "history", "days", "last", "month", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
        let isHistoricalQuery = historicalKeywords.contains { q.contains($0) }
        let scoped = isHistoricalQuery ? events : events.filter { calendar.startOfDay(for: $0.timestamp) == today }
        let targetEvents = scoped.isEmpty ? events : scoped

        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .medium
        dateFormatter.timeStyle = .none
        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = isHistoricalQuery ? "EEE h:mm a" : "h:mm a"

        var context = "[DATA]\n"
        context += "Today's date: \(dateFormatter.string(from: Date()))\n"
        context += "Total events in scope: \(targetEvents.count)\n\n"

        // Per-day overview: always complete, so totals are right even when the log is truncated
        context += "Daily overview:\n"
        let byDay = Dictionary(grouping: targetEvents) { calendar.startOfDay(for: $0.timestamp) }
        for day in byDay.keys.sorted() {
            guard let dayEvents = byDay[day] else { continue }
            let active = ActivityStats.activeHours(dayEvents.map(\.timestamp), calendar: calendar)
            let topApps = ActivityStats.hoursByApp(dayEvents.map { (timestamp: $0.timestamp, app: $0.source) }, calendar: calendar)
                .sorted { $0.value > $1.value }
                .prefix(3)
                .map { "\($0.key) \(ActivityStats.formatHours($0.value))" }
                .joined(separator: ", ")
            let projects = Set(dayEvents.compactMap(\.projectName)).sorted().prefix(5).joined(separator: ", ")

            context += "- \(dateFormatter.string(from: day)): active \(ActivityStats.formatHours(active)), \(dayEvents.count) events"
            if !topApps.isEmpty { context += "; top apps: \(topApps)" }
            if !projects.isEmpty { context += "; projects: \(projects)" }
            context += "\n"
        }

        // Event log, newest first, until the budget runs out
        context += "\nEvent log (newest first):\n"
        let newestFirst = targetEvents.sorted { $0.timestamp > $1.timestamp }
        var included = 0
        for event in newestFirst {
            var line = "  [\(timeFormatter.string(from: event.timestamp))] \(event.source)"
            if let window = event.windowName, !window.isEmpty { line += " | \(window.prefix(60))" }
            if let project = event.projectName, !project.isEmpty { line += " | proj:\(project)" }
            let summary = event.text.prefix(100).replacingOccurrences(of: "\n", with: " ")
            line += " | summary: \(summary)\n"
            if let ocr = event.readableOCRText?.prefix(120).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces),
               !ocr.isEmpty, ocr != summary {
                line += "    OCR: \(ocr)\n"
            }

            if context.count + line.count > budget { break }
            context += line
            included += 1
        }
        if included < newestFirst.count {
            context += "  ... \(newestFirst.count - included) older events omitted (see daily overview)\n"
        }

        context += "[/DATA]"
        return context
    }
}
