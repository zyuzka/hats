import Foundation

typealias CodexLeaveCheck = (CodexOwner?) -> Bool

extension CodexDesk {
    func wear(
        _ target: CodexTicket,
        among hats: [CodexTicket],
        over expected: CodexOwner?,
        mayLeave: @escaping CodexLeaveCheck,
        written: ((CodexWorn) -> Void)? = nil,
        then: @escaping (Result<CodexWorn, Error>, [CodexRenewed]) -> Void
    ) {
        inLine(.wear, isOnTheQueue: false, skipping: nil) { [self] job in
            let result = getWearResult(
                target,
                among: hats,
                over: expected,
                mayLeave: mayLeave,
                needsALiveLogin: false,
                hush: job
            )
            return { [self] in
                switch result {
                case .success(let worn):
                    if let written {
                        _ = world.askOnMain {
                            written(worn)
                            return true
                        }
                    }
                    let renewed = getRenewalsOfTheParked(after: worn, among: hats)
                    world.onMain { then(.success(worn), renewed) }
                case .failure(let error): world.onMain { then(.failure(error), []) }
                }
            }
        }
    }

    func getRenewalsOfTheParked(after worn: CodexWorn, among hats: [CodexTicket]) -> [CodexRenewed] {
        guard case .worn(_, let outgoing?, _) = worn,
              let hat = hats.first(where: { $0.id == outgoing }) else { return [] }

        guard let renewed = renewOne(hat, forced: true) else { return [] }

        return [
            renewed,
        ]
    }

    func getWearResult(
        _ target: CodexTicket,
        among hats: [CodexTicket],
        over expected: CodexOwner?,
        mayLeave: CodexLeaveCheck,
        needsALiveLogin: Bool,
        hush: CodexWriteJob?
    ) -> Result<CodexWorn, Error> {
        do {
            return .success(try wearNow(
                target,
                among: hats,
                over: expected,
                mayLeave: mayLeave,
                needsALiveLogin: needsALiveLogin,
                hush: hush
            ))
        } catch {
            Journal.log("codex.wear.refused", [
                "target": String(target.id.prefix(8)),
                "reason": (error as? CodexError)?.journalReason ?? error.localizedDescription,
            ])
            return .failure(error)
        }
    }

    func wearNow(
        _ target: CodexTicket,
        among hats: [CodexTicket],
        over expected: CodexOwner?,
        mayLeave: CodexLeaveCheck,
        needsALiveLogin: Bool,
        hush: CodexWriteJob?
    ) throws -> CodexWorn {
        let incoming = try heldOrStored(target)
        guard CodexAuth(data: incoming)?.owner == target.owner else {
            throw CodexError.notTheSameOwner(target.title)
        }
        func checkThatItMayLeave(_ owner: CodexOwner?) throws {
            guard mayLeave(owner) else { throw CodexError.changedMeanwhile(target.title) }
        }
        var outgoing: CodexTicket?
        var parked: Data?
        let written = try swapLive(in: incoming, hush: hush) { live in
            guard let live else {
                guard !needsALiveLogin else { throw CodexError.liveMoved(nil) }
                try checkThatItMayLeave(nil)
                return .write
            }
            let owner = try ownerOf(live)
            if owner == target.owner { return .keep }
            if let expected, owner != expected { throw CodexError.liveMoved(owner.accountID) }
            guard let hat = hats.first(where: { $0.owner == owner }) else {
                throw CodexError.foreignLogin(CodexAuth(data: live)?.identity?.email ?? owner.accountID)
            }
            try checkThatItMayLeave(owner)
            let leaving = heldFromRelogin[hat.id] ?? held[hat.id] ?? live
            try world.keychain.writeVerified(leaving, to: Slot.codexParked(hat.id), label: hat.title)
            Journal.log("codex.park.outgoing", [
                "hat": String(hat.id.prefix(8)),
                "payload": Journal.fingerprint(leaving),
                "renewedInMemory": String(leaving != live),
            ])
            try checkThatItMayLeave(owner)
            forget(hat.id)
            outgoing = hat
            parked = leaving
            return .write
        }
        noteWornHere(target.id)
        guard written else { return .alreadyWorn(target.id) }
        forget(target.id)
        Journal.log("codex.wear.done", ["target": String(target.id.prefix(8)), "now": Journal.fingerprint(incoming)])
        world.rereadServiceLogin?(target.id, incoming)
        hush?.noteTheDiskTouched()

        return .worn(target: target.id, outgoing: outgoing?.id, parked: parked)
    }

    func replaceLive(with data: Data, for target: CodexTicket, hush: CodexWriteJob?) throws -> CodexWorn? {
        var replaced = false
        let written = try swapLive(in: data, hush: hush) { live in
            if let live, try ownerOf(live) != target.owner { return .keep }
            replaced = true
            return live == data ? .keep : .write
        }
        guard replaced else {
            Journal.log("codex.relogin.liveWornByAnother", ["target": String(target.id.prefix(8))])
            return nil
        }
        noteWornHere(target.id)
        guard written else { return .alreadyWorn(target.id) }
        world.rereadServiceLogin?(target.id, data)
        hush?.noteTheDiskTouched()

        return .worn(target: target.id, outgoing: nil, parked: nil)
    }

    private func ownerOf(_ live: Data) throws -> CodexOwner {
        guard let owner = CodexAuth(data: live)?.owner else { throw CodexError.liveUnusable("it names no owner") }
        return owner
    }
}
