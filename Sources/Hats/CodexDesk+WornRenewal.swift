import Foundation

extension CodexDesk {
    static let codexWriteStep: TimeInterval = 0.5

    func getWornRenewalUpToTheWait(_ hat: CodexTicket, refused: String?, hush: CodexWriteJob?) -> CodexWornNext {
        switch findTheWornRenewalStep(hat, refused: refused) {
        case .settled(let outcome):
            return .done(outcome)
        case .afterTheSignInAgain:
            return .done(.failed("a sign-in again of the hat is still pending"))
        case .refusedJustNow(let auth, let login):
            return .askCodex(auth, login)
        case .write(let data, let old):
            return .done(writeWorn(data, for: hat, replacing: old, hush: hush))
        case .refresh(let refresh, let auth, let now):
            let reply = world.send(CodexRenewal.request(refreshToken: refresh))
            let answer = CodexRenewal.answer(status: reply.status, body: reply.body)

            return settleWorn(answer, for: hat, sent: auth, at: now, hush: hush)
        }
    }

    func findTheWornRenewalStep(_ hat: CodexTicket, refused: String?) -> CodexWornStep {
        let live: Data
        do {
            guard let read = try world.home.readLiveChecked() else { return .settled(.elsewhere) }
            live = read
        } catch {
            return .settled(.failed(error.localizedDescription))
        }
        guard let auth = CodexAuth(data: live), auth.owner == hat.owner else { return .settled(.elsewhere) }
        if let refused, auth.accessToken != refused { return .settled(.fresh(live)) }
        if heldFromRelogin[hat.id] != nil { return refused == nil ? .settled(.notDue(live)) : .afterTheSignInAgain }
        if let pending = held[hat.id] { return .write(pending, auth) }
        let now = world.now()
        if let refusal = findRefusal(of: auth, for: hat) {
            guard refusal.isFinal else { return .refusedJustNow(auth, refusal.login) }
            if refusal.isBlocking || !backoff.allows(hat.id, at: now) {
                return .settled(.needsSignIn(refusal.login))
            }
        }
        if refused == nil, !CodexRenewal.isDue(auth, at: now) { return .settled(.notDue(live)) }
        guard let refresh = auth.refreshToken else {
            let why = "the live login has no refresh token"
            return .settled(.needsSignIn(CodexRefusedLogin(why: why, mark: nil)))
        }
        guard refused != nil || backoff.allows(hat.id, at: now) else { return .settled(.notDue(live)) }

        return .refresh(refresh, auth, now)
    }

    private func settleWorn(
        _ answer: CodexRenewal.Answer,
        for hat: CodexTicket,
        sent auth: CodexAuth,
        at now: Date,
        hush: CodexWriteJob?
    ) -> CodexWornNext {
        switch answer {
        case .renewed(let fields):
            refusals.forget(auth.renewalMark, of: hat.id)
            switch CodexRenewal.merge(fields, into: auth, owner: hat.owner, at: world.now(), encode: encode) {
            case .wrongOwner:
                Journal.log("codex.wornRenew.wrongOwner", ["hat": String(hat.id.prefix(8))])
                let why = "the renewed login names another account"
                return .done(.needsSignIn(noteRefused(auth, of: hat, because: why, isFinal: true)))
            case .unreadableOwner:
                Journal.log("codex.wornRenew.ownerUnreadable", ["hat": String(hat.id.prefix(8))])
                pause(hat, afterSending: auth, at: now)
                return .done(.failed("the renewed login names no account"))
            case .unwritable:
                Journal.log("codex.wornRenew.notEncoded", ["hat": String(hat.id.prefix(8))])
                return .done(.failed("the renewed login could not be encoded"))
            case .merged(let data):
                held[hat.id] = data
                mark(hat.id, unsaved: true, spending: fields.getSpentMark(of: auth))
                return .done(writeWorn(data, for: hat, replacing: auth, hush: hush))
            }
        case .needsSignIn(let why):
            Journal.log("codex.wornRenew.refused", ["hat": String(hat.id.prefix(8)), "reason": why])
            return .askCodex(auth, noteRefused(auth, of: hat, because: why, isFinal: false))
        case .refusedWithoutACode(let why):
            Journal.log("codex.wornRenew.refused", ["hat": String(hat.id.prefix(8)), "reason": why])
            pause(hat, afterSending: auth, at: now)
            return waitForCodex(after: auth, refusedWithoutACode: why, for: hat)
        case .failed(let why):
            Journal.log("codex.wornRenew.failed", ["hat": String(hat.id.prefix(8)), "reason": why])
            pause(hat, afterSending: auth, at: now)
            return .done(.failed(why))
        }
    }

    func writeWorn(
        _ data: Data,
        for hat: CodexTicket,
        replacing old: CodexAuth,
        hush: CodexWriteJob?
    ) -> CodexWornRenewal {
        var outcome = CodexWornRenewal.fresh(data)
        do {
            let written = try swapLive(in: data, hush: hush) { current in
                guard let current, let now = CodexAuth(data: current), now.owner == hat.owner else {
                    try world.keychain.writeVerified(data, to: Slot.codexParked(hat.id), label: hat.title)
                    Journal.log("codex.wornRenew.parkedElsewhere", ["hat": String(hat.id.prefix(8))])
                    outcome = .elsewhere
                    return .keep
                }
                guard now.accessToken == old.accessToken, now.refreshToken == old.refreshToken else {
                    Journal.log("codex.wornRenew.codexWasFirst", ["hat": String(hat.id.prefix(8))])
                    outcome = .fresh(current)
                    return .keep
                }
                return .write
            }
            if written {
                saveToTheSlot(data, for: hat)
                world.rereadServiceLogin?(hat.id, data)
                hush?.noteTheDiskTouched()
            }
        } catch {
            Journal.log("codex.wornRenew.notWritten", [
                "hat": String(hat.id.prefix(8)),
                "reason": error.localizedDescription,
            ])
            return .failed(error.localizedDescription)
        }
        held.removeValue(forKey: hat.id)
        mark(hat.id, unsaved: false)
        backoff.succeeded(hat.id)

        return outcome
    }

    private func saveToTheSlot(_ data: Data, for hat: CodexTicket) {
        do {
            try world.keychain.writeVerified(data, to: Slot.codexParked(hat.id), label: hat.title)
            Journal.log("codex.wornRenew.saved", [
                "hat": String(hat.id.prefix(8)),
                "payload": Journal.fingerprint(data),
            ])
        } catch {
            Journal.log("codex.wornRenew.slotNotSaved", [
                "hat": String(hat.id.prefix(8)),
                "reason": error.localizedDescription,
            ])
        }
    }
}
