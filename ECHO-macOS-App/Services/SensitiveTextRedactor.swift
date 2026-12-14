import Foundation

/// Removes personal and secret-looking text from screen captures before ECHO stores it
/// or sends it to the on-device model. Matches are replaced with placeholders such as [EMAIL].
nonisolated enum SensitiveTextRedactor {
    private struct Rule {
        let regex: NSRegularExpression
        let template: String
        init(_ pattern: String, _ template: String, options: NSRegularExpression.Options = []) {
            // Patterns are constants; a typo should fail loudly in tests, not silently skip redaction
            regex = try! NSRegularExpression(pattern: pattern, options: options)
            self.template = template
        }
    }

    /// Applied in order: specific formats first, then generic secrets, then contact details.
    private static let rules: [Rule] = [
        // "password: hunter2", "API key = abc", "token: …" keep the label, drop the value
        Rule(#"\b(password|passwd|pwd|passcode|pin|secret|api[ _-]?key|access[ _-]?key|auth[ _-]?token|token)(\s*[:=]\s*)\S+"#,
             "$1$2[REDACTED]", options: .caseInsensitive),
        // JSON Web Tokens
        Rule(#"\beyJ[A-Za-z0-9_-]{5,}\.[A-Za-z0-9_-]{5,}\.[A-Za-z0-9_-]{5,}"#, "[TOKEN]"),
        // Well-known API key formats
        Rule(#"\b(sk-(proj-|ant-)?[A-Za-z0-9_-]{16,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|xox[abposr]-[A-Za-z0-9-]{10,}|AIza[0-9A-Za-z_-]{35}|hf_[A-Za-z0-9]{20,})"#,
             "[API_KEY]"),
        // Emails
        Rule(#"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, "[EMAIL]", options: .caseInsensitive),
        // Long hex strings (keys, hashes) and long base64-looking strings with mixed character classes
        Rule(#"\b[0-9a-fA-F]{32,}\b"#, "[SECRET]"),
        Rule(#"(?<![A-Za-z0-9+/])(?=[A-Za-z0-9+/_-]*[0-9])(?=[A-Za-z0-9+/_-]*[a-z])(?=[A-Za-z0-9+/_-]*[A-Z])[A-Za-z0-9+/_-]{40,}={0,2}"#, "[SECRET]"),
        // US Social Security numbers
        Rule(#"\b\d{3}-\d{2}-\d{4}\b"#, "[SSN]"),
    ]

    /// 13–19 digits, optionally grouped with spaces or dashes; only Luhn-valid ones are redacted.
    private static let cardCandidate = try! NSRegularExpression(pattern: #"\b\d(?:[ -]?\d){12,18}\b"#)

    /// Phone numbers like (613) 555-0199, 613-555-0199, +1 613 555 0199.
    private static let phone = Rule(#"(?<!\d)(\+?\d{1,2}[ .-]?)?\(?\d{3}\)?[ .-]\d{3}[ .-]\d{4}(?!\d)"#, "[PHONE]")

    static func redact(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var result = redactCards(in: text)
        for rule in rules + [phone] {
            let range = NSRange(result.startIndex..., in: result)
            result = rule.regex.stringByReplacingMatches(in: result, range: range, withTemplate: rule.template)
        }
        return result
    }

    private static func redactCards(in text: String) -> String {
        let ns = text as NSString
        var result = text
        // Replace from the end so earlier ranges stay valid
        for match in cardCandidate.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let candidate = ns.substring(with: match.range)
            let digits = candidate.compactMap(\.wholeNumberValue)
            guard (13...19).contains(digits.count), luhnValid(digits),
                  let range = Range(match.range, in: result) else { continue }
            result.replaceSubrange(range, with: "[CARD]")
        }
        return result
    }

    static func luhnValid(_ digits: [Int]) -> Bool {
        var sum = 0
        for (offset, digit) in digits.reversed().enumerated() {
            if offset % 2 == 1 {
                let doubled = digit * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            } else {
                sum += digit
            }
        }
        return !digits.isEmpty && sum % 10 == 0
    }
}
