import Foundation
import Security

extension Keychain {
    enum OwnRead: Equatable {
        case found(Data)
        case missing
        case refused(OSStatus)
    }

    private static let interactionLock = NSLock()

    static func readOwnItem(service: String, account: String) -> OwnRead {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecMatchLimit: kSecMatchLimitOne,
            kSecReturnData: true,
            kSecUseAuthenticationUI: kSecUseAuthenticationUIFail,
        ]
        var found: CFTypeRef?
        let status = withoutInteraction { SecItemCopyMatching(query as CFDictionary, &found) }
        switch status {
        case errSecSuccess:
            guard let data = found as? Data else { return .refused(errSecInternalError) }
            return .found(data)
        case errSecItemNotFound:
            return .missing
        default:
            return .refused(status)
        }
    }

    static let checkedMark = "checked by Hats"

    static func readCopy(service: String, account: String) -> StagedCopy {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecMatchLimit: kSecMatchLimitOne,
            kSecReturnAttributes: true,
            kSecUseAuthenticationUI: kSecUseAuthenticationUIFail,
        ]
        var found: CFTypeRef?
        let status = withoutInteraction { SecItemCopyMatching(query as CFDictionary, &found) }
        guard status != errSecItemNotFound else { return .missing }
        let mark = (found as? [CFString: Any])?[kSecAttrComment] as? String
        switch readOwnItem(service: service, account: account) {
        case .found(let data): return .present(data, isChecked: mark == checkedMark)
        case .missing: return .missing
        case .refused: return .present(nil, isChecked: mark == checkedMark)
        }
    }

    static func addOwnItem(
        service: String,
        account: String,
        data: Data
    ) -> OSStatus {
        let item: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrLabel: service,
            kSecValueData: data,
        ]

        return withoutInteraction { SecItemAdd(item as CFDictionary, nil) }
    }

    static func updateOwnItem(
        service: String,
        account: String,
        changes: [CFString: Any]
    ) -> OSStatus {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecUseAuthenticationUI: kSecUseAuthenticationUIFail,
        ]

        return withoutInteraction { SecItemUpdate(query as CFDictionary, changes as CFDictionary) }
    }

    static func message(for status: OSStatus) -> String {
        let text = SecCopyErrorMessageString(status, nil) as String? ?? "unknown error"
        return "\(text) (\(status))"
    }

    private static func withoutInteraction(_ body: () -> OSStatus) -> OSStatus {
        interactionLock.lock()
        defer { interactionLock.unlock() }
        var allowed: DarwinBoolean = true
        let known = SecKeychainGetUserInteractionAllowed(&allowed) == errSecSuccess
        _ = SecKeychainSetUserInteractionAllowed(false)
        defer { _ = SecKeychainSetUserInteractionAllowed(known ? allowed.boolValue : true) }
        return body()
    }
}
