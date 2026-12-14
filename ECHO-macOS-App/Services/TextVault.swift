import Foundation
import CryptoKit
import Security

/// Encrypts screen text and chat history at rest with AES-GCM, using a 256-bit key kept in
/// the Keychain on this Mac only. Values written before encryption existed (no version marker)
/// are still read as plain text, so existing data keeps working.
nonisolated enum TextVault {
    /// Marks an encrypted string field: "enc:v1:" + base64(nonce ‖ ciphertext ‖ tag)
    static let stringPrefix = "enc:v1:"
    /// Marks an encrypted file: these bytes, then nonce ‖ ciphertext ‖ tag
    static let fileMagic = Data("ECHOENC1".utf8)

    // MARK: Strings

    static func encrypt(_ plaintext: String, key: SymmetricKey) -> String? {
        guard let sealed = try? AES.GCM.seal(Data(plaintext.utf8), using: key).combined else { return nil }
        return stringPrefix + sealed.base64EncodedString()
    }

    /// Plain text for a stored value. Unmarked values are legacy plain text and returned as-is.
    /// Marked values that can't be opened (for example the key was removed) return nil
    /// rather than showing ciphertext.
    static func decrypt(_ stored: String, key: SymmetricKey) -> String? {
        guard stored.hasPrefix(stringPrefix) else { return stored }
        guard let data = Data(base64Encoded: String(stored.dropFirst(stringPrefix.count))),
              let box = try? AES.GCM.SealedBox(combined: data),
              let opened = try? AES.GCM.open(box, using: key) else { return nil }
        return String(data: opened, encoding: .utf8)
    }

    // MARK: Files

    static func encrypt(_ data: Data, key: SymmetricKey) -> Data? {
        guard let sealed = try? AES.GCM.seal(data, using: key).combined else { return nil }
        return fileMagic + sealed
    }

    /// File contents without the marker are legacy plain data and returned as-is.
    static func decrypt(_ data: Data, key: SymmetricKey) -> Data? {
        guard data.starts(with: fileMagic) else { return data }
        guard let box = try? AES.GCM.SealedBox(combined: data.dropFirst(fileMagic.count)) else { return nil }
        return try? AES.GCM.open(box, using: key)
    }

    // MARK: App key

    /// This Mac's storage key, created on first use. Nil if the Keychain can't be used,
    /// in which case ECHO falls back to storing plain text rather than losing data.
    static let appKey: SymmetricKey? = KeychainKeyStore.loadOrCreate()

    /// Encrypt for storage with the app key, or keep plain text if no key is available.
    static func seal(_ plaintext: String) -> String {
        guard let key = appKey, let sealed = encrypt(plaintext, key: key) else { return plaintext }
        return sealed
    }

    /// Read a stored value with the app key.
    static func open(_ stored: String) -> String? {
        guard stored.hasPrefix(stringPrefix) else { return stored }
        guard let key = appKey else { return nil }
        return decrypt(stored, key: key)
    }
}

/// Keeps the 256-bit storage key as a generic password, readable only on this Mac after first unlock.
private nonisolated enum KeychainKeyStore {
    static let service = "ECHO.TextVault"
    static let account = "storage-key-v1"

    static func loadOrCreate() -> SymmetricKey? {
        if let existing = load() { return existing }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecAttrLabel as String: "ECHO storage key",
            kSecValueData as String: data,
        ]
        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status == errSecSuccess { return key }
        if status == errSecDuplicateItem { return load() }
        print("⚠️ Couldn't save ECHO storage key to Keychain (\(status)); storing text unencrypted")
        return nil
    }

    private static func load() -> SymmetricKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, data.count == 32 else { return nil }
        return SymmetricKey(data: data)
    }
}
