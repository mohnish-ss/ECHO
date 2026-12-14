//
//  ECHO_macOS_AppTests.swift
//  ECHO-macOS-AppTests
//

import Foundation
import Testing
@testable import ECHO_macOS_App

/// Fixed calendar so results don't depend on the machine's locale or time zone.
private let calendar: Calendar = {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    cal.firstWeekday = 2 // Monday
    return cal
}()

/// Builds a date in UTC. 2026-12-07 is a Monday.
private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
}

// MARK: - ActivityStats

@MainActor
struct ActivityStatsTests {

    @Test func activeTimeCountsOnlyShortGaps() {
        // 10:00 → 10:10 → 10:20 (20 min), then a 2-hour break, then 12:20 → 12:25 (5 min)
        let stamps = [date(7, 10), date(7, 10, 10), date(7, 10, 20), date(7, 12, 20), date(7, 12, 25)]
        #expect(ActivityStats.activeSeconds(stamps, calendar: calendar) == 25 * 60)
    }

    @Test func activeTimeDoesNotBridgeDays() {
        let stamps = [date(7, 23, 50), date(8, 0, 5)]
        #expect(ActivityStats.activeSeconds(stamps, calendar: calendar) == 0)
    }

    @Test func projectTouchedOnTwoDaysIsNotFourDaysLong() {
        // Old bug: hours were last-minus-first, which gave ~96h here
        let stamps = [date(7, 9), date(7, 9, 29), date(11, 9), date(11, 9, 20)]
        let hours = ActivityStats.activeHours(stamps, calendar: calendar)
        #expect(hours < 1)
        #expect(abs(hours - (29 + 20) / 60.0) < 0.001)
    }

    @Test func dailyHoursLandOnTheRightWeekday() {
        let now = date(10, 18) // Thursday
        let stamps = [date(7, 9), date(7, 9, 20), date(7, 9, 40), date(7, 10), // Monday: 1h
                      date(10, 14), date(10, 14, 15), date(10, 14, 30),          // Thursday: 30m
                      date(6, 9), date(6, 9, 10)]                                 // previous Sunday: not this week
        let hours = ActivityStats.dailyHoursThisWeek(stamps, now: now, calendar: calendar)
        #expect(hours.count == 7)
        #expect(hours[0] == 1)
        #expect(hours[3] == 0.5)
        #expect(hours.reduce(0, +) == 1.5)
    }

    @Test func streakCountsBackFromToday() {
        let now = date(10, 18)
        let stamps = [date(10, 9), date(9, 9), date(8, 9), date(6, 9)] // gap on the 7th
        #expect(ActivityStats.streak(stamps, now: now, calendar: calendar) == 3)
    }

    @Test func streakSurvivesUntilFirstActivityOfTheDay() {
        let now = date(10, 7) // nothing yet today
        let stamps = [date(9, 9), date(8, 9)]
        #expect(ActivityStats.streak(stamps, now: now, calendar: calendar) == 2)
    }

    @Test func hoursByAppCreditsTheEarlierEvent() {
        let entries: [(timestamp: Date, app: String)] = [
            (date(7, 10), "Xcode"), (date(7, 10, 20), "Safari"), (date(7, 10, 30), "Xcode")
        ]
        let byApp = ActivityStats.hoursByApp(entries, calendar: calendar)
        #expect(byApp["Xcode"] == 20 / 60.0)
        #expect(byApp["Safari"] == 10 / 60.0)
    }

    @Test func profileStatsUseWholeHistory() {
        let now = date(10, 18)
        let entries: [(timestamp: Date, app: String)] = [
            (date(8, 9), "Xcode"), (date(8, 9, 20), "Xcode"),     // 20m
            (date(9, 9), "Xcode"), (date(9, 9, 25), "Safari"),    // 25m, credited to Xcode
            (date(10, 9), "Xcode"), (date(10, 9, 15), "Xcode")    // 15m
        ]
        let stats = ProfileStats(entries: entries, now: now, calendar: calendar)
        #expect(stats.streakDays == 3)
        #expect(abs(stats.weeklyHours - 1.0) < 0.001)
        #expect(stats.topApps.first?.name == "Xcode")
    }

    @Test func formatHours() {
        #expect(ActivityStats.formatHours(0.5) == "30m")
        #expect(ActivityStats.formatHours(2.25) == "2h 15m")
    }
}

// MARK: - CaptureCompiler

@MainActor
struct CaptureCompilerTests {

    private func snapshot(_ app: String, _ title: String, _ text: String, at time: Date) -> WindowSnapshot {
        WindowSnapshot(appName: app, windowTitle: title, ocrTextContent: text, textCount: 1, capturedAt: time)
    }

    @Test func transientWindowsAreDroppedInAutomaticBatches() {
        let captures = [
            PendingCapture(timestamp: date(7, 10), windowSnapshots: [
                snapshot("Xcode", "ECHO", "func main", at: date(7, 10)),
                snapshot("Safari", "News", "headline", at: date(7, 10))
            ]),
            PendingCapture(timestamp: date(7, 10, 1), windowSnapshots: [
                snapshot("Xcode", "ECHO", "func main changed", at: date(7, 10, 1))
            ])
        ]
        let result = CaptureCompiler.deduplicate(captures, minDwellCount: 2)
        #expect(result.map(\.appName) == ["Xcode"])
        // Keeps the latest distinct state, stamped with its capture time
        #expect(result.first?.ocrTextContent == "func main changed")
        #expect(result.first?.capturedAt == date(7, 10, 1))
    }

    @Test func singleCaptureAllowedForQueries() {
        let captures = [PendingCapture(timestamp: date(7, 10), windowSnapshots: [
            snapshot("Safari", "Docs", "swift concurrency", at: date(7, 10))
        ])]
        #expect(CaptureCompiler.deduplicate(captures, minDwellCount: 1).count == 1)
    }

    @Test func similarWindowsFromTheSameAppAreMerged() {
        let a = snapshot("Safari", "Swift Concurrency Guide", "swift actors isolation sendable tasks", at: date(7, 10))
        let b = snapshot("Safari", "Actors", "swift actors isolation sendable executors", at: date(7, 10, 2))
        let c = snapshot("Safari", "Recipes", "pasta tomato basil garlic", at: date(7, 10, 3))
        let merged = CaptureCompiler.mergeSimilar([a, b, c])
        #expect(merged.count == 2)
        let mergedSwift = merged.first { $0.windowTitle == "Swift Concurrency Guide" }
        #expect(mergedSwift?.capturedAt == date(7, 10, 2))
    }

    @Test func differentAppsAreNeverMerged() {
        let a = snapshot("Safari", "A", "same words here exactly", at: date(7, 10))
        let b = snapshot("Chrome", "B", "same words here exactly", at: date(7, 10))
        #expect(CaptureCompiler.mergeSimilar([a, b]).count == 2)
    }
}

// MARK: - Window mapping

@MainActor
struct WindowMappingTests {

    @Test func textGoesToTheFrontmostWindow() {
        let front = WindowInfo(ownerName: "Xcode", windowTitle: "ECHO", frame: AppRect(x: 0, y: 0, width: 500, height: 500))
        let back = WindowInfo(ownerName: "Safari", windowTitle: "Docs", frame: AppRect(x: 0, y: 0, width: 1000, height: 1000))
        let ocr = [
            OCRResult(text: "let x = 1", bounds: AppRect(x: 10, y: 10, width: 50, height: 10)),   // overlaps both
            OCRResult(text: "Swift docs", bounds: AppRect(x: 700, y: 700, width: 50, height: 10)) // only Safari
        ]
        let snapshots = ActivityManager.windowSnapshots(from: ocr, windows: [front, back], capturedAt: date(7, 10))
        let xcode = snapshots.first { $0.appName == "Xcode" }
        let safari = snapshots.first { $0.appName == "Safari" }
        #expect(xcode?.ocrTextContent == "let x = 1")
        #expect(safari?.ocrTextContent == "Swift docs")
        #expect(snapshots.allSatisfy { $0.capturedAt == date(7, 10) })
    }

    @Test func eventTypes() {
        #expect(ActivityManager.determineEventType(for: "Xcode") == "coding")
        #expect(ActivityManager.determineEventType(for: "Safari") == "browsing")
        #expect(ActivityManager.determineEventType(for: "1Password") == "app_usage")
    }
}

// MARK: - ProjectRules

struct ProjectRulesTests {

    @Test func blacklistedAppsAreNeverProjects() {
        let result = ProjectRules.detect(appName: "Finder", windowTitle: "Downloads", text: "", existingProjects: [])
        #expect(result?.name == "General")
    }

    @Test func existingProjectMatchedByPathCaseInsensitively() {
        let result = ProjectRules.detect(appName: "Terminal", windowTitle: "zsh",
                                         text: "cd ~/Code/Echo-App/src", existingProjects: ["echo"])
        #expect(result?.name == "echo")
        #expect(result?.category == "Coding")
    }

    @Test func xcodeProjectKeepsItsCapitalization() {
        let result = ProjectRules.detect(appName: "Xcode", windowTitle: "MyTracker — Edited", text: "", existingProjects: [])
        #expect(result?.name == "MyTracker")
    }

    @Test func projectsFolderPatternMatches() {
        // Used to fail: text was lowercased before matching "/Projects/"
        let result = ProjectRules.detect(appName: "Visual Studio Code", windowTitle: "main.swift",
                                         text: "/Users/me/Projects/WeatherKitDemo/Package.swift", existingProjects: [])
        #expect(result?.name == "WeatherKitDemo")
    }

    @Test func capitalizedPathComponentIsDetected() {
        // Used to be dead code: the isUppercase check ran on lowercased text
        let result = ProjectRules.detect(appName: "Terminal", windowTitle: "zsh",
                                         text: "~/dev/Orbital/scripts/run.sh", existingProjects: [])
        #expect(result?.name == "Orbital")
    }

    @Test func systemFoldersAreRejected() {
        #expect(!ProjectRules.isValidProjectName("Library"))
        #expect(!ProjectRules.isValidProjectName("SRC"))
        #expect(!ProjectRules.isValidProjectName("ab"))
        #expect(ProjectRules.isValidProjectName("Orbital"))
    }

    @Test func garbledOCRNamesAreRejected() {
        #expect(!ProjectRules.isValidProjectName("ECH(4naeOS-App"))
        #expect(!ProjectRules.isValidProjectName("a1b2c3d4"))
        #expect(ProjectRules.isValidProjectName("ECHO-macOS-App"))
        #expect(ProjectRules.isValidProjectName("SpendLog"))
        #expect(ProjectRules.isValidProjectName("my_project"))
    }

    @Test func plainProseIsNotAProject() {
        let result = ProjectRules.detect(appName: "Terminal", windowTitle: "zsh",
                                         text: "Hello World This Is Text", existingProjects: [])
        #expect(result == nil)
    }
}

// MARK: - Batch summary alignment

@MainActor
struct SummaryAlignmentTests {

    @Test func extraSummariesAreDropped() {
        // The model sometimes returns more labels than activities (seen: 2 for 1)
        let result = NativeLLMService.alignSummaries(["Reviewing ECHO fixes", "Extra label"], fallbacks: ["Claude"])
        #expect(result == ["Reviewing ECHO fixes"])
    }

    @Test func missingSummariesFallBackToTitles() {
        let result = NativeLLMService.alignSummaries(["Editing README"], fallbacks: ["README.md", "Safari"])
        #expect(result == ["Editing README", "Safari"])
    }

    @Test func blankSummariesFallBackAndQuotesAreStripped() {
        let result = NativeLLMService.alignSummaries(["  ", "\"Writing report\""], fallbacks: ["Claude", "Pages"])
        #expect(result == ["Claude", "Writing report"])
    }
}

// MARK: - Display formatting

struct DisplayFormatTests {

    @Test func pluralization() {
        #expect(DisplayFormat.count(1, "file") == "1 file")
        #expect(DisplayFormat.count(0, "file") == "0 files")
        #expect(DisplayFormat.count(3, "event") == "3 events")
        #expect(DisplayFormat.count(2, "category", plural: "categories") == "2 categories")
    }

    @Test func durations() {
        #expect(DisplayFormat.duration(5) == "<1m")
        #expect(DisplayFormat.duration(37 * 60) == "37m")
        #expect(DisplayFormat.duration(2 * 3600 + 15 * 60) == "2h 15m")
    }

    @Test func captureStatus() {
        let now = date(7, 12)
        #expect(DisplayFormat.captureStatus(lastCaptureAt: nil, now: now) == "Idle, waiting for activity")
        #expect(DisplayFormat.captureStatus(lastCaptureAt: now.addingTimeInterval(-12), now: now) == "Last capture 12s ago")
        #expect(DisplayFormat.captureStatus(lastCaptureAt: now.addingTimeInterval(-180), now: now) == "Last capture 3m ago")
        #expect(DisplayFormat.captureStatus(lastCaptureAt: now.addingTimeInterval(-600), now: now) == "Idle, waiting for activity")
    }
}

// MARK: - Day breakdown

struct DayBreakdownTests {

    @Test func topFivePlusOther() {
        let hours = ["A": 3.0, "B": 2.0, "C": 1.5, "D": 1.0, "E": 0.5, "F": 0.25, "G": 0.25, "H": 0]
        let segments = DayBreakdown.segments(from: hours)
        #expect(segments.map(\.name) == ["A", "B", "C", "D", "E", "Other"])
        #expect(segments.last?.hours == 0.5)
        #expect(segments.last?.isOther == true)
    }

    @Test func noOtherWhenFewApps() {
        let segments = DayBreakdown.segments(from: ["Xcode": 1, "Safari": 2])
        #expect(segments.map(\.name) == ["Safari", "Xcode"])
    }

    @Test func paletteIndexIsStableAndInRange() {
        let first = DayBreakdown.paletteIndex(for: "Xcode", paletteSize: 8)
        #expect(first == DayBreakdown.paletteIndex(for: "xcode", paletteSize: 8))
        #expect((0..<8).contains(first))
        // Pinned value: the hash must not change between launches or releases
        #expect(DayBreakdown.paletteIndex(for: "a", paletteSize: 8) == (5381 * 33 + 97) % 8)
    }
}

// MARK: - Timeline sessions

struct SessionGrouperTests {

    private func entry(_ index: Int, _ time: Date, _ app: String, _ project: String? = nil, _ summary: String = "") -> SessionGrouper.Entry {
        .init(index: index, timestamp: time, app: app, project: project, summary: summary.isEmpty ? "s\(index)" : summary)
    }

    @Test func consecutiveSameAppEventsMerge() {
        let sessions = SessionGrouper.group([
            entry(0, date(7, 13, 5), "Xcode"),
            entry(1, date(7, 13, 20), "Xcode"),
            entry(2, date(7, 13, 42), "Xcode"),
        ], minimumDuration: 5)
        #expect(sessions.count == 1)
        #expect(sessions[0].duration == 37 * 60)
        #expect(sessions[0].summaries == ["s0", "s1", "s2"])
    }

    @Test func appChangeOrLongGapSplits() {
        let sessions = SessionGrouper.group([
            entry(0, date(7, 9), "Xcode"),
            entry(1, date(7, 9, 10), "Safari"),
            entry(2, date(7, 9, 20), "Xcode"),
            entry(3, date(7, 10, 30), "Xcode"), // 70 min gap
        ], minimumDuration: 5)
        #expect(sessions.map(\.app) == ["Xcode", "Safari", "Xcode", "Xcode"])
    }

    @Test func differentProjectsSplit() {
        let sessions = SessionGrouper.group([
            entry(0, date(7, 9), "Xcode", "ECHO"),
            entry(1, date(7, 9, 5), "Xcode", "Other"),
        ], minimumDuration: 5)
        #expect(sessions.count == 2)
    }

    @Test func singleEventGetsMinimumDurationAndInputOrderDoesNotMatter() {
        let sessions = SessionGrouper.group([
            entry(1, date(7, 9, 10), "Xcode", nil, "same"),
            entry(0, date(7, 9), "Xcode", nil, "same"),
            entry(2, date(7, 11), "Mail"),
        ], minimumDuration: 30)
        #expect(sessions.count == 2)
        #expect(sessions[0].entries.map(\.index) == [0, 1])
        #expect(sessions[0].summaries == ["same"])
        #expect(sessions[1].duration == 30)
    }
}

// MARK: - Ask answer parsing

struct AskAnswerParserTests {

    @Test func fullFormat() {
        let text = """
        Answer: You worked 2h 15m today.
        Evidence:
        - 9:05 AM Xcode: editing ActivityStats.swift
        - 10:20 AM Safari: reading SwiftUI docs
        Limitations: No data before 9 AM.
        """
        let parsed = AskAnswerParser.parse(text)
        #expect(parsed?.answer == "You worked 2h 15m today.")
        #expect(parsed?.evidence == ["9:05 AM Xcode: editing ActivityStats.swift", "10:20 AM Safari: reading SwiftUI docs"])
        #expect(parsed?.limitations == "No data before 9 AM.")
    }

    @Test func missingSectionsAndBoldLabels() {
        let parsed = AskAnswerParser.parse("**Answer:** Mostly coding in Xcode.")
        #expect(parsed?.answer == "Mostly coding in Xcode.")
        #expect(parsed?.evidence == [])
        #expect(parsed?.limitations == nil)
    }

    @Test func multilineAnswerAndBulletStyles() {
        let parsed = AskAnswerParser.parse("Answer:\nFirst line.\nSecond line.\nEvidence:\n• one\n* two")
        #expect(parsed?.answer == "First line.\nSecond line.")
        #expect(parsed?.evidence == ["one", "two"])
    }

    @Test func freeTextFallsBack() {
        #expect(AskAnswerParser.parse("You worked about two hours today.") == nil)
        #expect(AskAnswerParser.parse("Answer:   ") == nil)
    }
}

// MARK: - Redaction

struct SensitiveTextRedactorTests {

    @Test func emailsPhonesAndSSNs() {
        let out = SensitiveTextRedactor.redact("Mail jane.doe+work@example.co.uk or call (613) 555-0199, SSN 123-45-6789")
        #expect(out == "Mail [EMAIL] or call [PHONE], SSN [SSN]")
    }

    @Test func onlyLuhnValidCardsAreRedacted() {
        #expect(SensitiveTextRedactor.redact("Card 4111 1111 1111 1111 exp 12/29") == "Card [CARD] exp 12/29")
        #expect(SensitiveTextRedactor.redact("Order 4111 1111 1111 1112") == "Order 4111 1111 1111 1112")
    }

    @Test func apiKeysTokensAndLabelledSecrets() {
        #expect(SensitiveTextRedactor.redact("key ghp_abcdefghijklmnopqrstuvwxyz0123456789") == "key [API_KEY]")
        #expect(SensitiveTextRedactor.redact("AKIAIOSFODNN7EXAMPLE") == "[API_KEY]")
        #expect(SensitiveTextRedactor.redact("OPENAI sk-proj-abcDEF1234567890ghijKL") == "OPENAI [API_KEY]")
        #expect(SensitiveTextRedactor.redact("Password: hunter2!") == "Password: [REDACTED]")
        #expect(SensitiveTextRedactor.redact("api_key=abc123") == "api_key=[REDACTED]")
        #expect(SensitiveTextRedactor.redact("eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U") == "[TOKEN]")
        #expect(SensitiveTextRedactor.redact("sha 9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08") == "sha [SECRET]")
    }

    @Test func ordinaryWorkTextIsUntouched() {
        let text = "Editing ActivityStats.swift line 42 in ECHO-macOS-App, 2026-12-14 at 10:30"
        #expect(SensitiveTextRedactor.redact(text) == text)
    }
}

// MARK: - Encryption at rest

import CryptoKit

struct TextVaultTests {
    private let key = SymmetricKey(size: .bits256)

    @Test func stringRoundTrip() throws {
        let sealed = try #require(TextVault.encrypt("Reviewing ECHO PR", key: key))
        #expect(sealed.hasPrefix(TextVault.stringPrefix))
        #expect(!sealed.contains("Reviewing"))
        #expect(TextVault.decrypt(sealed, key: key) == "Reviewing ECHO PR")
    }

    @Test func legacyPlainTextReadsAsIs() {
        #expect(TextVault.decrypt("old unencrypted OCR text", key: key) == "old unencrypted OCR text")
        let json = Data("[{\"a\":1}]".utf8)
        #expect(TextVault.decrypt(json, key: key) == json)
    }

    @Test func wrongKeyOrCorruptDataGivesNil() throws {
        let sealed = try #require(TextVault.encrypt("secret", key: key))
        #expect(TextVault.decrypt(sealed, key: SymmetricKey(size: .bits256)) == nil)
        #expect(TextVault.decrypt(TextVault.stringPrefix + "not-base64!", key: key) == nil)
    }

    @Test func fileRoundTrip() throws {
        let json = Data("[{\"content\":\"hi\"}]".utf8)
        let sealed = try #require(TextVault.encrypt(json, key: key))
        #expect(sealed.starts(with: TextVault.fileMagic))
        #expect(TextVault.decrypt(sealed, key: key) == json)
    }
}
