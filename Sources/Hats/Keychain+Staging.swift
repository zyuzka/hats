import Foundation
import Security

extension Keychain {
    static let ownItemLock = NSLock()
    static var cleaning: Set<String> = []

    static func stagingName(for service: String) -> String { "Hats writing \(service)" }

    static func getBothNames(of item: String) -> [String] {
        let prefix = stagingName(for: "")
        let service = item.hasPrefix(prefix) ? String(item.dropFirst(prefix.count)) : item

        return [service, stagingName(for: service)]
    }

    static func writeOwnItem(
        service: String,
        data: Data,
        items: OwnItems,
        silence: KeychainSilence
    ) throws {
        try removeTheLeftover(
            of: service,
            items: items,
            silence: silence
        )
        try ownItemLock.withLock {
            try saveTheCopy(
                of: service,
                data: data,
                items: items
            )
        }
        cleanUp(
            service: service,
            items: items,
            silence: silence
        )
    }

    private static func saveTheCopy(
        of service: String,
        data: Data,
        items: OwnItems
    ) throws {
        let staging = stagingName(for: service)
        let earlier = items.readCopy(staging)
        if case .present(nil, _) = earlier {
            throw KeychainError(operation: "write \(service)", detail: "\(staging) could not be read and is kept")
        }
        let saved = earlier == .missing ? items.add(staging, data) : items.update(staging, data)
        guard saved == errSecSuccess else {
            throw KeychainError(operation: "write \(service)", detail: message(for: saved))
        }
        guard items.read(staging) == .found(data) else {
            putBack(
                earlier,
                as: staging,
                items: items
            )
            throw KeychainError(
                operation: "write \(service)",
                detail: "the value written under \(staging) did not read back the same; the earlier login is kept"
            )
        }
        let marked = items.markChecked(staging)
        guard marked == errSecSuccess else {
            putBack(
                earlier,
                as: staging,
                items: items
            )
            throw KeychainError(
                operation: "write \(service)",
                detail: "marking \(staging) as checked failed: \(message(for: marked))"
            )
        }
    }

    private static func putBack(
        _ earlier: StagedCopy,
        as staging: String,
        items: OwnItems
    ) {
        switch earlier {
        case .missing: try? items.remove(staging)
        case .present(let value?, _): _ = items.update(staging, value)
        case .present(nil, _): break
        }
    }

    enum OwnLook: Equatable {
        case value(Data?)
        case askSecurity(String)
    }

    static func lookForOwnItem(service: String, items: OwnItems) -> OwnLook {
        ownItemLock.withLock {
            let staging = stagingName(for: service)
            let copy = items.readCopy(staging)
            if case .present(let value, isChecked: true) = copy {
                return value.map { .value($0) } ?? .askSecurity(staging)
            }
            switch items.read(service) {
            case .found(let data): return .value(data)
            case .refused: return .askSecurity(service)
            case .missing: break
            }
            guard case .present(let value, _) = copy else { return .value(nil) }
            guard let value else { return .askSecurity(staging) }
            _ = items.rename(staging, service)

            return .value(value)
        }
    }

    static func cleanUp(
        service: String,
        items: OwnItems,
        silence: KeychainSilence
    ) {
        let staging = stagingName(for: service)
        let isMine = ownItemLock.withLock {
            guard case .present(_, isChecked: true) = items.readCopy(staging) else { return false }
            guard !SlotWait(silence: silence, interval: SlotWait.usualInterval).mustWaitToCleanUp(
                service,
                at: Date()
            ) else { return false }

            return cleaning.insert(service).inserted
        }
        guard isMine else { return }
        defer { ownItemLock.withLock { _ = cleaning.remove(service) } }
        do {
            if items.read(service) != .missing { try items.remove(service) }
        } catch {
            guard items.read(service) == .missing else {
                return Journal.log("keychain.cleanUpFailed", ["reason": error.localizedDescription, "slot": service])
            }
        }
        ownItemLock.withLock {
            guard case .present(_, isChecked: true) = items.readCopy(staging) else { return }
            let renamed = items.rename(staging, service)
            guard renamed != errSecSuccess else { return }
            Journal.log("keychain.cleanUpFailed", ["reason": message(for: renamed), "slot": service])
        }
    }
}
