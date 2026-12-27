import Foundation

struct KeychainWorld {
    var read: (String) throws -> Data?
    var write: (String, Data) throws -> Void
    var delete: (String) throws -> Void
    var parkedAccountIDs: () throws -> [String]
    var codexParkedAccountIDs: () throws -> [String] = { [] }
    var cleanUp: (String) -> Void
    var prepareToWrite: (String) throws -> Void
    let silence: KeychainSilence

    static func real(osAccount: String) -> KeychainWorld {
        KeychainWorld(
            read: { try Keychain.read(service: $0, account: osAccount) },
            write: { try Keychain.write(service: $0, account: osAccount, data: $1) },
            delete: { try Keychain.delete(service: $0, account: osAccount) },
            parkedAccountIDs: { try Keychain.parkedAccountIDs(account: osAccount) },
            codexParkedAccountIDs: {
                try Keychain.parkedAccountIDs(account: osAccount, prefixes: [Slot.codexParked("")])
            },
            cleanUp: { service in
                Keychain.cleanUp(
                    service: service,
                    items: .real(account: osAccount, silence: .shared),
                    silence: .shared
                )
            },
            prepareToWrite: { service in
                try Keychain.removeTheLeftover(
                    of: service,
                    items: .real(account: osAccount, silence: .shared),
                    silence: .shared
                )
            },
            silence: .shared
        )
    }

    func mustWait(
        _ slot: String,
        at now: Date,
        since start: Date = .distantPast
    ) -> Bool {
        SlotWait(silence: silence, interval: SlotWait.usualInterval).mustWait(
            slot,
            at: now,
            since: start
        )
    }

    func writeVerified(_ data: Data, to service: String, label: String) throws {
        try write(service, data)
        guard let written = try read(service), written == data else {
            throw SwitchError.writeDidNotTake(label)
        }
    }

    func deleteParked(id: String) throws {
        try delete(Slot.parked(id))
        try? delete(Slot.legacyParked(id))
    }

    func adoptLegacyParked(ids: [String], log: (String, [String: String]) -> Void) {
        for id in ids { adoptLegacyParked(id: id, log: log) }
    }

    func adoptLegacyParked(id: String, log: (String, [String: String]) -> Void) {
        guard let payload = try? read(Slot.legacyParked(id)) else { return }
        let current: Data?
        do {
            current = try read(Slot.parked(id))
        } catch {
            log("hat.legacyAdoptionSkipped", [
                "id": id,
                "reason": error.localizedDescription,
            ])
            return
        }
        if current != nil {
            try? delete(Slot.legacyParked(id))
            return
        }
        guard (try? write(Slot.parked(id), payload)) != nil else { return }
        try? delete(Slot.legacyParked(id))
    }
}
