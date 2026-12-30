import Foundation

extension AccountStore {
    @discardableResult
    func pruneOrphanedCredentials() -> Int {
        guard indexUnusable == nil else { return 0 }
        let listed: Set<String>
        do {
            listed = try file.getListedIDs()
        } catch {
            Journal.log("prune.skipped", ["reason": error.localizedDescription])
            return 0
        }
        let known = listed.union(accounts.map(\.id))
        let claude = prune(
            keeping: known,
            listing: keychain.parkedAccountIDs,
            slot: Slot.parked,
            deleting: keychain.deleteParked
        )
        guard mayHoldCodexOrphans else { return claude.removed }
        let codex = prune(
            keeping: known,
            listing: keychain.codexParkedAccountIDs,
            slot: Slot.codexParked,
            deleting: { try keychain.delete(Slot.codexParked($0)) }
        )
        mayHoldCodexOrphans = !codex.isClean

        return claude.removed + codex.removed
    }

    private func prune(
        keeping known: Set<String>,
        listing: () throws -> [String],
        slot: (String) -> String,
        deleting: (String) throws -> Void
    ) -> (removed: Int, isClean: Bool) {
        let parked: [String]
        do {
            parked = try listing()
        } catch {
            Journal.log("prune.skipped", ["reason": error.localizedDescription])
            return (0, false)
        }
        let orphans = parked.filter { !known.contains($0) }
        var removed = 0
        for id in orphans where !keychain.mustWait(slot(id), at: Date()) {
            let payload = try? keychain.read(slot(id))
            guard (try? deleting(id)) != nil else { continue }
            Journal.log("prune.orphan", [
                "id": String(id.prefix(8)),
                "payload": Journal.fingerprint(payload ?? nil),
            ])
            removed += 1
        }

        return (removed, removed == orphans.count)
    }
}
