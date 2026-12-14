import SwiftUI

struct DashboardView: View {
    @Bindable var activityManager: ActivityManager
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                // Header
                VStack(alignment: .leading, spacing: 10) {
                    Text("Today's Summary")
                        .font(.largeTitle)
                        .fontWeight(.bold)
                        .foregroundStyle(.white)
                    
                    Group {
                        if activityManager.stats.events > 0 {
                            Text("You've been active for **\(ActivityStats.formatHours(activityManager.stats.hours))** across \(DisplayFormat.count(activityManager.stats.apps, "app")) and \(DisplayFormat.count(activityManager.stats.projects, "project")), with \(DisplayFormat.count(activityManager.stats.events, "event")) recorded.")
                        } else {
                            Text("No activity recorded yet for today.")
                        }
                    }
                    .font(.body)
                    .foregroundStyle(Color.mutedGray)
                    .lineSpacing(4)
                }
                
                // Stats Grid
                HStack(spacing: 16) {
                    StatCard(value: ActivityStats.formatHours(activityManager.stats.hours), label: "Active")
                    StatCard(value: DisplayFormat.count(activityManager.stats.projects, "Project"), label: "Worked on")
                    StatCard(value: DisplayFormat.count(activityManager.stats.apps, "App"), label: "Used")
                }

                DayBreakdownBar(events: activityManager.events)
                
                // Activity Timeline
                VStack(alignment: .leading, spacing: 24) {
                    Text("Recent Activity")
                        .font(.title3)
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                    
                    if activityManager.events.isEmpty {
                        NoActivityTodayView(activityManager: activityManager)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(activityManager.events.reversed().prefix(50)) { event in
                                TimelineRow(event: event)
                            }
                        }
                    }
                }
            }
            .padding(40)
        }
        .background(Color.contentBackground)
    }
}

struct StatCard: View {
    let value: String
    let label: String
    
    var body: some View {
        VStack(spacing: 8) {
            Text(value)
                .font(.title3)
                .fontWeight(.bold)
                .foregroundStyle(.white)
            Text(label)
                .font(.footnote)
                .foregroundStyle(Color.mutedGray)
                .textCase(.uppercase)
                .tracking(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .padding(.horizontal, 16)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Color.subtleBorder, lineWidth: 1)
                )
        )
    }
}

struct TimelineRow: View {
    let event: Event
    
    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            Text(event.timestamp.formatted(date: .omitted, time: .shortened))
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(Color.mutedGray)
                .frame(width: 65, alignment: .trailing)
                .padding(.top, 4)
            
            VStack(alignment: .leading, spacing: 6) {
                Text(event.type.replacingOccurrences(of: "_", with: " ").capitalized)
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .foregroundStyle(.white.opacity(0.9))
                Text(event.text)
                    .font(.caption)
                    .foregroundStyle(Color.mutedGray)
            }
            .padding(.leading, 12)
            .padding(.bottom, 30)
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(Color.blue.opacity(0.2))
                    .frame(width: 2)
            }
            .overlay(alignment: .topLeading) {
                Circle()
                    .fill(Color.blue)
                    .frame(width: 8, height: 8)
                    .shadow(color: .blue.opacity(0.5), radius: 4)
                    .offset(x: -3, y: 5)
            }
        }
    }
}

// MARK: - Your Day Bar

/// Today's active time per app as one stacked bar, top 5 apps plus "Other", with a legend.
struct DayBreakdownBar: View {
    let events: [Event]

    private static let palette: [Color] = [.blue, .green, .orange, .purple, .pink, .teal, .yellow, .indigo]

    static func color(for segment: DayBreakdown.Segment) -> Color {
        segment.isOther
            ? Color.gray.opacity(0.6)
            : palette[DayBreakdown.paletteIndex(for: segment.name, paletteSize: palette.count)]
    }

    private var segments: [DayBreakdown.Segment] {
        DayBreakdown.segments(from: ActivityStats.hoursByApp(events.map { (timestamp: $0.timestamp, app: $0.source) }))
    }

    var body: some View {
        let segments = segments
        let total = segments.reduce(0) { $0 + $1.hours }
        if total > 0 {
            VStack(alignment: .leading, spacing: 14) {
                Text("Your Day")
                    .font(.title3)
                    .fontWeight(.semibold)
                    .foregroundStyle(.white)

                GeometryReader { geo in
                    HStack(spacing: 2) {
                        ForEach(segments, id: \.name) { segment in
                            Rectangle()
                                .fill(Self.color(for: segment))
                                .frame(width: max(2, (geo.size.width - CGFloat(segments.count - 1) * 2) * segment.hours / total))
                                .help("\(segment.name): \(ActivityStats.formatHours(segment.hours))")
                        }
                    }
                }
                .frame(height: 14)
                .clipShape(Capsule())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(segments.map { "\($0.name) \(ActivityStats.formatHours($0.hours))" }.joined(separator: ", "))

                // Legend
                FlowLegend(items: segments.map { (Self.color(for: $0), $0.name, ActivityStats.formatHours($0.hours)) })
            }
            .padding(20)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(Color.cardBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16)
                            .stroke(Color.subtleBorder, lineWidth: 1)
                    )
            )
        }
    }
}

/// Legend entries that wrap onto as many rows as they need.
private struct FlowLegend: View {
    let items: [(Color, String, String)]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 8) {
            ForEach(items.indices, id: \.self) { index in
                let (color, name, duration) = items[index]
                HStack(spacing: 6) {
                    Circle().fill(color).frame(width: 8, height: 8)
                    Text(name)
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                    Text(duration)
                        .foregroundStyle(Color.mutedGray)
                        .monospacedDigit()
                }
                .font(.caption)
            }
        }
    }
}
