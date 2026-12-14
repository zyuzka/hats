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
            do {
                try world.keychain.writeVerified(data, to: Slot.codexParked(target.id), label: target.title)
            } catch {
                Journal.log("codex.relogin.notStored", [
                    "target": String(target.id.prefix(8)),
                    "reason": error.localizedDescription,
                ])
                return world.onMain { then(false, .failure(error)) }
            }
            forget(target.id)
            Journal.log("codex.relogin.stored", ["target": String(target.id.prefix(8)), "worn": String(isWorn)])
            guard isWorn else { return world.onMain { then(true, .success(nil)) } }
            whenQuiet(.relogin, isOnTheQueue: true) { [self] hush in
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
    }
}
