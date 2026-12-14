import Foundation

extension CodexDesk {
    func relogin(
        _ target: CodexTicket,
        with data: Data,
        isWorn: Bool,
        among hats: [CodexTicket],
        then: @escaping (_ stored: Bool, Result<CodexWorn?, Error>) -> Void
    ) {
        guard isWorn else {
            return world.run { [self] in
                guard isReloginStored(target, data, isWorn: false, then: then) else { return }
                world.onMain { then(true, .success(nil)) }
            }
        }
        whenQuiet(.relogin, isOnTheQueue: false) { [self] hush in
            guard isReloginStored(target, data, isWorn: true, then: then) else { return }
            do {
                let worn = try replaceLive(with: data, for: target, hush: hush)
                world.onMain { then(true, .success(worn)) }
            } catch {
                Journal.log("codex.relogin.liveNotReplaced", [
                    "target": String(target.id.prefix(8)),
                    "reason": error.localizedDescription,
                ])
                world.onMain { then(true, .failure(error)) }
            }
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
