import Foundation
import Security

extension Keychain {
    static func removeTheLeftover(
        of service: String,
        items: OwnItems,
        silence: KeychainSilence
    ) throws {
        let staging = stagingName(for: service)
        let isMine = try ownItemLock.withLock {
            guard items.readCopy(staging) == .present(nil, isChecked: false) else { return false }
            let wait = SlotWait(silence: silence, interval: SlotWait.usualInterval)
            guard !wait.mustWaitToCleanUp(service, at: Date()), cleaning.insert(service).inserted else {
                throw createLeftoverError(service, "its removal waits for the keychain")
            }

            return true
        }
        guard isMine else { return }
        defer { ownItemLock.withLock { _ = cleaning.remove(service) } }
        if items.read(service) == .missing {
            try rescue(
                staging,
                as: service,
                items: items
            )
        }
        do { try items.remove(staging) } catch {
            guard items.readCopy(staging) == .missing else { throw error }
        }
    }

    private static func rescue(
        _ staging: String,
        as service: String,
        items: OwnItems
    ) throws {
        guard let value = try items.askSecurity(staging) else {
            throw createLeftoverError(service, "its value could not be read")
        }
        let added = items.add(service, value)
        guard added == errSecSuccess, items.read(service) == .found(value) else {
            throw createLeftoverError(service, "its value could not be kept: \(message(for: added))")
        }
    }

    private static func createLeftoverError(_ service: String, _ why: String) -> KeychainError {
        KeychainError(
            operation: "write \(service)",
            detail: "a leftover \(stagingName(for: service)) is in the way: \(why)"
        )
    }
}
