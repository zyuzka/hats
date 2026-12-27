import Foundation

struct StoredLogins {
    let stored: [StoredLogin]
    let unreadable: [String]
    let skipped: [String]
}

extension AccountStore {
    func getStoredLogins(knowing known: [String: Data] = [:]) -> StoredLogins {
        var stored: [StoredLogin] = []
        var unreadable: [String] = []
        var skipped: [String] = []
        for hat in claudeHats {
            let slot = Slot.parked(hat.id)
            if known[hat.id] == nil, keychain.mustWait(slot, at: Date()) {
                skipped.append(hat.id)
                continue
            }
            do {
                guard let credential = try known[hat.id] ?? keychain.read(slot) else { continue }
                stored.append(StoredLogin(hatID: hat.id, credential: credential))
            } catch {
                unreadable.append(hat.id)
            }
        }

        return StoredLogins(
            stored: stored,
            unreadable: unreadable,
            skipped: skipped
        )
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

        return getMatch(
            for: login,
            statedAs: stated,
            among: readTheSkipped(of: logins)
        )
    }

    private func readTheSkipped(of logins: StoredLogins) -> StoredLogins {
        var stored = logins.stored
        var unreadable = logins.unreadable
        for id in logins.skipped {
            do {
                guard let credential = try keychain.read(Slot.parked(id)) else { continue }
                stored.append(StoredLogin(hatID: id, credential: credential))
            } catch {
                unreadable.append(id)
            }
        }

        return StoredLogins(
            stored: stored,
            unreadable: unreadable,
            skipped: []
        )
    }
}
