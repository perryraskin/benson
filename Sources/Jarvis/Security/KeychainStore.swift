import Foundation
import Security

/// Thread-safe macOS Keychain storage for BYOK API keys (never stored in plaintext on disk),
/// with an in-memory read-through cache invalidated on `save`/`delete` to eliminate per-turn Keychain IPC overhead.
public enum KeychainStore {
    private static let access = NSLock()
    nonisolated(unsafe) private static var values: [Account: String] = [:]

    private static let service = "com.kenveroworks.benson.byok"
    private static let legacyService = "com.jarvis.desktop.byok"

    public enum Account: String, CaseIterable, Sendable {
        case openAI = "openai_api_key"
        case anthropic = "anthropic_api_key"
        case custom = "custom_api_key"
        case jev = "jev_api_key"
        case geminiDecision = "gemini_decision_api_key"
        case groq = "groq_api_key"
        case fishAudio = "fish_audio_api_key"
    }

    @discardableResult
    public static func save(_ value: String, for account: Account) -> Bool {
        saveWithStatus(value, for: account) == errSecSuccess
    }

    @discardableResult
    public static func saveWithStatus(_ value: String, for account: Account) -> OSStatus {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return deleteWithStatus(account)
        }
        access.lock()
        defer { access.unlock() }
        let status = perform(.save, account, value: trimmed).0
        if status == errSecSuccess { values[account] = trimmed }
        return status
    }

    private static func perform(_ operation: KeychainBridge.Operation, _ account: Account, value: String? = nil) -> (OSStatus, String?) {
        if KeychainBridge.signer != nil {
            return KeychainBridge.request(operation, account, value: value)
        }
        return local(operation, account, value: value)
    }

    private static let localLock = NSLock()

    static func local(_ operation: KeychainBridge.Operation, _ account: Account, value: String?) -> (OSStatus, String?) {
        localLock.withLock {
            switch operation {
            case .save:
                guard let value, !value.isEmpty else { return (errSecParam, nil) }
                return (saveLocal(value, for: account), nil)
            case .delete:
                return (deleteLocal(account), nil)
            case .metadata:
                return read(account, secret: false, interactive: false) { query, _ in
                    SecItemCopyMatching(query as CFDictionary, nil)
                }
            case .load, .authorize:
                return read(account, secret: true, interactive: operation == .authorize) { query, result in
                    SecItemCopyMatching(query as CFDictionary, &result)
                }
            }
        }
    }

    private static func saveLocal(_ trimmed: String, for account: Account) -> OSStatus {
        guard let data = trimmed.data(using: .utf8) else { return errSecParam }

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account.rawValue
        ]

        let updateAttributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, updateAttributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return errSecSuccess
        }
        guard updateStatus == errSecItemNotFound else {
            return updateStatus
        }

        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(addQuery as CFDictionary, nil)
    }

    public static func describeError(_ status: OSStatus) -> String {
        switch status {
        case errSecAuthFailed:
            return "Keychain denied access. Use Authorize in Benson Settings."
        case errSecUserCanceled:
            return "Keychain prompt canceled"
        case errSecDuplicateItem:
            return "Duplicate Keychain entry"
        case errSecInteractionNotAllowed:
            return "Keychain is locked or unavailable"
        default:
            if let cfMessage = SecCopyErrorMessageString(status, nil) {
                let message = cfMessage as String
                if !message.isEmpty {
                    return message
                }
            }
            return "Keychain error (OSStatus \(status))"
        }
    }

    static func withoutInteraction(_ operation: () -> OSStatus) -> OSStatus {
        var previous: DarwinBoolean = false
        let status = SecKeychainGetUserInteractionAllowed(&previous)
        guard status == errSecSuccess else { return status }
        let disabled = SecKeychainSetUserInteractionAllowed(false)
        guard disabled == errSecSuccess else { return disabled }
        defer { SecKeychainSetUserInteractionAllowed(previous.boolValue) }
        return operation()
    }

    static func read(_ account: Account, secret: Bool, interactive: Bool,
                     copy: ([String: Any], inout AnyObject?) -> OSStatus) -> (OSStatus, String?) {
        for svc in [service, legacyService] {
            var query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: svc,
                kSecAttrAccount as String: account.rawValue,
                kSecReturnData as String: secret,
                kSecMatchLimit as String: kSecMatchLimitOne
            ]
            var result: AnyObject?
            let status: OSStatus
            if interactive {
                status = copy(query, &result)
            } else {
                query[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail
                status = withoutInteraction { copy(query, &result) }
            }
            if status == errSecItemNotFound { continue }
            guard status == errSecSuccess, secret else { return (status, nil) }
            guard let data = result as? Data, let value = String(data: data, encoding: .utf8),
                  !value.isEmpty else { return (errSecDecode, nil) }
            return (status, value)
        }
        return (errSecItemNotFound, nil)
    }

    enum Availability: Equatable {
        case ready, locked, missing, unavailable
    }

    static func availability(_ account: Account) -> Availability {
        if load(account) != nil { return .ready }
        return access.withLock {
            if values[account] != nil { return .ready }
            let (status, _) = perform(.metadata, account)
            return availabilityAfterFailedRead(metadata: status)
        }
    }

    static func availabilityAfterFailedRead(metadata: OSStatus) -> Availability {
        switch metadata {
        case errSecSuccess, errSecInteractionNotAllowed, errSecAuthFailed: return .locked
        case errSecItemNotFound: return .missing
        default: return .unavailable
        }
    }

    public static func exists(_ account: Account) -> Bool {
        access.withLock {
            if values[account] != nil { return true }
            let (status, _) = perform(.metadata, account)
            return status == errSecSuccess || status == errSecInteractionNotAllowed || status == errSecAuthFailed
        }
    }

    public static func load(_ account: Account) -> String? {
        fetch(account, interactive: false)
    }

    @MainActor static func authorize(_ account: Account) -> Bool {
        fetch(account, interactive: true) != nil
    }

    private static func fetch(_ account: Account, interactive: Bool) -> String? {
        access.withLock {
            if let cached = values[account] { return cached }
            let (status, value) = perform(interactive ? .authorize : .load, account)
            if status == errSecSuccess, let value {
                values[account] = value
            }
            return value
        }
    }

    @discardableResult
    public static func delete(_ account: Account) -> Bool {
        deleteWithStatus(account) == errSecSuccess
    }

    private static func deleteWithStatus(_ account: Account) -> OSStatus {
        access.lock()
        defer { access.unlock() }
        let status = perform(.delete, account).0
        if status == errSecSuccess { values.removeValue(forKey: account) }
        return status
    }

    private static func deleteLocal(_ account: Account) -> OSStatus {
        var firstError: OSStatus = errSecSuccess
        for svc in [service, legacyService] {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: svc,
                kSecAttrAccount as String: account.rawValue
            ]
            let status = SecItemDelete(query as CFDictionary)
            if status != errSecSuccess && status != errSecItemNotFound && firstError == errSecSuccess {
                firstError = status
            }
        }
        return firstError
    }
}
