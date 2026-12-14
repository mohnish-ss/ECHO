import SwiftUI
import SwiftData

struct TimelineView: View {
    @Bindable var activityManager: ActivityManager
    @State private var selectedDate = Date()
    @State private var showDatePicker = false

    @Environment(\.modelContext) private var modelContext
    /// The selected day's events, oldest first
    @State private var events: [Event] = []

    private var isToday: Bool {
        Calendar.current.isDateInToday(selectedDate)
    }

    /// Work sessions for the day, newest first
    private var sessions: [SessionGrouper.Session] {
        let entries = events.enumerated().map { index, event in
            SessionGrouper.Entry(index: index, timestamp: event.timestamp, app: event.source,
                                 project: event.projectName, summary: event.text)
        }
        return SessionGrouper.group(entries, minimumDuration: activityManager.captureInterval).reversed()
    }

    private func fetchEvents() {
        let calendar = Calendar.current
        let startOfDay = calendar.startOfDay(for: selectedDate)
        guard let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) else { return }

        let descriptor = FetchDescriptor<Event>(
            predicate: #Predicate { $0.timestamp >= startOfDay && $0.timestamp < endOfDay },
            sortBy: [SortDescriptor(\.timestamp)]
        )
        do {
            events = try modelContext.fetch(descriptor)
        } catch {
            print("Failed to fetch events: \(error)")
        }
    }

    private func moveDay(by days: Int) {
        selectedDate = Calendar.current.date(byAdding: .day, value: days, to: selectedDate) ?? selectedDate
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            // Header
            VStack(alignment: .leading, spacing: 8) {
                Text("Timeline")
                    .font(.largeTitle)
                    .fontWeight(.bold)
                    .foregroundStyle(.white)
                Text("Your day as work sessions")
                    .font(.subheadline)
                    .foregroundStyle(Color.mutedGray)
            }

            // Date navigation
            HStack(spacing: 8) {
                Button {
                    showDatePicker.toggle()
                } label: {
                    Label(selectedDate.formatted(date: .long, time: .omitted), systemImage: "calendar")
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color.cardBackground)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(Color.subtleBorder, lineWidth: 1)
                                )
                        }
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showDatePicker) {
                    DatePicker("Select Date", selection: $selectedDate, in: ...Date(), displayedComponents: [.date])
                        .datePickerStyle(.graphical)
                        .padding()
                }

                DayArrowButton(systemImage: "chevron.left", help: "Previous day (⌘[)") { moveDay(by: -1) }
                    .keyboardShortcut("[", modifiers: .command)

                DayArrowButton(systemImage: "chevron.right", help: "Next day (⌘])") { moveDay(by: 1) }
                    .keyboardShortcut("]", modifiers: .command)
                    .disabled(isToday)

                if !isToday {
                    Button("Today") { selectedDate = Date() }
                        .buttonStyle(.plain)
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundStyle(.blue)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 28)
                        .contentShape(Rectangle())
                }

                Spacer()

                if !events.isEmpty {
                    Text("\(DisplayFormat.count(sessions.count, "session")) · \(DisplayFormat.count(events.count, "event"))")
                        .font(.subheadline)
                        .foregroundStyle(Color.mutedGray)
                }
            }

            // Sessions
            ScrollView {
                if events.isEmpty {
                    if isToday {
                        NoActivityTodayView(activityManager: activityManager)
                    } else {
                        EmptyStateView(
                            icon: "calendar.badge.clock",
                            title: "No activity this day",
                            message: "Nothing was recorded on \(selectedDate.formatted(date: .long, time: .omitted))."
                        )
                    }
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(sessions) { session in
                            SessionRow(session: session, events: events)
                        }
                    }
                    .padding(.top, 4)
                }
            }
        }
        .padding(30)
        .background(Color.contentBackground)
        .onAppear { fetchEvents() }
        .onChange(of: selectedDate) { fetchEvents() }
        .onChange(of: activityManager.events) {
            if isToday { fetchEvents() }
        }
    }
}

/// A previous/next day arrow with a hit area big enough to click comfortably.
private struct DayArrowButton: View {
    let systemImage: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.cardBackground)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.subtleBorder, lineWidth: 1))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// One work session: time range, app, project and what was done, expandable to its events.
struct SessionRow: View {
    let session: SessionGrouper.Session
    let events: [Event]
    @State private var isExpanded = false

    private var color: Color { Self.color(forEventType: ActivityManager.determineEventType(for: session.app)) }

    private var timeRange: String {
        let start = session.start.formatted(date: .omitted, time: .shortened)
        guard session.end.timeIntervalSince(session.start) >= 60 else { return start }
        return "\(session.start.formatted(.dateTime.hour().minute()))–\(session.end.formatted(date: .omitted, time: .shortened))"
    }

    var body: some View {
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color)
                .frame(width: 4)

            VStack(alignment: .leading, spacing: 10) {
                Button {
                    // Single-event sessions have nothing to expand. (Not `.disabled`, which dims the row.)
                    guard session.entries.count > 1 else { return }
                    withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(session.app)
                            .font(.headline)
                            .foregroundStyle(.white)
                        if let project = session.project, !project.isEmpty {
                            Label(project, systemImage: "folder.fill")
                                .font(.caption)
                                .fontWeight(.medium)
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.blue.opacity(0.12))
                                .foregroundStyle(.blue)
                                .clipShape(Capsule())
                        }
                        Spacer()
                        Text("\(timeRange) · \(DisplayFormat.duration(session.duration))")
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(Color.mutedGray)
                        if session.entries.count > 1 {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.mutedGray)
                                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(session.entries.count > 1 ? (isExpanded ? "Hide events" : "Show events") : "")

                if isExpanded {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(session.entries, id: \.index) { entry in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(entry.timestamp.formatted(date: .omitted, time: .shortened))
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(Color.mutedGray)
                                    .frame(width: 70, alignment: .leading)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.summary)
                                        .font(.subheadline)
                                        .foregroundStyle(.white.opacity(0.9))
                                    if let window = events[safe: entry.index]?.windowName, !window.isEmpty, window != entry.summary {
                                        Text(window)
                                            .font(.caption)
                                            .foregroundStyle(Color.mutedGray)
                                            .lineLimit(1)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.top, 2)
                } else {
                    ForEach(session.summaries.prefix(3), id: \.self) { summary in
                        Text(summary)
                            .font(.subheadline)
                            .foregroundStyle(Color.mutedGray)
                            .lineLimit(2)
                    }
                    if session.summaries.count > 3 {
                        Text("+\(session.summaries.count - 3) more")
                            .font(.caption)
                            .foregroundStyle(Color.mutedGray)
                    }
                }
            }
            .padding(16)
        }
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.subtleBorder, lineWidth: 1)
                )
        )
    }

    static func color(forEventType type: String) -> Color {
        switch type {
        case "coding": return .blue
        case "browsing": return .green
        case "communication": return .red
        case "design", "writing": return .purple
        case "entertainment": return .orange
        default: return .gray
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
