import Foundation

/// Pure, testable time-tracking math shared by the dashboard, profile, projects and Ask context.
///
/// "Active time" is gap-based: consecutive events on the same day count as continuous work
/// when they are less than `maxGap` apart. Every screen uses this one definition so the
/// numbers agree with each other.
nonisolated enum ActivityStats {
    /// Gaps at or above this length are treated as breaks, not work.
    static let maxGap: TimeInterval = 30 * 60

    /// Active seconds across any set of timestamps, split per calendar day.
    static func activeSeconds(_ timestamps: [Date], calendar: Calendar = .current, maxGap: TimeInterval = ActivityStats.maxGap) -> TimeInterval {
        let byDay = Dictionary(grouping: timestamps) { calendar.startOfDay(for: $0) }
        return byDay.values.reduce(0) { $0 + activeSecondsWithinDay($1, maxGap: maxGap) }
    }

    /// Active hours across any set of timestamps.
    static func activeHours(_ timestamps: [Date], calendar: Calendar = .current) -> Double {
        activeSeconds(timestamps, calendar: calendar) / 3600
    }

    /// Start of the week containing `date`, using the calendar's own first weekday.
    static func weekStart(for date: Date, calendar: Calendar = .current) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    /// Index of `date` within its week (0 = the calendar's first weekday).
    static func weekdayIndex(for date: Date, calendar: Calendar = .current) -> Int {
        let weekday = calendar.component(.weekday, from: date)
        return (weekday - calendar.firstWeekday + 7) % 7
    }

    /// Short weekday labels in the calendar's week order.
    static func weekdayLabels(calendar: Calendar = .current) -> [String] {
        let symbols = calendar.shortWeekdaySymbols
        return (0..<7).map { symbols[(calendar.firstWeekday - 1 + $0) % 7] }
    }

    /// Active hours for each day of the week containing `now`.
    static func dailyHoursThisWeek(_ timestamps: [Date], now: Date = Date(), calendar: Calendar = .current) -> [Double] {
        let start = weekStart(for: now, calendar: calendar)
        guard let end = calendar.date(byAdding: .day, value: 7, to: start) else {
            return Array(repeating: 0, count: 7)
        }

        var hours = Array(repeating: 0.0, count: 7)
        let inWeek = timestamps.filter { $0 >= start && $0 < end }
        let byDay = Dictionary(grouping: inWeek) { calendar.startOfDay(for: $0) }
        for (day, dayStamps) in byDay {
            let index = weekdayIndex(for: day, calendar: calendar)
            hours[index] = activeSecondsWithinDay(dayStamps, maxGap: maxGap) / 3600
        }
        return hours
    }

    /// Consecutive days with any activity, counting back from today.
    /// If nothing has been recorded yet today, the streak still counts up to yesterday,
    /// so it doesn't reset to zero first thing in the morning.
    static func streak(_ timestamps: [Date], now: Date = Date(), calendar: Calendar = .current) -> Int {
        let days = Set(timestamps.map { calendar.startOfDay(for: $0) })
        var cursor = calendar.startOfDay(for: now)
        if !days.contains(cursor), let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor) {
            cursor = yesterday
        }

        var count = 0
        while days.contains(cursor) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return count
    }

    /// Formats hours as "2h 15m" or "40m".
    static func formatHours(_ hours: Double) -> String {
        let totalMinutes = Int((hours * 60).rounded())
        let h = totalMinutes / 60
        let m = totalMinutes % 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }

    /// Active hours per app. Each gap between two events is credited to the app of the earlier
    /// event, so time is split between apps instead of being double-counted.
    static func hoursByApp(_ entries: [(timestamp: Date, app: String)], calendar: Calendar = .current) -> [String: Double] {
        let sorted = entries.sorted { $0.timestamp < $1.timestamp }
        guard sorted.count > 1 else { return [:] }
        var seconds: [String: TimeInterval] = [:]
        for i in 1..<sorted.count {
            let previous = sorted[i - 1]
            let current = sorted[i]
            guard calendar.isDate(previous.timestamp, inSameDayAs: current.timestamp) else { continue }
            let gap = current.timestamp.timeIntervalSince(previous.timestamp)
            if gap < maxGap { seconds[previous.app, default: 0] += gap }
        }
        return seconds.mapValues { $0 / 3600 }
    }

    private static func activeSecondsWithinDay(_ timestamps: [Date], maxGap: TimeInterval) -> TimeInterval {
        guard timestamps.count > 1 else { return 0 }
        let sorted = timestamps.sorted()
        var total: TimeInterval = 0
        for i in 1..<sorted.count {
            let gap = sorted[i].timeIntervalSince(sorted[i - 1])
            if gap < maxGap { total += gap }
        }
        return total
    }
}

/// Aggregated stats for the Profile screen, computed from the full event history.
nonisolated struct ProfileStats: Equatable {
    var totalHours: Double = 0
    var weeklyHours: Double = 0
    var dailyHours: [Double] = Array(repeating: 0, count: 7)
    var streakDays: Int = 0
    var topApps: [AppUsage] = []

    struct AppUsage: Equatable {
        let name: String
        let hours: Double
    }

    init() {}

    init(entries: [(timestamp: Date, app: String)], now: Date = Date(), calendar: Calendar = .current) {
        let timestamps = entries.map(\.timestamp)
        totalHours = ActivityStats.activeHours(timestamps, calendar: calendar)
        dailyHours = ActivityStats.dailyHoursThisWeek(timestamps, now: now, calendar: calendar)
        weeklyHours = dailyHours.reduce(0, +)
        streakDays = ActivityStats.streak(timestamps, now: now, calendar: calendar)

        let weekStart = ActivityStats.weekStart(for: now, calendar: calendar)
        let weekEntries = entries.filter { $0.timestamp >= weekStart }
        topApps = ActivityStats.hoursByApp(weekEntries, calendar: calendar)
            .map { AppUsage(name: $0.key, hours: $0.value) }
            .filter { $0.hours > 0 }
            .sorted { $0.hours > $1.hours }
            .prefix(5)
            .map { $0 }
    }
}
