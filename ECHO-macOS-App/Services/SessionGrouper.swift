import Foundation

/// Groups events into work sessions for the Timeline: consecutive events in the same app
/// (and the same project, when one is set) that are less than `maxGap` apart.
nonisolated enum SessionGrouper {
    /// The fields of one event that grouping needs. `index` points back to the caller's array.
    struct Entry: Equatable {
        let index: Int
        let timestamp: Date
        let app: String
        let project: String?
        let summary: String
    }

    struct Session: Equatable, Identifiable {
        let start: Date
        let end: Date
        let duration: TimeInterval
        let app: String
        let project: String?
        let entries: [Entry]

        var id: Date { start }
        /// Distinct summaries in order, so a repeated label isn't shown twice.
        var summaries: [String] {
            var seen = Set<String>()
            return entries.map(\.summary).filter { !$0.isEmpty && seen.insert($0).inserted }
        }
    }

    /// Sessions in chronological order. Each lasts from its first to its last event,
    /// and at least `minimumDuration` (one capture interval) so a single event isn't 0 minutes.
    static func group(_ entries: [Entry], minimumDuration: TimeInterval, maxGap: TimeInterval = ActivityStats.maxGap) -> [Session] {
        let sorted = entries.sorted { $0.timestamp != $1.timestamp ? $0.timestamp < $1.timestamp : $0.index < $1.index }
        var groups: [[Entry]] = []

        for entry in sorted {
            if let last = groups.last?.last,
               last.app == entry.app,
               last.project == entry.project,
               entry.timestamp.timeIntervalSince(last.timestamp) < maxGap {
                groups[groups.count - 1].append(entry)
            } else {
                groups.append([entry])
            }
        }

        return groups.map { group in
            let start = group.first!.timestamp
            let end = group.last!.timestamp
            return Session(
                start: start,
                end: end,
                duration: max(end.timeIntervalSince(start), minimumDuration),
                app: group[0].app,
                project: group[0].project,
                entries: group
            )
        }
    }
}
