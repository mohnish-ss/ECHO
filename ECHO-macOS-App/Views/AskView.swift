import SwiftUI
import SwiftData

// MARK: - Chat Message Model

struct ChatMessage: Identifiable, Codable {
    let id: UUID
    let content: String
    let isUser: Bool
    let timestamp: Date
    
    init(id: UUID = UUID(), content: String, isUser: Bool, timestamp: Date = Date()) {
        self.id = id
        self.content = content
        self.isUser = isUser
        self.timestamp = timestamp
    }
}

struct AskView: View {
    @Bindable var activityManager: ActivityManager

    /// Starter questions, shown as cards before the first message and as chips after it
    private static let suggestions: [(icon: String, label: String, query: String)] = [
        ("clock", "How many hours did I work today?", "How many hours did I work today?"),
        ("folder", "What projects did I work on?", "What projects did I work on today?"),
        ("chart.bar.xaxis", "Summarize my productivity", "Summarize my productivity today"),
    ]
    @State private var llmService = NativeLLMService()
    @State private var query: String = ""
    @State private var messages: [ChatMessage] = []
    @State private var isLoading = false
    @State private var llmAvailable = true
    /// The in-flight question, kept so the stop button can cancel it
    @State private var queryTask: Task<Void, Never>?
    @Environment(\.modelContext) private var modelContext
    
    var body: some View {
        Group {
            if messages.isEmpty {
                centeredView
            } else {
                chatView
            }
        }
        .animation(.easeInOut(duration: 0.3), value: messages.isEmpty)
        .task {
            llmAvailable = await llmService.checkConnection()
            loadMessages()
            await llmService.preloadModel()
        }
    }
    
    // MARK: - Centered View (Original Design)
    
    private var centeredView: some View {
        VStack(spacing: 30) {
            Spacer()
            
            // Connection warning (if needed)
            if !llmAvailable {
                connectionWarning
                    .padding(.horizontal)
            }
            
            VStack(spacing: 16) {
                Text("Ask ECHO")
                    .font(.largeTitle)
                    .fontWeight(.bold)
                
                Text("Query your activity data using natural language")
                    .foregroundStyle(.secondary)
                
                Spacer().frame(height: 20)
                
                // Sparkles icon
                Image(systemName: "sparkles")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 40, height: 40)
                    .foregroundStyle(.cyan)
                
                Spacer().frame(height: 20)
                
                Text("What would you like to know?")
                    .font(.title2)
                    .fontWeight(.semibold)
                
                Text("Ask questions about your work activity, productivity\npatterns, or time allocation")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            
            Spacer().frame(height: 40)
            
            // Suggested questions
            VStack(spacing: 16) {
                ForEach(Self.suggestions, id: \.label) { suggestion in
                    SuggestedQuestionCard(icon: suggestion.icon, text: suggestion.label, iconColor: .blue) {
                        ask(suggestion.query)
                    }
                }
            }
            .frame(maxWidth: 600)
            .padding(.horizontal)
            
            Spacer()
            
            // Input area
            inputArea
                .padding(.horizontal)
                .padding(.bottom, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    // MARK: - Chat View
    
    private var chatView: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Button(action: {
                    withAnimation(.easeInOut(duration: 0.3)) {
                        // Clear messages to return to centered view
                        queryTask?.cancel()
                        messages.removeAll()
                        ChatHistoryStore.clear()
                    }
                }) {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.left")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                        
                        // Sparkles in header
                        Image(systemName: "sparkles")
                            .foregroundStyle(.cyan)
                        
                        Text("Ask ECHO")
                            .fontWeight(.semibold)
                    }
                    .foregroundStyle(.primary)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                
                Spacer()
                
                HStack(spacing: 6) {
                    Circle()
                        .fill(llmAvailable ? Color.green : Color.orange)
                        .frame(width: 6, height: 6)
                    Text(llmAvailable ? "Native model ready" : "Model unavailable")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
            .background(Color.cardBackground.opacity(0.5))
            
            Divider()
            
            // Messages
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 16) {
                        ForEach(groupedMessagesByDay(), id: \.date) { group in
                            // Date header
                            Text(formatDateHeader(group.date))
                                .font(.caption)
                                .fontWeight(.semibold)
                                .foregroundStyle(.secondary)
                                .padding(.top, 8)
                            
                            // Messages for this day
                            ForEach(group.messages) { message in
                                MessageBubble(message: message)
                                    .id(message.id)
                            }
                        }
                        
                        if isLoading {
                            HStack(alignment: .bottom, spacing: 12) {
                                Image(systemName: "sparkles")
                                    .font(.subheadline)
                                    .foregroundStyle(.cyan)
                                    .frame(width: 28, height: 28)
                                    .background(
                                        Circle()
                                            .fill(Color.cyan.opacity(0.1))
                                    )

                                ThinkingWaveLoader()
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .background(
                                        RoundedRectangle(cornerRadius: 18)
                                            .fill(Color.cardBackground)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 18)
                                                    .stroke(Color.subtleBorder, lineWidth: 1)
                                            )
                                    )
                                    .accessibilityLabel("Thinking")

                                Spacer()
                            }
                            .padding(.horizontal)
                        }
                    }
                    .padding()
                }
                .onChange(of: messages.count) { _, _ in
                    if let lastMessage = messages.last {
                        withAnimation {
                            proxy.scrollTo(lastMessage.id, anchor: .bottom)
                        }
                    }
                }
            }
            
            Divider()

            // Suggested questions stay one click away
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.suggestions, id: \.label) { suggestion in
                        Button {
                            ask(suggestion.query)
                        } label: {
                            Label(suggestion.label, systemImage: suggestion.icon)
                                .font(.caption)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Color.cardBackground))
                                .overlay(Capsule().stroke(Color.subtleBorder, lineWidth: 1))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(isLoading || !llmAvailable)
                    }
                }
                .padding(.horizontal)
            }
            .padding(.top, 10)

            // Input area
            inputArea
                .padding()
        }
    }
    
    // MARK: - Shared Components
    
    private var connectionWarning: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.caption)
            Text("Native model unavailable. Retry to check again.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Retry") {
                Task {
                    llmAvailable = await llmService.checkConnection()
                }
            }
            .buttonStyle(.plain)
            .font(.caption)
            .foregroundStyle(.blue)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.1))
        .cornerRadius(8)
    }
    
    private var inputArea: some View {
        HStack(spacing: 12) {
            TextField("Ask about your activity...", text: $query, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...4)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.cardBackground)
                .cornerRadius(20)
                .disabled(isLoading || !llmAvailable)
                .onSubmit {
                    send()
                }
            
            Button(action: {
                if isLoading {
                    queryTask?.cancel()
                } else {
                    send()
                }
            }) {
                Image(systemName: isLoading ? "stop.circle.fill" : "arrow.up.circle.fill")
                    .font(.title2)
                    .foregroundStyle(isLoading || (llmAvailable && !query.isEmpty) ? Color.blue : Color.gray)
            }
            .buttonStyle(.plain)
            .help(isLoading ? "Stop" : "Send")
            .disabled(!isLoading && (query.isEmpty || !llmAvailable))
        }
    }
    
    // MARK: - Functions
    
    private func ask(_ question: String) {
        guard !isLoading else { return }
        query = question
        send()
    }

    private func send() {
        guard queryTask == nil else { return }
        queryTask = Task {
            await sendMessage()
            queryTask = nil
        }
    }
    
    private func sendMessage() async {
        let currentQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !currentQuery.isEmpty, !isLoading else { return }
        
        // Earlier exchanges (before this question) so follow-ups have context
        let history = recentTurns(limit: 2)
        
        messages.append(ChatMessage(content: currentQuery, isUser: true))
        saveMessages()
        
        query = ""
        isLoading = true
        defer { isLoading = false }
        
        do {
            await activityManager.prepareActivityContextForQuery()
            try Task.checkCancellation()

            let contextEvents = fetchContextEvents()
            let response = try await llmService.queryEvents(currentQuery, events: contextEvents, history: history)
            try Task.checkCancellation()

            let cleanedResponse = response.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            messages.append(ChatMessage(content: cleanedResponse, isUser: false))
        } catch is CancellationError {
            messages.append(ChatMessage(content: "Stopped.", isUser: false))
        } catch {
            messages.append(ChatMessage(
                content: "Sorry, I encountered an error: \(error.localizedDescription)",
                isUser: false
            ))
        }
        saveMessages()
    }
    
    /// The last `limit` question/answer pairs, oldest first
    private func recentTurns(limit: Int) -> [NativeLLMService.ChatTurn] {
        var turns: [NativeLLMService.ChatTurn] = []
        var index = messages.count - 1
        while index > 0 && turns.count < limit {
            let answer = messages[index]
            let question = messages[index - 1]
            if !answer.isUser && question.isUser && answer.content != "Stopped." {
                turns.insert(.init(question: question.content, answer: answer.content), at: 0)
                index -= 2
            } else {
                index -= 1
            }
        }
        return turns
    }
    
    /// Up to 150 of the most recent events from the last 7 days
    private func fetchContextEvents() -> [Event] {
        let calendar = Calendar.current
        let startDate = calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: Date())) ?? Date.distantPast
        
        var descriptor = FetchDescriptor<Event>(
            predicate: #Predicate { $0.timestamp >= startDate },
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
        )
        descriptor.fetchLimit = 150
        
        do {
            return try modelContext.fetch(descriptor)
        } catch {
            print("Failed to fetch context events: \(error)")
            return activityManager.events
        }
    }
    
    
    // MARK: - Helper Functions
    
    struct MessageGroup {
        let date: Date
        let messages: [ChatMessage]
    }
    
    private func groupedMessagesByDay() -> [MessageGroup] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: messages) { message in
            calendar.startOfDay(for: message.timestamp)
        }
        
        return grouped.map { MessageGroup(date: $0.key, messages: $0.value) }
            .sorted { $0.date < $1.date }
    }
    
    private func formatDateHeader(_ date: Date) -> String {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let messageDate = calendar.startOfDay(for: date)
        
        if messageDate == today {
            return "Today"
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
                  messageDate == yesterday {
            return "Yesterday"
        } else {
            let formatter = DateFormatter()
            formatter.dateStyle = .long
            formatter.timeStyle = .none
            return formatter.string(from: date)
        }
    }
    
    private func saveMessages() {
        ChatHistoryStore.save(messages)
    }
    
    private func loadMessages() {
        messages = ChatHistoryStore.load()
    }
}

// MARK: - Thinking Loader

struct ThinkingWaveLoader: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let dotCount = 3
    private let dotSize: CGFloat = 6
    private let dotSpacing: CGFloat = 7
    private let maxLift: CGFloat = 10
    private let cycleDuration: TimeInterval = 1.2
    private let dotStagger: TimeInterval = 0.12

    private var loaderWidth: CGFloat {
        CGFloat(dotCount) * dotSize + CGFloat(dotCount - 1) * dotSpacing
    }

    private var loaderHeight: CGFloat {
        maxLift + dotSize
    }

    var body: some View {
        SwiftUI.TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
            HStack(spacing: dotSpacing) {
                ForEach(0..<dotCount, id: \.self) { index in
                    Circle()
                        .fill(Color.cyan)
                        .frame(width: dotSize, height: dotSize)
                        .offset(y: -lift(for: index, at: timeline.date))
                }
            }
            .frame(width: loaderWidth, height: loaderHeight, alignment: .bottom)
        }
        .frame(width: loaderWidth, height: loaderHeight)
        .accessibilityElement(children: .ignore)
    }

    private func lift(for index: Int, at date: Date) -> CGFloat {
        guard !reduceMotion else { return 0 }

        let elapsed = date.timeIntervalSinceReferenceDate
        let shifted = elapsed - Double(index) * dotStagger
        let cyclePosition = shifted - floor(shifted / cycleDuration) * cycleDuration
        let progress = cyclePosition / cycleDuration
        let activeDuration = 0.62

        guard progress < activeDuration else { return 0 }

        let localProgress = progress / activeDuration
        return CGFloat(sin(localProgress * .pi)) * maxLift
    }
}

// MARK: - Message Bubble

struct MessageBubble: View {
    let message: ChatMessage
    
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if !message.isUser {
                // AI avatar
                Image(systemName: "sparkles")
                    .font(.subheadline)
                    .foregroundStyle(.cyan)
                    .frame(width: 28, height: 28)
                    .background(
                        Circle()
                            .fill(Color.cyan.opacity(0.1))
                    )
                    .padding(.top, 4)
            }
            
            VStack(alignment: message.isUser ? .trailing : .leading, spacing: 6) {
                // Render markdown for AI responses, plain text for user
                if message.isUser {
                    Text(message.content)
                        .font(.body)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 18)
                                .fill(Color.blue.opacity(0.6))
                        )
                        .foregroundStyle(.white)
                        .textSelection(.enabled)
                } else if let parsed = AskAnswerParser.parse(message.content) {
                    StructuredAnswerView(parsed: parsed, markdown: parseMarkdown)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 18)
                                .fill(Color.cardBackground)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 18)
                                        .stroke(Color.subtleBorder, lineWidth: 1)
                                )
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    // AI response with markdown support
                    Text(parseMarkdown(message.content))
                        .font(.body)
                        .lineSpacing(4)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 18)
                                .fill(Color.cardBackground)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 18)
                                        .stroke(Color.subtleBorder, lineWidth: 1)
                                )
                        )
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                
                Text(message.timestamp, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, message.isUser ? 16 : 4)
            }
            .frame(maxWidth: .infinity, alignment: message.isUser ? .trailing : .leading)
            
            if message.isUser {
                Spacer(minLength: 0)
            }
        }
    }
    
    // Parse markdown to AttributedString
    private func parseMarkdown(_ text: String) -> AttributedString {
        do {
            var attributedString = try AttributedString(markdown: text, options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace))
            
            // Customize the appearance
            for run in attributedString.runs {
                if run.inlinePresentationIntent == .stronglyEmphasized {
                    attributedString[run.range].foregroundColor = .primary
                    attributedString[run.range].font = .body.weight(.semibold)
                }
            }
            
            return attributedString
        } catch {
            // Fallback to plain text if markdown parsing fails
            return AttributedString(text)
        }
    }
}

// MARK: - Structured Answer

/// An answer in the "Answer / Evidence / Limitations" format: the answer first,
/// the evidence folded away, and limitations as a footnote.
struct StructuredAnswerView: View {
    let parsed: AskAnswerParser.ParsedAnswer
    let markdown: (String) -> AttributedString
    @State private var showEvidence = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(markdown(parsed.answer))
                .font(.body)
                .lineSpacing(4)
                .foregroundStyle(.primary)
                .textSelection(.enabled)

            if !parsed.evidence.isEmpty {
                DisclosureGroup(isExpanded: $showEvidence) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(parsed.evidence.indices, id: \.self) { index in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("•")
                                Text(markdown(parsed.evidence[index]))
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(Color.mutedGray)
                    .padding(.top, 6)
                } label: {
                    Text("Evidence (\(parsed.evidence.count))")
                        .font(.callout)
                        .fontWeight(.medium)
                        .foregroundStyle(Color.mutedGray)
                }
            }

            if let limitations = parsed.limitations {
                Label(limitations, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(Color.mutedGray)
            }
        }
    }
}

// MARK: - Suggested Question Card

struct SuggestedQuestionCard: View {
    let icon: String
    let text: String
    let iconColor: Color
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(iconColor)
                    .frame(width: 24)
                
                Text(text)
                    .font(.body)
                    .foregroundStyle(.primary)
                
                Spacer()
                
                Image(systemName: "arrow.right")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .background(Color.cardBackground)
            .cornerRadius(16)
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.subtleBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}
