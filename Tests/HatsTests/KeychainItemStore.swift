import Foundation
@testable import Hats

final class KeychainItemStore {
    var items: [String: Data] = [:]
    var checked: Set<String> = []
    var refused: Set<String> = []
    var order: [String] = []
    var addStatus: OSStatus = errSecSuccess
    var updateStatus: OSStatus = errSecSuccess
    var markStatus: OSStatus = errSecSuccess
    var renameStatus: OSStatus = errSecSuccess
    var damages: Data?
    var failRemoveOf: String?
    var silentRemoveOf: String?
    var silentRemoveLands = true
    var securityIsSilent = false
    var liveSlot: String?
    let silence = KeychainSilence()

    var removes: [String] {
        order.filter { $0.hasPrefix("remove ") }.map { String($0.dropFirst("remove ".count)) }
    }

    func createItems() -> OwnItems {
        OwnItems(
            read: { self.read($0) },
            readCopy: { name in
                guard self.items[name] != nil else { return .missing }
                let value = self.refused.contains(name) ? nil : self.items[name]

                return .present(value, isChecked: self.checked.contains(name))
            },
            add: { name, data in
                self.save(
                    data,
                    as: name,
                    how: "add",
                    status: self.items[name] == nil ? self.addStatus : errSecDuplicateItem
                )
            },
            update: { name, data in
                self.save(
                    data,
                    as: name,
                    how: "update",
                    status: self.updateStatus
                )
            },
            markChecked: { name in
                self.order.append("mark \(name)")
                if self.markStatus == errSecSuccess { self.checked.insert(name) }

                return self.markStatus
            },
            remove: { try self.remove($0) },
            askSecurity: { name in
                self.order.append("ask \(name)")
                guard !self.securityIsSilent else { throw KeychainUnanswered(operation: "read \(name)", seconds: 60) }

                return self.items[name]
            },
            rename: { self.rename($0, $1) }
        )
    }

    private func read(_ name: String) -> Keychain.OwnRead {
        if refused.contains(name), items[name] != nil { return .refused(errSecAuthFailed) }

        return items[name].map { .found($0) } ?? .missing
    }

    private func save(
        _ data: Data,
        as name: String,
        how: String,
        status: OSStatus
    ) -> OSStatus {
        order.append("\(how) \(name)")
        if status == errSecSuccess {
            items[name] = damages ?? data
            damages = nil
        }

        return status
    }

    func remove(_ name: String) throws {
        order.append("remove \(name)")
        if name == silentRemoveOf {
            if silentRemoveLands { items[name] = nil }
            silence.noteSilence(
                of: name,
                during: .cleanUp,
                startedAt: Date()
            )
            throw KeychainUnanswered(operation: "delete \(name)", seconds: 60)
        }
        if name == failRemoveOf { throw KeychainError(operation: "delete \(name)", detail: "refused") }
        items[name] = nil
        checked.remove(name)
        refused.remove(name)
    }

    private func rename(_ from: String, _ to: String) -> OSStatus {
        order.append("rename \(from) -> \(to)")
        guard renameStatus == errSecSuccess else { return renameStatus }
        guard items[to] == nil else { return errSecDuplicateItem }
        items[to] = items.removeValue(forKey: from)
        checked.remove(from)

        return errSecSuccess
    }

    func write(_ service: String, _ data: Data) throws {
        try Keychain.writeOwnItem(
            service: service,
            data: data,
            items: createItems(),
            silence: silence
        )
    }

    func cleanUp(_ service: String) {
        Keychain.cleanUp(
            service: service,
            items: createItems(),
            silence: silence
        )
    }

    func read(_ service: String, find: @escaping ([String]) -> Keychain.Result) throws -> Data? {
        if service == liveSlot { return items[service] }

        return try Keychain.read(
            service: service,
            account: "me",
            items: createItems(),
            find: find,
            silence: silence
        )
    }

    func createWorld() -> KeychainWorld {
        KeychainWorld(
            read: { service in try self.read(service) { _ in .createForATest(status: 44) } },
            write: { service, data in
                if Keychain.route(for: service) == .hatsOwned { return try self.write(service, data) }
                self.items[service] = data
            },
            delete: { try self.remove($0) },
            parkedAccountIDs: { [] },
            cleanUp: { self.cleanUp($0) },
            prepareToWrite: { _ in },
            silence: silence
        )
    }
}
