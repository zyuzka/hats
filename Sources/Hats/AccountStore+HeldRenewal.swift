import Foundation

struct RenewedLoginNotStored: LocalizedError {
    let hat: String
    let cause: String

    var errorDescription: String? {
        "\(hat)'s login was renewed, but the new one was not saved (\(cause)). The old one may no longer work, "
            + "so the switch was not made. Hats keeps the new login until it quits. Try again."
    }
}

struct LoginBeingRenewed: LocalizedError {
    let hat: String

    var errorDescription: String? {
        "\(hat)'s login is being renewed. Nothing was changed. Try again in a moment."
    }
}

extension AccountStore {
    func getLoginToPutOn(
        _ incoming: Data,
        over liveSlot: String,
        for target: Account,
        claiming claimed: inout [String]
    ) throws -> Data {
        let slot = Slot.parked(target.id)
        let writer = RenewalWriter(
            liveSlot: { liveSlot },
            read: keychain.read,
            write: keychain.write,
            mustWait: { _ in false },
            log: journaling
        )
        var current = CredentialPayload(raw: incoming)
        while true {
            if let token = current.oauth?.refreshToken, !token.isEmpty, !claimed.contains(token) {
                guard renewals.hasClaimed(token) else { throw LoginBeingRenewed(hat: target.display) }
                claimed.append(token)
            }
            guard let held = renewals.findAnswer(for: current) else { return current.raw }
            switch writer.getStep(writing: held, in: slot) {
            case .minted(let login):
                renewals.noteStoredByASwitch(held, in: slot)
                setRenewed([target.id: login])
                guard let merged = CredentialRewrite.merged(current.raw, with: login) else { return current.raw }
                current = CredentialPayload(raw: merged)
            case .carriedByTheLiveSlot:
                return current.raw
            case .notStored(_, let trouble), .slotMoved(_, let trouble), .trouble(let trouble):
                throw RenewedLoginNotStored(hat: target.display, cause: trouble.journalLine)
            }
        }
    }
}
