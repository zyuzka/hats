import Foundation
import Security

extension Keychain {
    enum OwnRead: Equatable {
        case found(Data)
        case missing
        case refused(OSStatus)
    }

    private static let interactionLock = NSLock()

    static let ownItemLock = NSLock()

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

    static func stagingName(for service: String) -> String { "Hats writing \(service)" }

    static func writeOwnItem(
        service: String,
        account: String,
        data: Data,
        calls: OwnItemCalls = OwnItemCalls(),
        silence: KeychainSilence = .shared
    ) throws {
        ownItemLock.lock()
        defer { ownItemLock.unlock() }
        let staging = stagingName(for: service)
        var own = calls.readBack(service, account)
        if own == .missing,
           let recovered = recoverStagedItem(
            service: service,
            account: account,
            readOwn: calls.readBack,
            rename: calls.rename
           ),
           recovered.renamed != errSecSuccess {
            throw KeychainError(
                operation: "write \(service)",
                detail: "renaming the leftover \(staging) back failed: \(message(for: recovered.renamed)); "
                    + "the value is kept under \(staging)"
            )
        }
        if own == .missing { own = calls.readBack(service, account) }
        func save(_ status: OSStatus, orUndo undo: () -> Void) throws {
            guard status == errSecSuccess else {
                throw KeychainError(operation: "write \(service)", detail: message(for: status))
            }
            guard calls.readBack(service, account) != .found(data) else { return }
            undo()
            throw KeychainError(
                operation: "write \(service)",
                detail: "the value did not read back the same; the earlier state is put back"
            )
        }
        switch own {
        case .found(let earlier):
            try save(calls.update(service, account, data)) { _ = calls.update(service, account, earlier) }
        case .missing:
            let status = calls.add(createItem(
                named: service,
                account: account,
                data: data
            ))
            try save(status) { try? calls.remove(service, account) }
        case .refused:
            try replaceThroughTheStagingItem(
                service: service,
                account: account,
                data: data,
                calls: calls
            )
        }
        silence.noteAnswer(
            of: service,
            to: .write,
            at: Date()
        )
    }

    static func recoverStagedItem(
        service: String,
        account: String,
        readOwn: (String, String) -> OwnRead,
        rename: (String, String, String) -> OSStatus
    ) -> (data: Data, renamed: OSStatus)? {
        let staging = stagingName(for: service)
        guard case .found(let data) = readOwn(staging, account) else { return nil }

        return (data, rename(staging, service, account))
    }

    static func renameOwnItem(from staging: String, to service: String, account: String) -> OSStatus {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: staging,
            kSecAttrAccount: account,
            kSecUseAuthenticationUI: kSecUseAuthenticationUIFail,
        ]
        let changes: [CFString: Any] = [
            kSecAttrService: service,
            kSecAttrLabel: service,
        ]

        return withoutInteraction { SecItemUpdate(query as CFDictionary, changes as CFDictionary) }
    }

    static func message(for status: OSStatus) -> String {
        let text = SecCopyErrorMessageString(status, nil) as String? ?? "unknown error"
        return "\(text) (\(status))"
    }

    static func withoutInteraction(_ body: () -> OSStatus) -> OSStatus {
        interactionLock.lock()
        defer { interactionLock.unlock() }
        var allowed: DarwinBoolean = true
        let known = SecKeychainGetUserInteractionAllowed(&allowed) == errSecSuccess
        _ = SecKeychainSetUserInteractionAllowed(false)
        defer { _ = SecKeychainSetUserInteractionAllowed(known ? allowed.boolValue : true) }
        return body()
    }
}
