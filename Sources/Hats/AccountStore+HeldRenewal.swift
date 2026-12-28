import Foundation

struct RenewedLoginNotStored: LocalizedError {
    let hat: String
    let cause: String

    init(hat: String, after trouble: UsageTrouble, detail: String?) {
        self.hat = hat
        var reason = trouble.journalLine
        if case .renewalFailed(let bare) = trouble { reason = bare }
        cause = detail.map { "\(reason): \($0)" } ?? reason
    }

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
            sessionSlots: { [system] in
                CLIState.findCredentialServices(world: system).map { Array(Set($0).union([liveSlot])).sorted() }
            },
            read: keychain.read,
            write: keychain.write,
            mustWait: { _ in false },
            log: journaling
        )
        var current = CredentialPayload(raw: incoming)
        while true {
            current = try getClaimedLogin(current, in: slot, of: target, claiming: &claimed)
            guard let held = renewals.findAnswer(for: current) else { return current.raw }
            switch writer.getStep(writing: held, in: slot) {
            case .minted(let login):
                renewals.noteStoredByASwitch(held, in: slot)
                setRenewed([target.id: login])
                guard let merged = CredentialRewrite.merged(current.raw, with: login) else { return current.raw }
                current = CredentialPayload(raw: merged)
            case .carriedByTheLiveSlot(_, let trouble):
                guard let live = try keychain.read(liveSlot),
                      CredentialRewrite.matches(held.sentWith, in: live)
                else {
                    throw RenewedLoginNotStored(
                        hat: target.display,
                        after: trouble,
                        detail: nil
                    )
                }
                return current.raw
            case .notStored(_, let trouble, let detail):
                throw RenewedLoginNotStored(hat: target.display, after: trouble, detail: detail)
            case .slotMoved(_, let trouble), .trouble(let trouble):
                throw RenewedLoginNotStored(hat: target.display, after: trouble, detail: nil)
            }
        }
    }

    private func getClaimedLogin(
        _ seen: CredentialPayload,
        in slot: String,
        of target: Account,
        claiming claimed: inout [String]
    ) throws -> CredentialPayload {
        var current = seen
        while let token = current.oauth?.refreshToken, !token.isEmpty, !claimed.contains(token) {
            guard renewals.hasClaimed(token) else { throw LoginBeingRenewed(hat: target.display) }
            claimed.append(token)
            guard let now = try keychain.read(slot) else { throw SwitchError.notCaptured(target.display) }
            if now != current.raw { current = CredentialPayload(raw: now) }
        }

        return current
    }
}
