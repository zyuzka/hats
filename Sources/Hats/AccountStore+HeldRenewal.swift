import Foundation

struct RenewedLoginNotStored: LocalizedError {
    let hat: String
    let cause: String

    var errorDescription: String? {
        "\(hat)'s login was renewed, but the new one could not be stored (\(cause)). The old one may no longer work, "
            + "so the switch was not made. Hats keeps the new login until it quits. Try again."
    }
}

extension AccountStore {
    func storeTheHeldRenewal(
        over incoming: Data,
        beside live: Data?,
        for target: Account
    ) throws -> Data {
        var current = incoming
        while let (sent, login) = AutoSwitchWatch.findHeldAnswer(for: current, among: heldRenewals()) {
            if let live, CredentialRewrite.matches(sent, in: live) { return current }
            guard let merged = CredentialRewrite.merged(current, with: login) else {
                throw RenewedLoginNotStored(hat: target.display, cause: "it could not be written in that form")
            }
            let slot = Slot.parked(target.id)
            do {
                _ = try writeVerified(merged, to: slot, label: target.display)
            } catch {
                throw RenewedLoginNotStored(hat: target.display, cause: error.localizedDescription)
            }
            journaling("renew.storedBeforeTheSwitch", ["payload": Journal.fingerprint(merged), "slot": slot])
            setRenewed([target.id: login])
            onHeldRenewalStored(sent, slot)
            current = merged
        }

        return current
    }
}
