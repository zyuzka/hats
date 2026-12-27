import Foundation

struct StoredLogins {
    let stored: [StoredLogin]
    let unreadable: [String]
}

extension AccountStore {
    func getStoredLogins(knowing known: [String: Data] = [:]) -> StoredLogins {
        var stored: [StoredLogin] = []
        var unreadable: [String] = []
        for hat in claudeHats {
            do {
                guard let credential = try known[hat.id] ?? readUnlessWaiting(hat) else { continue }
                stored.append(StoredLogin(hatID: hat.id, credential: credential))
            } catch {
                unreadable.append(hat.id)
            }
        }

        return StoredLogins(stored: stored, unreadable: unreadable)
    }

    private func readUnlessWaiting(_ hat: Account) throws -> Data? {
        let slot = Slot.parked(hat.id)
        guard !keychain.mustWait(slot, at: Date()) else { throw SlotStillWaiting() }

        return try keychain.read(slot)
    }
}
