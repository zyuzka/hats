import Foundation
@testable import Hats

final class KeychainItemStore {
    var items: [String: Data] = [:]
    var order: [String] = []
    var added: Data?
    var addStatus: OSStatus = errSecSuccess
    var readOverride: [String: Keychain.OwnRead] = [:]
    var failRemoveOf: String?
    var renameStatus: OSStatus = errSecSuccess
    var updateStatus: OSStatus = errSecSuccess
    var refused: Set<String> = []
    var damages: Data?
    var silentRemoveOf: String?
    var silentRemoveLands = true
    var changesLeft = Int.max
    var whenChanged: () -> Void = {}
    let silence = KeychainSilence()

    func read(_ name: String) -> Keychain.OwnRead {
        order.append("read \(name)")
        if refused.contains(name), items[name] != nil { return .refused(errSecAuthFailed) }
        return readOverride[name] ?? items[name].map { .found($0) } ?? .missing
    }

    func remove(_ name: String) throws {
        order.append("remove \(name)")
        guard canChange() else { throw KeychainError(operation: "delete \(name)", detail: "Hats died") }
        if name == silentRemoveOf {
            if silentRemoveLands { items[name] = nil }
            silence.noteSilence(
                of: name,
                during: .write,
                startedAt: Date()
            )
            throw KeychainUnanswered(operation: "delete \(name)", seconds: 60)
        }
        if name == failRemoveOf { throw KeychainError(operation: "delete \(name)", detail: "refused") }
        items[name] = nil
        refused.remove(name)
        whenChanged()
    }

    private func canChange() -> Bool {
        changesLeft -= 1

        return changesLeft >= 0
    }

    func update(_ name: String, _ data: Data) -> OSStatus {
        order.append("update \(name)")
        guard canChange(), updateStatus == errSecSuccess else { return errSecAuthFailed }
        items[name] = damages ?? data
        damages = nil
        whenChanged()

        return errSecSuccess
    }

    func add(_ item: [CFString: Any]) -> OSStatus {
        let name = item[kSecAttrService] as? String ?? "?"
        order.append("add \(name)")
        added = item[kSecValueData] as? Data
        guard canChange(), addStatus == errSecSuccess else { return addStatus == errSecSuccess ? errSecIO : addStatus }
        items[name] = damages ?? added
        damages = nil
        whenChanged()

        return errSecSuccess
    }

    func rename(_ from: String, _ to: String) -> OSStatus {
        order.append("rename \(from) -> \(to)")
        guard canChange(), renameStatus == errSecSuccess else { return errSecDuplicateItem }
        items[to] = items.removeValue(forKey: from)
        whenChanged()

        return errSecSuccess
    }

    func write(_ service: String, _ data: Data) throws {
        try Keychain.writeOwnItem(
            service: service,
            account: "me",
            data: data,
            calls: OwnItemCalls(
                remove: { name, _ in try self.remove(name) },
                add: { self.add($0) },
                readBack: { name, _ in self.read(name) },
                rename: { from, to, _ in self.rename(from, to) },
                update: { name, _, data in self.update(name, data) }
            ),
            silence: silence
        )
    }

    func read(_ service: String, find: ([String]) -> Keychain.Result) throws -> Data? {
        try Keychain.read(
            service: service,
            account: "me",
            readOwn: { name, _ in self.read(name) },
            find: find,
            rename: { from, to, _ in self.rename(from, to) },
            silence: silence
        )
    }

    func createWorld(liveSlot: String) -> KeychainWorld {
        KeychainWorld(
            read: { service in
                if service == liveSlot { return self.items[service] }
                return try self.read(service) { _ in
                    .createForATest(status: 0, stdout: self.items[service].map { String(bytes: $0, encoding: .utf8) ?? "" } ?? "")
                }
            },
            write: { service, data in
                if service == liveSlot { self.items[service] = data } else { try self.write(service, data) }
            },
            delete: { try self.remove($0) },
            parkedAccountIDs: { [] },
            silence: silence,
            measure: { Keychain.measure(service: $0, account: "me", login: $1) }
        )
    }
}
