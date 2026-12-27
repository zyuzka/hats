import Foundation
import Security

extension Keychain {
    static func replaceThroughTheStagingItem(
        service: String,
        account: String,
        data: Data,
        calls: OwnItemCalls
    ) throws {
        let staging = stagingName(for: service)
        try calls.remove(staging, account)
        let added = calls.add(createItem(
            named: staging,
            account: account,
            data: data
        ))
        guard added == errSecSuccess else {
            throw KeychainError(operation: "write \(service)", detail: message(for: added))
        }
        guard calls.readBack(staging, account) == .found(data) else {
            try? calls.remove(staging, account)
            throw KeychainError(
                operation: "write \(service)",
                detail: "the value written under \(staging) did not read back the same; the old item is kept"
            )
        }
        do { try calls.remove(service, account) } catch let silence as KeychainUnanswered {
            guard calls.readBack(service, account) == .missing else { throw silence }
        } catch {
            try? calls.remove(staging, account)
            throw error
        }
        let renamed = calls.rename(staging, service, account)
        guard renamed == errSecSuccess else {
            throw KeychainError(
                operation: "write \(service)",
                detail: "renaming \(staging) failed: \(message(for: renamed)); the value is kept under \(staging)"
            )
        }
    }
}
