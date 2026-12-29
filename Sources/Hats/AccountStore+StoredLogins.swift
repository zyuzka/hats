import Foundation

struct StoredLogins {
    let stored: [StoredLogin]
    let failures: [String: Error]
    let skipped: [String]

    var unreadable: [String] { failures.keys.sorted() }

    func findLogin(of id: String) -> Data? { stored.first { $0.hatID == id }?.credential }

    func createCopy(with login: Data, of id: String) -> StoredLogins {
        StoredLogins(
            stored: stored.filter { $0.hatID != id } + [StoredLogin(hatID: id, credential: login)],
            failures: failures.filter { $0.key != id },
            skipped: skipped.filter { $0 != id }
        )
    }
}

extension AccountStore {
    func getStoredLogins(needing needed: Set<String> = []) -> StoredLogins {
        getStoredLogins(of: claudeHats.map(\.id), needing: needed)
    }

    func getStoredLogins(of hats: [String], needing needed: Set<String> = []) -> StoredLogins {
        var stored: [StoredLogin] = []
        var failures: [String: Error] = [:]
        var skipped: [String] = []
        for hat in hats {
            let slot = Slot.parked(hat)
            guard needed.contains(slot) || !keychain.mustWait(slot, at: Date()) else {
                skipped.append(hat)
                continue
            }
            do {
                guard let credential = try keychain.read(slot) else { continue }
                stored.append(StoredLogin(hatID: hat, credential: credential))
            } catch {
                failures[hat] = error
            }
        }

        return StoredLogins(
            stored: stored,
            failures: failures,
            skipped: skipped
        )
    }

    func getStoredLogin(of hat: Account, among logins: StoredLogins) throws -> Data? {
        let slot = Slot.parked(hat.id)
        operation?.needed.insert(slot)
        if let failure = logins.failures[hat.id] {
            throw SwitchError.storedLoginUnreadable(hat.display, cause: failure.localizedDescription)
        }
        guard logins.skipped.contains(hat.id) else { return logins.findLogin(of: hat.id) }

        return try readStoredLogin(of: hat)
    }

    func readStoredLogin(of hat: Account) throws -> Data? {
        let slot = Slot.parked(hat.id)
        let login: Data?
        do {
            login = try keychain.read(slot)
        } catch {
            throw SwitchError.storedLoginUnreadable(hat.display, cause: error.localizedDescription)
        }
        try requireStillStored(login, in: slot)

        return login
    }

    func requireStillStored(_ logins: StoredLogins, isBeforeAWrite: Bool) throws {
        guard let operation else { return }
        if !isBeforeAWrite { operation.noteUnread(logins) }
        for hat in claudeHats where !logins.skipped.contains(hat.id) {
            let slot = Slot.parked(hat.id)
            let isNeeded = operation.needed.contains(slot)
            if let failure = logins.failures[hat.id] {
                guard !isNeeded else { throw failure }
                continue
            }
            if isBeforeAWrite { try operation.requireReadInTime(slot) }
            try requireStillStored(
                logins.findLogin(of: hat.id),
                in: slot,
                allowingARenewal: !(isBeforeAWrite && isNeeded)
            )
        }
    }

    func requireStillStored(
        _ login: Data?,
        in slot: String,
        allowingARenewal: Bool = true
    ) throws {
        guard let operation else { return }
        if let before = operation.findStored(in: slot), before != login {
            guard allowingARenewal, let login, let before, isRenewed(before, by: login, in: slot) else {
                throw SwitchError.liveChangedDuringTheCheck
            }
        }
        operation.noteStored(login, in: slot)
    }

    func getMatchWithNoSlotSkipped(
        for login: Data,
        statedAs stated: String,
        among logins: StoredLogins
    ) -> LiveLoginMatch {
        let match = getMatch(
            for: login,
            statedAs: stated,
            among: logins
        )
        guard match.holders.isEmpty, !logins.skipped.isEmpty else { return match }
        let skipped = getStoredLogins(of: logins.skipped, needing: Set(logins.skipped.map(Slot.parked)))

        return getMatch(
            for: login,
            statedAs: stated,
            among: StoredLogins(
                stored: logins.stored + skipped.stored,
                failures: logins.failures.merging(skipped.failures) { $1 },
                skipped: []
            )
        )
    }
}
