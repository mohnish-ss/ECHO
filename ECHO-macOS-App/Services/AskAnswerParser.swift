import Foundation

/// Splits an Ask ECHO reply in the "Answer: / Evidence: / Limitations:" format into parts.
nonisolated enum AskAnswerParser {
    struct ParsedAnswer: Equatable {
        var answer: String
        var evidence: [String]
        var limitations: String?
    }

    private enum Section { case answer, evidence, limitations }

    /// Returns nil when the reply has no "Answer:" section, so the caller can show it as-is.
    /// Missing Evidence or Limitations sections are fine. Markdown bold around labels is ignored.
    static func parse(_ text: String) -> ParsedAnswer? {
        var answerLines: [String] = []
        var evidence: [String] = []
        var limitationLines: [String] = []
        var current: Section?
        var sawAnswer = false

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            let plain = line.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)

            if let rest = value(after: "answer:", in: plain) {
                current = .answer
                sawAnswer = true
                if !rest.isEmpty { answerLines.append(rest) }
                continue
            }
            if let rest = value(after: "evidence:", in: plain) {
                current = .evidence
                if !rest.isEmpty { evidence.append(stripBullet(rest)) }
                continue
            }
            if let rest = value(after: "limitations:", in: plain) {
                current = .limitations
                if !rest.isEmpty { limitationLines.append(rest) }
                continue
            }
            guard !plain.isEmpty else { continue }

            switch current {
            case .answer: answerLines.append(line)
            case .evidence: evidence.append(stripBullet(line))
            case .limitations: limitationLines.append(line)
            case nil: answerLines.append(line) // text before any label belongs to the answer
            }
        }

        let answer = answerLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard sawAnswer, !answer.isEmpty else { return nil }

        let limitations = limitationLines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return ParsedAnswer(
            answer: answer,
            evidence: evidence.filter { !$0.isEmpty },
            limitations: limitations.isEmpty ? nil : limitations
        )
    }

    private static func value(after label: String, in line: String) -> String? {
        guard line.lowercased().hasPrefix(label) else { return nil }
        return String(line.dropFirst(label.count)).trimmingCharacters(in: .whitespaces)
    }

    private static func stripBullet(_ line: String) -> String {
        var result = line.trimmingCharacters(in: .whitespaces)
        for bullet in ["- ", "• ", "* ", "-", "•"] where result.hasPrefix(bullet) {
            result = String(result.dropFirst(bullet.count))
            break
        }
        return result.trimmingCharacters(in: .whitespaces)
    }
}
