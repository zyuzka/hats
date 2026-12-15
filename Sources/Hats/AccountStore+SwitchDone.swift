import Foundation

extension AccountStore {
    func noteTheSwitchDone(_ id: String, target: Account, liveAfter: Data) throws {
        Journal.log("activate.done", [
            "target": target.email,
            "liveNow": Journal.fingerprint(liveAfter),
            "stampSays": liveEmail() ?? "-",
        ])
        askWhoseTokenIsInTheSlot(
            expecting: target.email,
            credential: liveAfter,
            at: "activate"
        )
        do {
            try noteActivated(id, target: target)
        } catch {
            throw WornButNotSaved(cause: error)
        }
    }
}
