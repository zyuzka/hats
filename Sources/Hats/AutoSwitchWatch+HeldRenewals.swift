import Foundation

extension AutoSwitchWatch {
    enum HeldStep: Equatable {
        case goOn(Data)
        case trouble(UsageTrouble)
    }

    static func releaseTheHeldRenewals(
        of service: String,
        because reason: String,
        world: UsageWorld
    ) {
        for slot in world.renewals.setReleased(service) {
            world.log("renew.heldDropped", ["reason": reason, "slot": slot])
        }
    }

    static func setHeldRenewals(
        over raw: Data,
        in service: String,
        for id: String,
        in batch: inout Batch,
        world: UsageWorld
    ) -> HeldStep {
        var current = CredentialPayload(raw: raw)
        defer { batch.noteTheSize(of: current.raw, storedFor: id, in: world) }
        if let found = world.renewals.findAnswer(storedIn: service, with: current.accessToken) {
            batch.renewals[id] = found.login
            world.renewals.noteStoredByAPoll(found, in: service)
            world.log("renew.heldFoundStored", ["slot": service])
        }
        while let held = world.renewals.findAnswer(for: current) {
            switch world.writer.getStep(writing: held, in: service) {
            case .minted(let login):
                world.renewals.noteStoredByAPoll(held, in: service)
                batch.renewals[id] = login
                guard let merged = CredentialRewrite.merged(current.raw, with: login) else {
                    return .goOn(current.raw)
                }
                current = CredentialPayload(raw: merged)
            case .notStored(_, let trouble, _), .carriedByTheLiveSlot(_, let trouble):
                world.renewals.noteUnwritten(held, in: service)
                return .trouble(trouble)
            case .slotMoved(_, let trouble), .trouble(let trouble):
                Self.releaseTheHeldRenewals(of: service, because: "the slot cannot take it", world: world)
                return .trouble(trouble)
            }
        }
        Self.releaseTheHeldRenewals(of: service, because: "the slot carries another login", world: world)

        return .goOn(current.raw)
    }

    func noteTheRenewalsLostAtTheQuit() {
        for slot in renewals.findSlotsLostAtTheQuit() {
            journaling("renew.heldDropped", ["reason": "Hats quit before it was stored", "slot": slot])
        }
    }
}
