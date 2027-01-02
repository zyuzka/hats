import Foundation

extension CodexDesk {
    func relogin(
        _ target: CodexTicket,
        with data: Data,
        isWorn: Bool,
        among hats: [CodexTicket],
        then: @escaping (_ stored: Bool, Result<CodexWorn?, Error>) -> Void
    ) {
        world.run { [self] in
            guard isReloginStored(target, data, isWorn: isWorn, then: then) else { return }
            guard isWorn else { return world.onMain { then(true, .success(nil)) } }
            heldFromRelogin[target.id] = data
            inLine(.relogin, isOnTheQueue: true, skipping: nil) { [self] job in
                let answer = getReloginResult(of: target, hush: job)
                return { [world] in world.onMain { then(true, answer) } }
            }
        }
    }

    private func getReloginResult(of target: CodexTicket, hush job: CodexWriteJob?) -> Result<CodexWorn?, Error> {
        guard let pending = heldFromRelogin.removeValue(forKey: target.id) else { return .success(nil) }
        do {
            let worn = try replaceLive(with: pending, for: target, hush: job)
            if worn != nil { saveTheRelogin(pending, for: target) }
            return .success(worn)
        } catch {
            heldFromRelogin[target.id] = pending
            Journal.log("codex.relogin.liveNotReplaced", [
                "target": String(target.id.prefix(8)),
                "reason": error.localizedDescription,
            ])
            return .failure(error)
        }
    }

    private func saveTheRelogin(_ data: Data, for target: CodexTicket) {
        guard (try? world.keychain.read(Slot.codexParked(target.id))) != data else { return }
        do {
            try world.keychain.writeVerified(data, to: Slot.codexParked(target.id), label: target.title)
        } catch {
            Journal.log("codex.relogin.slotNotSaved", [
                "target": String(target.id.prefix(8)),
                "reason": error.localizedDescription,
            ])
        }
    }

    private func isReloginStored(
        _ target: CodexTicket,
        _ data: Data,
        isWorn: Bool,
        then: @escaping (_ stored: Bool, Result<CodexWorn?, Error>) -> Void
    ) -> Bool {
        do {
            try world.keychain.writeVerified(data, to: Slot.codexParked(target.id), label: target.title)
        } catch {
            Journal.log("codex.relogin.notStored", [
                "target": String(target.id.prefix(8)),
                "reason": error.localizedDescription,
            ])
            world.onMain { then(false, .failure(error)) }
            return false
        }
        forget(target.id)
        Journal.log("codex.relogin.stored", ["target": String(target.id.prefix(8)), "worn": String(isWorn)])

        return true
    }
}
