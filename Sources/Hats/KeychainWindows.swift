import Foundation
import LocalAuthentication
import Security

protocol KeychainWindows {
    func isAllowed() -> Bool?
    func setAllowed(_ isAllowed: Bool)
}

struct LoginKeychainWindows: KeychainWindows {
    @available(macOS, deprecated: 10.10)
    func isAllowed() -> Bool? {
        var allowed: DarwinBoolean = true

        return SecKeychainGetUserInteractionAllowed(&allowed) == errSecSuccess ? allowed.boolValue : nil
    }

    @available(macOS, deprecated: 10.10)
    func setAllowed(_ isAllowed: Bool) { _ = SecKeychainSetUserInteractionAllowed(isAllowed) }
}

extension Keychain {
    static func createSilentContext() -> LAContext {
        let context = LAContext()
        context.interactionNotAllowed = true

        return context
    }
}
