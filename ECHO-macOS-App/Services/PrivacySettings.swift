import Foundation

/// User-controlled privacy settings, stored in UserDefaults.
enum PrivacySettings {
    static let excludedAppsKey = "excludedApps"
    static let retentionDaysKey = "retentionDays"

    /// Apps hidden from every capture by default (password managers, system settings, etc.)
    static let defaultExcludedApps = [
        "1Password", "Bitwarden", "Keychain Access", "Passwords",
        "System Settings", "Authenticator", "Authy"
    ]

    /// Retention choices offered in Settings, in days. 0 means keep forever.
    static let retentionOptions = [7, 30, 90, 365, 0]
    static let defaultRetentionDays = 30

    /// Newline-separated list as edited in Settings.
    static var excludedAppsText: String {
        get { UserDefaults.standard.string(forKey: excludedAppsKey) ?? defaultExcludedApps.joined(separator: "\n") }
        set { UserDefaults.standard.set(newValue, forKey: excludedAppsKey) }
    }

    /// Parsed, lowercased app names to exclude from capture.
    static var excludedApps: Set<String> {
        Set(excludedAppsText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty })
    }

    /// How many days of events to keep. 0 = forever.
    static var retentionDays: Int {
        get {
            UserDefaults.standard.object(forKey: retentionDaysKey) == nil
                ? defaultRetentionDays
                : UserDefaults.standard.integer(forKey: retentionDaysKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: retentionDaysKey) }
    }
}

/// Ask ECHO chat history, kept in a file in Application Support instead of UserDefaults.
enum ChatHistoryStore {
    private static var fileURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let folder = base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "ECHO", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("chat-history.json")
    }

    /// Most messages kept on disk; older ones are dropped.
    static let maxStoredMessages = 200

    static func load() -> [ChatMessage] {
        migrateFromUserDefaultsIfNeeded()
        guard let url = fileURL, let stored = try? Data(contentsOf: url) else { return [] }
        // Files from older builds are plain JSON; TextVault passes those through unchanged
        let data: Data?
        if stored.starts(with: TextVault.fileMagic) {
            data = TextVault.appKey.flatMap { TextVault.decrypt(stored, key: $0) }
        } else {
            data = stored
        }
        guard let data else { return [] }
        return (try? JSONDecoder().decode([ChatMessage].self, from: data)) ?? []
    }

    /// Saved encrypted when the Keychain key is available, and kept out of backups
    /// (the key never leaves this Mac, so a backup copy couldn't be read anyway).
    static func save(_ messages: [ChatMessage]) {
        guard var url = fileURL else { return }
        let trimmed = Array(messages.suffix(maxStoredMessages))
        guard let json = try? JSONEncoder().encode(trimmed) else { return }
        let data = TextVault.appKey.flatMap { TextVault.encrypt(json, key: $0) } ?? json
        try? data.write(to: url, options: .atomic)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: legacyDefaultsKey)
        guard let url = fileURL else { return }
        try? FileManager.default.removeItem(at: url)
    }

    // Older builds stored chat history in UserDefaults under this key.
    private static let legacyDefaultsKey = "askViewMessages"

    private static func migrateFromUserDefaultsIfNeeded() {
        guard let data = UserDefaults.standard.data(forKey: legacyDefaultsKey) else { return }
        if let messages = try? JSONDecoder().decode([ChatMessage].self, from: data), !messages.isEmpty {
            save(messages)
        }
        UserDefaults.standard.removeObject(forKey: legacyDefaultsKey)
    }
}
