import Foundation

/// Pure text formatting shared by the views, so numbers and wording read the same everywhere.
nonisolated enum DisplayFormat {
    /// "1 file", "3 files". Pass `plural` for irregular words.
    static func count(_ value: Int, _ singular: String, plural: String? = nil) -> String {
        "\(value) \(value == 1 ? singular : (plural ?? singular + "s"))"
    }

    /// A duration in seconds as "<1m", "40m" or "2h 15m".
    static func duration(_ seconds: TimeInterval) -> String {
        guard seconds >= 60 else { return "<1m" }
        return ActivityStats.formatHours(seconds / 3600)
    }

    /// How long ago, compactly: "12s", "3m", "2h".
    static func elapsed(since date: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        return "\(seconds / 3600)h"
    }

    /// Captures older than this mean ECHO is idle (user away, screen locked, or nothing to read).
    static let idleAfter: TimeInterval = 5 * 60

    /// Subtitle for the tracking status: "Last capture 12s ago" or "Idle, waiting for activity".
    static func captureStatus(lastCaptureAt: Date?, now: Date = Date()) -> String {
        guard let last = lastCaptureAt, now.timeIntervalSince(last) < idleAfter else {
            return "Idle, waiting for activity"
        }
        return "Last capture \(elapsed(since: last, now: now)) ago"
    }
}

/// Today's time per app, reduced to a few segments for the dashboard bar.
nonisolated enum DayBreakdown {
    struct Segment: Equatable {
        let name: String
        let hours: Double
        let isOther: Bool
    }

    /// The `limit` biggest apps, then everything else folded into "Other".
    static func segments(from hoursByApp: [String: Double], limit: Int = 5) -> [Segment] {
        let sorted = hoursByApp
            .filter { $0.value > 0 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        var result = sorted.prefix(limit).map { Segment(name: $0.key, hours: $0.value, isOther: false) }
        let rest = sorted.dropFirst(limit).reduce(0) { $0 + $1.value }
        if rest > 0 {
            result.append(Segment(name: "Other", hours: rest, isOther: true))
        }
        return result
    }

    /// A palette slot for an app that stays the same across launches
    /// (Swift's `hashValue` is randomized per process, so it can't be used here).
    static func paletteIndex(for name: String, paletteSize: Int) -> Int {
        guard paletteSize > 0 else { return 0 }
        var hash: UInt64 = 5381
        for byte in name.lowercased().utf8 {
            hash = (hash &* 33) &+ UInt64(byte)
        }
        return Int(hash % UInt64(paletteSize))
    }
}
