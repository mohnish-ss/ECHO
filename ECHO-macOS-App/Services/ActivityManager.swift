import Foundation
import SwiftData
import SwiftUI
import AppKit

// MARK: - Data Models

/// Statistics for a single day's activity
struct DailyStats {
    var hours: Double = 0
    /// Distinct projects detected today
    var projects: Int = 0
    /// Distinct apps used today
    var apps: Int = 0
    var events: Int = 0
}

// MARK: - Activity Manager

/// Owns the capture → OCR → compile → summarize pipeline and the stats shown in the UI.
///
/// - `events` holds today's events; `stats` summarizes them.
/// - `profileStats` summarizes the whole stored history (weekly hours, streak, top apps).
/// - Raw screen captures are kept in memory as `pendingCaptures` until they're compiled
///   into deduplicated `Event`s.
@MainActor
@Observable
final class ActivityManager {
    // MARK: - Public Properties

    /// Today's events, oldest first
    var events: [Event] = []

    /// Statistics for today
    var stats = DailyStats()

    /// Statistics across all stored history (Profile screen)
    var profileStats = ProfileStats()

    /// Whether automatic capture is currently active (persisted)
    var isAutoCapturing: Bool = UserDefaults.standard.bool(forKey: Keys.isAutoCapturing) {
        didSet { UserDefaults.standard.set(isAutoCapturing, forKey: Keys.isAutoCapturing) }
    }

    /// Capture interval in seconds, 5–60 (persisted)
    var captureInterval: TimeInterval = {
        let stored = UserDefaults.standard.double(forKey: Keys.captureInterval)
        return stored > 0 ? min(max(stored, 5), 60) : 5
    }() {
        didSet { UserDefaults.standard.set(captureInterval, forKey: Keys.captureInterval) }
    }

    /// Whether to automatically generate events from captures (persisted, default on)
    var autoGenerateEvents: Bool = UserDefaults.standard.object(forKey: Keys.autoGenerateEvents) as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoGenerateEvents, forKey: Keys.autoGenerateEvents) }
    }

    /// Captures waiting to be compiled into events
    private(set) var pendingCaptures: [PendingCapture] = []

    var pendingCount: Int { pendingCaptures.count }

    /// Whether compilation is in progress
    private(set) var isCompiling = false

    /// When the screen was last captured successfully (for the status shown in the sidebar and menu bar)
    private(set) var lastCaptureAt: Date?

    // MARK: - Private Properties

    private enum Keys {
        static let isAutoCapturing = "isAutoCapturing"
        static let captureInterval = "captureInterval"
        static let autoGenerateEvents = "autoGenerateEvents"
    }

    private var modelContext: ModelContext?
    private let ocrEngine = OCREngine()
    private let windowManager = WindowManager()
    private var captureTask: Task<Void, Never>?

    private let llmService = NativeLLMService()
    @ObservationIgnored private lazy var projectDetectionService = ProjectDetectionService(llmService: llmService)

    /// Window keys that already produced an event recently, with when they did
    private var recentEventKeys: [String: Date] = [:]
    private let deduplicationWindow: TimeInterval = 300 // 5 minutes

    // Auto-compilation thresholds
    private let autoCompileThreshold = 20
    private let autoCompileTimeInterval: TimeInterval = 120 // 2 minutes
    private var firstPendingTimestamp: Date?

    /// Captures are skipped after this long without keyboard/mouse input
    private let idleThreshold: TimeInterval = 5 * 60

    private var lastRetentionRun: Date?

    // MARK: - Initialization

    init() {}

    /// Configure the manager with a SwiftData context. Safe to call more than once.
    func configure(with context: ModelContext) {
        guard modelContext == nil else { return }
        modelContext = context

        applyRetentionPolicy()
        fetchTodayEvents()

        // Restore tracking state from the last run
        if isAutoCapturing {
            isAutoCapturing = false
            startTracking()
        }
    }

    // MARK: - Data Management

    /// Delete every event, project, pending capture and the Ask ECHO chat history.
    func clearAllEvents() {
        guard let context = modelContext else { return }

        do {
            try context.delete(model: Event.self)
            try context.delete(model: Project.self)
            try context.save()
        } catch {
            print("❌ Failed to clear data: \(error)")
        }

        pendingCaptures.removeAll()
        firstPendingTimestamp = nil
        recentEventKeys.removeAll()
        ChatHistoryStore.clear()

        events.removeAll()
        recalculateStats()
        profileStats = ProfileStats()
    }

    /// Delete events older than the retention period chosen in Settings.
    func applyRetentionPolicy() {
        lastRetentionRun = Date()
        guard let context = modelContext else { return }
        let days = PrivacySettings.retentionDays
        guard days > 0 else { return }

        let calendar = Calendar.current
        guard let cutoff = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: Date())) else { return }

        do {
            try context.delete(model: Event.self, where: #Predicate<Event> { $0.timestamp < cutoff })
            try context.save()
        } catch {
            print("❌ Failed to apply retention policy: \(error)")
        }
        refreshProfileStats()
    }

    /// Reload today's events and refresh every derived statistic
    func fetchTodayEvents() {
        guard let context = modelContext else { return }

        let calendar = Calendar.current
        let startOfDay = calendar.startOfDay(for: Date())
        guard let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) else { return }

        let descriptor = FetchDescriptor<Event>(
            predicate: #Predicate { $0.timestamp >= startOfDay && $0.timestamp < endOfDay },
            sortBy: [SortDescriptor(\.timestamp)]
        )

        do {
            events = try context.fetch(descriptor)
        } catch {
            print("❌ Failed to fetch events: \(error)")
        }
        recalculateStats()
        refreshProfileStats()
    }

    // MARK: - Statistics

    private func recalculateStats() {
        let hours = ActivityStats.activeHours(events.map(\.timestamp))
        stats = DailyStats(
            hours: (hours * 10).rounded() / 10,
            projects: Set(events.compactMap(\.projectName)).count,
            apps: Set(events.map(\.source)).count,
            events: events.count
        )
    }

    /// Recompute history-wide stats. Only timestamps and app names are loaded, not OCR text.
    private func refreshProfileStats() {
        guard let context = modelContext else { return }
        var descriptor = FetchDescriptor<Event>(sortBy: [SortDescriptor(\.timestamp)])
        descriptor.propertiesToFetch = [\.timestamp, \.source]

        do {
            let all = try context.fetch(descriptor)
            profileStats = ProfileStats(entries: all.map { (timestamp: $0.timestamp, app: $0.source) })
        } catch {
            print("❌ Failed to compute profile stats: \(error)")
        }
    }

    // MARK: - Automatic Capture Control

    /// Start automatic screen capture at the configured interval
    func startTracking() {
        guard captureTask == nil else { return }

        guard windowManager.ensureScreenRecordingAccess() else {
            isAutoCapturing = false
            print("⚠️ Screen Recording access is required to start tracking.")
            return
        }

        isAutoCapturing = true

        captureTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.isUserIdleOrScreenLocked {
                    // Nothing new on screen; still flush captures that are waiting
                    self.compileIfDue()
                } else {
                    await self.captureCurrentScreenAsPending(triggerAutoCompile: true)
                }
                try? await Task.sleep(for: .seconds(self.captureInterval))
            }
        }
    }

    /// Stop automatic screen capture
    func stopTracking() {
        isAutoCapturing = false
        captureTask?.cancel()
        captureTask = nil
    }

    /// Update the capture interval, restarting the capture loop if it's running
    func updateCaptureInterval(_ interval: TimeInterval) {
        let clamped = min(max(interval, 5), 60)
        guard clamped != captureInterval else { return }
        captureInterval = clamped

        if captureTask != nil {
            stopTracking()
            startTracking()
        }
    }

    /// True when the user hasn't touched the keyboard or mouse for a while, or the screen is locked.
    private var isUserIdleOrScreenLocked: Bool {
        if let anyInput = CGEventType(rawValue: ~0) {
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
            if idle > idleThreshold { return true }
        }
        if let session = CGSessionCopyCurrentDictionary() as? [String: Any],
           (session["CGSSessionScreenIsLocked"] as? Bool) == true {
            return true
        }
        return false
    }

    // MARK: - Capture

    /// Capture the screen, run OCR, and store a compact snapshot for compilation.
    private func captureCurrentScreenAsPending(triggerAutoCompile: Bool) async {
        let capturedAt = Date()
        guard let capture = await windowManager.captureMainScreen(excludedApps: PrivacySettings.excludedApps) else {
            return
        }
        lastCaptureAt = capturedAt
        let ocrResults = await ocrEngine.recognizeText(in: capture.image, imageSize: capture.size)

        // Strip emails, card numbers, keys and similar before anything is stored or sent to the model
        let snapshots = Self.windowSnapshots(from: ocrResults, windows: capture.windows, capturedAt: capturedAt)
            .map(\.redacted)
        guard !snapshots.isEmpty else { return }

        pendingCaptures.append(PendingCapture(timestamp: capturedAt, windowSnapshots: snapshots))
        if firstPendingTimestamp == nil {
            firstPendingTimestamp = capturedAt
        }

        if triggerAutoCompile {
            compileIfDue()
        }
    }

    /// Compile in the background once enough captures are waiting or enough time has passed.
    private func compileIfDue() {
        guard autoGenerateEvents, !pendingCaptures.isEmpty, let first = firstPendingTimestamp else { return }
        let elapsed = Date().timeIntervalSince(first)
        if pendingCount >= autoCompileThreshold || elapsed >= autoCompileTimeInterval {
            compilePendingCaptures(allowSingleCapture: false)
        }
    }

    /// Assign each OCR line to the frontmost window containing it and keep the 3 windows with the most text.
    /// Falls back to a single "Current Screen" snapshot when no window matches.
    static func windowSnapshots(from ocrResults: [OCRResult], windows: [WindowInfo], capturedAt: Date) -> [WindowSnapshot] {
        var textByWindow: [UUID: [OCRResult]] = [:]
        for result in ocrResults {
            let center = CGPoint(x: result.bounds.x + result.bounds.width / 2,
                                 y: result.bounds.y + result.bounds.height / 2)
            // `windows` is ordered front to back, so the first hit is the visible one
            if let window = windows.first(where: { $0.frame.cgRect.contains(center) }) {
                textByWindow[window.id, default: []].append(result)
            }
        }

        let mapped = windows
            .compactMap { window -> MappedWindow? in
                guard let text = textByWindow[window.id], !text.isEmpty else { return nil }
                return MappedWindow(window: window, containedText: text)
            }
            .sorted { $0.containedText.count > $1.containedText.count }

        if !mapped.isEmpty {
            return mapped.prefix(3).map { item in
                WindowSnapshot(
                    appName: item.window.ownerName,
                    windowTitle: item.window.windowTitle,
                    ocrTextContent: item.containedText.map(\.text).joined(separator: "\n"),
                    textCount: item.containedText.count,
                    capturedAt: capturedAt
                )
            }
        }

        let fallbackText = ocrResults.map(\.text).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fallbackText.isEmpty else { return [] }

        return [WindowSnapshot(
            appName: windows.first?.ownerName ?? "Screen",
            windowTitle: "Current Screen",
            ocrTextContent: fallbackText,
            textCount: ocrResults.count,
            capturedAt: capturedAt
        )]
    }

    // MARK: - Compilation

    /// Compile all pending captures into deduplicated events with batched LLM summarization
    func compilePendingCaptures(allowSingleCapture: Bool = true) {
        Task {
            await compilePendingCapturesAndWait(allowSingleCapture: allowSingleCapture)
        }
    }

    /// Make sure the latest activity is in the database before Ask ECHO reads it.
    func prepareActivityContextForQuery() async {
        if isCompiling {
            await waitForCompilation()
        }

        guard autoGenerateEvents else {
            fetchTodayEvents()
            return
        }

        if pendingCaptures.isEmpty {
            await captureCurrentScreenAsPending(triggerAutoCompile: false)
        }

        guard !pendingCaptures.isEmpty else {
            fetchTodayEvents()
            return
        }

        await compilePendingCapturesAndWait(allowSingleCapture: true)
    }

    private func compilePendingCapturesAndWait(allowSingleCapture: Bool) async {
        guard !pendingCaptures.isEmpty, !isCompiling else { return }

        isCompiling = true
        defer { isCompiling = false }

        let capturesToProcess = pendingCaptures
        // Clear immediately so new captures can accumulate during compilation
        pendingCaptures.removeAll()
        firstPendingTimestamp = nil

        // 1. Deduplicate (automatic batches drop windows seen in only one capture)
        let unique = CaptureCompiler.deduplicate(capturesToProcess, minDwellCount: allowSingleCapture ? 1 : 2)

        // 2. Skip windows that already produced an event in the last few minutes
        let fresh = filterRecentlyRecorded(unique)

        // 3. Merge similar windows from the same app
        let windows = CaptureCompiler.mergeSimilar(fresh)
        guard !windows.isEmpty else {
            fetchTodayEvents()
            return
        }

        // 4. Summarize in batched model calls
        let summaries = await batchSummarize(windows: windows)

        // 5. Create events stamped with their capture time, keeping raw OCR text
        var created: [Event] = []
        for (index, window) in windows.enumerated() {
            let summary = SensitiveTextRedactor.redact(index < summaries.count ? summaries[index] : window.windowTitle)
            let meta = "{\"textCount\":\(window.textCount),\"deduplicated\":true,\"ocrBacked\":true}"

            if let event = addEvent(
                timestamp: window.capturedAt,
                source: window.appName,
                type: Self.determineEventType(for: window.appName),
                text: summary,
                meta: meta,
                windowName: window.windowTitle,
                ocrText: String(window.ocrTextContent.prefix(4000))
            ) {
                created.append(event)
            }
        }
        saveContext("compiled OCR events")

        // 6. Project detection for the new events
        await detectProjects(for: created)

        if let lastRun = lastRetentionRun, Date().timeIntervalSince(lastRun) > 3600 {
            applyRetentionPolicy()
        }
        fetchTodayEvents()
        print("✅ Compiled \(capturesToProcess.count) captures → \(created.count) events")
    }

    private func filterRecentlyRecorded(_ snapshots: [WindowSnapshot]) -> [WindowSnapshot] {
        let now = Date()
        recentEventKeys = recentEventKeys.filter { now.timeIntervalSince($0.value) < deduplicationWindow }

        return snapshots.filter { snapshot in
            let key = snapshot.deduplicationKey
            guard recentEventKeys[key] == nil else { return false }
            recentEventKeys[key] = now
            return true
        }
    }

    private func waitForCompilation() async {
        while isCompiling {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func batchSummarize(windows: [WindowSnapshot]) async -> [String] {
        let activities = windows.map { (appName: $0.appName, windowTitle: $0.windowTitle, ocrText: $0.ocrTextContent) }
        return await llmService.batchSummarizeActivities(activities)
    }

    // MARK: - Projects

    private func detectProjects(for newEvents: [Event]) async {
        guard !newEvents.isEmpty else { return }

        let existingProjects = existingProjectNames()
        var knownNames = Set(existingProjects.map(Self.normalizedProjectName))
        let workCategories: Set<String> = ["Coding", "Writing", "Design", "Research"]
        var didUpdate = false

        for event in newEvents {
            let (projectName, category) = await projectDetectionService.detectProject(
                from: event,
                existingProjects: existingProjects
            )

            if projectName == "General" || projectName == "New Project" { continue }

            let normalized = Self.normalizedProjectName(projectName)
            let isExisting = knownNames.contains(normalized)
            guard workCategories.contains(category) || isExisting else { continue }

            event.projectName = projectName
            didUpdate = true

            if !isExisting {
                createProject(name: projectName, category: category, isAutoCreated: true)
                knownNames.insert(normalized)
            }
        }

        if didUpdate {
            saveContext("project assignments")
        }
    }

    private static func normalizedProjectName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func existingProjectNames() -> [String] {
        guard let context = modelContext else { return [] }
        return ((try? context.fetch(FetchDescriptor<Project>())) ?? []).map(\.name)
    }

    /// Create a project unless one with the same (case-insensitive) name already exists
    func createProject(name: String, description: String = "", color: Color = .blue, category: String? = nil, isAutoCreated: Bool = false) {
        guard let context = modelContext else { return }

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let normalized = Self.normalizedProjectName(trimmed)
        if existingProjectNames().contains(where: { Self.normalizedProjectName($0) == normalized }) {
            return
        }

        let colorHex = category.map(Project.colorForCategory) ?? (color.toHex() ?? "#3B82F6")
        context.insert(Project(
            name: trimmed,
            desc: description,
            colorHex: colorHex,
            category: category,
            isAutoCreated: isAutoCreated
        ))
        saveContext("project")
    }

    // MARK: - Managing Projects

    private func events(inProject name: String) -> [Event] {
        guard let context = modelContext else { return [] }
        let descriptor = FetchDescriptor<Event>(predicate: #Predicate { $0.projectName == name })
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Rename a project and every event assigned to it.
    /// Returns false when the name is empty or already used by another project.
    @discardableResult
    func renameProject(_ project: Project, to newName: String) -> Bool {
        guard let context = modelContext else { return false }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard trimmed != project.name else { return true }

        let normalized = Self.normalizedProjectName(trimmed)
        let others = ((try? context.fetch(FetchDescriptor<Project>())) ?? []).filter { $0.persistentModelID != project.persistentModelID }
        guard !others.contains(where: { Self.normalizedProjectName($0.name) == normalized }) else { return false }

        for event in events(inProject: project.name) {
            event.projectName = trimmed
        }
        project.name = trimmed
        saveContext("project rename")
        fetchTodayEvents()
        return true
    }

    /// Move every event of `source` into `target`, then delete `source`.
    func mergeProject(_ source: Project, into target: Project) {
        guard let context = modelContext, source.persistentModelID != target.persistentModelID else { return }
        for event in events(inProject: source.name) {
            event.projectName = target.name
        }
        context.delete(source)
        saveContext("project merge")
        fetchTodayEvents()
    }

    /// Delete a project. Its events are kept but no longer belong to any project.
    func deleteProject(_ project: Project) {
        guard let context = modelContext else { return }
        for event in events(inProject: project.name) {
            event.projectName = nil
        }
        context.delete(project)
        saveContext("project deletion")
        fetchTodayEvents()
    }

    /// Mark an auto-created project as one the user wants to keep.
    func confirmProject(_ project: Project) {
        project.isAutoCreated = false
        saveContext("project confirmation")
    }

    // MARK: - Events

    /// Determine event type based on application name
    static func determineEventType(for appName: String) -> String {
        let name = appName.lowercased()
        func matches(_ keywords: [String]) -> Bool { keywords.contains { name.contains($0) } }

        if matches(["xcode", "visual studio code", "vscode", "cursor", "terminal", "iterm", "warp",
                    "android studio", "intellij", "pycharm", "webstorm", "sublime", "nova", "vim",
                    "github desktop", "tower", "postman", "insomnia"]) {
            return "coding"
        }
        if matches(["safari", "chrome", "firefox", "arc", "brave", "microsoft edge", "opera"]) {
            return "browsing"
        }
        if matches(["slack", "teams", "zoom", "discord", "messages", "mail", "outlook",
                    "telegram", "whatsapp", "facetime"]) {
            return "communication"
        }
        if matches(["figma", "sketch", "photoshop", "illustrator", "canva", "blender",
                    "affinity", "pixelmator"]) {
            return "design"
        }
        if matches(["notes", "notion", "obsidian", "bear", "pages", "microsoft word",
                    "google docs", "craft", "ulysses"]) {
            return "writing"
        }
        if matches(["spotify", "music", "youtube", "netflix", "apple tv", "vlc", "podcasts"]) {
            return "entertainment"
        }
        return "app_usage"
    }

    /// Insert an event. Call `saveContext` / `fetchTodayEvents` afterwards to persist and refresh.
    @discardableResult
    func addEvent(timestamp: Date = Date(), source: String, type: String, text: String, meta: String? = nil,
                  windowName: String? = nil, ocrText: String? = nil, bounds: String? = nil) -> Event? {
        guard let context = modelContext else { return nil }
        let event = Event(
            timestamp: timestamp,
            source: source,
            type: type,
            text: text,
            meta: meta,
            windowName: windowName,
            ocrText: ocrText,
            bounds: bounds
        )
        context.insert(event)
        return event
    }

    private func saveContext(_ what: String) {
        do {
            try modelContext?.save()
        } catch {
            print("❌ Failed to save \(what): \(error)")
        }
    }
}
