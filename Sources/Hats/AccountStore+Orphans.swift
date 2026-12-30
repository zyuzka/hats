import Foundation

extension AccountStore {
    @discardableResult
    func pruneOrphanedCredentials() -> Int {
        prune(
            listing: keychain.parkedAccountIDs,
            slot: Slot.parked,
            deleting: keychain.deleteParked
        ).removed
    }

    @discardableResult
    func pruneOrphanedCodexLogins() -> Int {
        guard mayHoldCodexOrphans else { return 0 }
        let pruned = prune(
            listing: keychain.codexParkedAccountIDs,
            slot: Slot.codexParked,
            deleting: { try keychain.delete(Slot.codexParked($0)) }
        )
        mayHoldCodexOrphans = !pruned.isClean

        return pruned.removed
    }

    private func prune(
        listing: () throws -> [String],
        slot: (String) -> String,
        deleting: (String) throws -> Void
    ) -> (removed: Int, isClean: Bool) {
        guard ownsTheStoredLogins, indexUnusable == nil else { return (0, false) }
        let orphans: [String]
        do {
            orphans = try findOrphans(among: listing())
        } catch {
            Journal.log("prune.skipped", ["reason": error.localizedDescription])
            return (0, false)
        }
        var removed = 0
        for id in orphans where !keychain.mustWait(slot(id), at: Date()) {
            let payload = try? keychain.read(slot(id))
            guard !keychain.mustWait(slot(id), at: Date()), (try? deleting(id)) != nil else { continue }
            Journal.log("prune.orphan", [
                "id": String(id.prefix(8)),
                "payload": Journal.fingerprint(payload ?? nil),
            ])
            removed += 1
        }

        return (removed, removed == orphans.count)
    }

    private func findOrphans(among parked: [String]) throws -> [String] {
        let unknown = Set(parked).subtracting(accounts.map(\.id))
        guard !unknown.isEmpty else { return [] }

        return try unknown.subtracting(file.getListedIDs()).sorted()
    }
}
