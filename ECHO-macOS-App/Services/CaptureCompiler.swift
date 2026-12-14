import Foundation

/// Lightweight capture metadata (no image retained in memory)
nonisolated struct PendingCapture: Identifiable, Sendable {
    let id = UUID()
    let timestamp: Date
    let windowSnapshots: [WindowSnapshot]
}

/// A snapshot of a single window's state at capture time
nonisolated struct WindowSnapshot: Identifiable, Sendable {
    let id = UUID()
    let appName: String
    let windowTitle: String
    let ocrTextContent: String  // Pre-joined OCR text
    let textCount: Int
    /// When the screen was captured (events are stamped with this, not the compile time)
    let capturedAt: Date

    /// Key used for deduplication (app + title)
    var deduplicationKey: String {
        "\(appName)_\(windowTitle)"
    }

    /// Hash of the window identity plus the start of its visible text,
    /// used to detect identical screen contents across captures.
    var contentHash: Int {
        var hasher = Hasher()
        hasher.combine(deduplicationKey)
        hasher.combine(ocrTextContent.prefix(200))
        return hasher.finalize()
    }
}

/// Pure functions that turn raw captures into a compact list of window states.
/// Kept separate from `ActivityManager` so they can be unit tested.
nonisolated enum CaptureCompiler {
    /// Minimum Jaccard word overlap for two windows of the same app to be merged.
    static let mergeSimilarityThreshold = 0.4

    /// Deduplicate window snapshots with dwell-time filtering.
    /// Windows seen in fewer than `minDwellCount` captures are treated as transient tab switches.
    /// For each remaining window, the latest distinct snapshot is kept.
    static func deduplicate(_ captures: [PendingCapture], minDwellCount: Int) -> [WindowSnapshot] {
        var appearanceCount: [String: Int] = [:]
        var latestByKey: [String: WindowSnapshot] = [:]
        var seenContentHashes: Set<Int> = []

        for capture in captures.sorted(by: { $0.timestamp < $1.timestamp }) {
            for snapshot in capture.windowSnapshots {
                let key = snapshot.deduplicationKey
                appearanceCount[key, default: 0] += 1

                // Identical content already seen for this window: nothing new to record
                guard seenContentHashes.insert(snapshot.contentHash).inserted else { continue }
                latestByKey[key] = snapshot
            }
        }

        return latestByKey
            .filter { (appearanceCount[$0.key] ?? 0) >= minDwellCount }
            .map(\.value)
            .sorted { $0.capturedAt < $1.capturedAt }
    }

    /// Merge windows from the same app whose text is highly similar
    /// (e.g. several browser tabs about the same topic).
    static func mergeSimilar(_ windows: [WindowSnapshot]) -> [WindowSnapshot] {
        guard windows.count > 1 else { return windows }

        var result: [WindowSnapshot] = []
        let byApp = Dictionary(grouping: windows, by: \.appName)

        for appWindows in byApp.values {
            guard appWindows.count > 1 else {
                result.append(contentsOf: appWindows)
                continue
            }

            let words = appWindows.map { extractWords(from: $0.ocrTextContent) }
            var merged = Array(repeating: false, count: appWindows.count)

            for i in appWindows.indices where !merged[i] {
                merged[i] = true
                var cluster = [i]

                if words[i].count >= 3 {
                    for j in (i + 1)..<appWindows.count where !merged[j] && words[j].count >= 3 {
                        if jaccardSimilarity(words[i], words[j]) > mergeSimilarityThreshold {
                            cluster.append(j)
                            merged[j] = true
                        }
                    }
                }

                let clusterWindows = cluster.map { appWindows[$0] }
                if clusterWindows.count == 1 {
                    result.append(clusterWindows[0])
                } else {
                    let bestTitle = clusterWindows.max { $0.windowTitle.count < $1.windowTitle.count }?.windowTitle ?? ""
                    result.append(WindowSnapshot(
                        appName: clusterWindows[0].appName,
                        windowTitle: bestTitle,
                        ocrTextContent: clusterWindows.map(\.ocrTextContent).joined(separator: "\n---\n"),
                        textCount: clusterWindows.reduce(0) { $0 + $1.textCount },
                        capturedAt: clusterWindows.map(\.capturedAt).max() ?? Date()
                    ))
                }
            }
        }

        return result.sorted { $0.capturedAt < $1.capturedAt }
    }

    /// Significant lowercase words (3+ characters) for similarity comparison
    static func extractWords(from text: String) -> Set<String> {
        Set(text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 2 })
    }

    /// Jaccard similarity: |intersection| / |union|
    static func jaccardSimilarity(_ a: Set<String>, _ b: Set<String>) -> Double {
        let union = a.union(b).count
        guard union > 0 else { return 0 }
        return Double(a.intersection(b).count) / Double(union)
    }
}

extension WindowSnapshot {
    /// The same snapshot with sensitive text (emails, card numbers, keys…) replaced by placeholders.
    nonisolated var redacted: WindowSnapshot {
        WindowSnapshot(
            appName: appName,
            windowTitle: SensitiveTextRedactor.redact(windowTitle),
            ocrTextContent: SensitiveTextRedactor.redact(ocrTextContent),
            textCount: textCount,
            capturedAt: capturedAt
        )
    }
}
