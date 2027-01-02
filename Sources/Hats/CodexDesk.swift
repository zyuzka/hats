import Foundation

final class CodexDesk {
    static let lostBeforeTheSave = "the renewed login was not saved before Hats quit"

    let world: CodexWorld
    var interval: TimeInterval = 300
    var encode: (CodexAuth) throws -> Data = { try $0.data() }

    var held: [String: Data] = [:]
    private var heldFields: [String: CodexRenewal.Fields] = [:]
    var backoff = RenewalBackoff()
    var pausedFor: [String: String] = [:]
    let refusals = CodexRefusedLogins()
    var heldFromRelogin: [String: Data] = [:]
    var rereadTheGatewayLogin: (() -> Void)?
    private var worn: String?
    private let unsavedLock = NSLock()
    private var unsaved: [String: String?] = [:]

    init(world: CodexWorld) { self.world = world }

    func noteWorn(_ id: String?) {
        world.run { [self] in worn = id }
    }

    func renew(_ hats: [CodexTicket], forcing: Set<String> = [], then: @escaping ([CodexRenewed]) -> Void) {
        world.run { [self] in
            let results = hats.compactMap { renewOne($0, forced: forcing.contains($0.id)) }
            world.onMain { then(results) }
        }
    }

    func heldOrStored(_ hat: CodexTicket) throws -> Data {
        if let pending = held[hat.id] { return pending }
        guard let stored = try world.keychain.read(Slot.codexParked(hat.id)) else {
            throw CodexError.notStoredYet(hat.title)
        }

        return stored
    }

    func mustWaitForTheSlot(of hat: CodexTicket, since start: Date) -> Bool {
        guard held[hat.id] == nil else { return false }

        return world.keychain.mustWait(
            Slot.codexParked(hat.id),
            at: world.now(),
            since: start
        )
    }

    func forgetTheRemoved(_ id: String) {
        world.run { [self] in forget(id) }
    }

    func forget(_ id: String) {
        held.removeValue(forKey: id)
        heldFields.removeValue(forKey: id)
        heldFromRelogin.removeValue(forKey: id)
        mark(id, unsaved: false)
        backoff.succeeded(id)
    }

    func noteWornHere(_ id: String) { worn = id }

    func isStillWorn(_ id: String, among hats: [CodexTicket]) -> Bool {
        guard worn == id, let owner = hats.first(where: { $0.id == id })?.owner else { return false }

        return (try? world.home.readLive()).flatMap { $0 }.flatMap { CodexAuth(data: $0)?.owner } == owner
    }

    func heldIDs() -> [String] {
        unsavedLock.lock()
        defer { unsavedLock.unlock() }

        return unsaved.keys.sorted()
    }

    func findLostAnswers() -> [CodexRenewed] {
        unsavedLock.lock()
        defer { unsavedLock.unlock() }

        return unsaved.sorted { $0.key < $1.key }.map { id, spent in
            .needsSignIn(id, CodexRefusedLogin(why: Self.lostBeforeTheSave, mark: spent))
        }
    }

    func mark(_ id: String, unsaved isUnsaved: Bool, spending spent: String? = nil) {
        unsavedLock.lock()
        defer { unsavedLock.unlock() }
        if isUnsaved { unsaved.updateValue(spent, forKey: id) } else { unsaved.removeValue(forKey: id) }
    }

    func renewOne(_ hat: CodexTicket, forced: Bool) -> CodexRenewed? {
        guard hat.id != worn, !hat.needsSignIn || hat.refusedAt != nil else { return nil }
        if let pending = held[hat.id] { return save(pending, for: hat) }
        let now = world.now()
        guard !mustWaitForTheSlot(of: hat, since: .distantPast) else { return nil }
        guard let stored = try? world.keychain.read(Slot.codexParked(hat.id)),
              let auth = CodexAuth(data: stored), auth.owner == hat.owner,
              let refresh = auth.refreshToken else { return nil }
        if let fields = heldFields[hat.id] { return settle(.renewed(fields), for: hat, auth: auth, at: now) }
        if let refusal = findRefusal(of: auth, for: hat), refusal.isBlocking {
            return hat.needsSignIn ? nil : .needsSignIn(hat.id, refusal.login)
        }
        if hat.needsSignIn, hat.isFreedFromTheRefusal(by: auth) { return .renewed(hat.id, stored) }
        guard backoff.allows(hat.id, at: now) else { return nil }
        guard forced || CodexRenewal.isDue(auth, at: now) else { return nil }
        let reply = world.send(CodexRenewal.request(refreshToken: refresh))

        return settle(CodexRenewal.answer(status: reply.status, body: reply.body), for: hat, auth: auth, at: now)
    }

    private func settle(_ answer: CodexRenewal.Answer, for hat: CodexTicket, auth: CodexAuth, at now: Date)
        -> CodexRenewed {
        switch answer {
        case .needsSignIn(let why):
            Journal.log("codex.renew.needsSignIn", ["hat": String(hat.id.prefix(8)), "reason": why])
            backoff.succeeded(hat.id)
            return .needsSignIn(hat.id, noteRefused(auth, of: hat, because: why, isFinal: true))
        case .refusedWithoutACode(let why):
            Journal.log("codex.renew.needsSignIn", ["hat": String(hat.id.prefix(8)), "reason": why])
            pause(hat, afterSending: auth, at: now)
            return .needsSignIn(hat.id, CodexRefusedLogin(why: why, mark: nil))
        case .failed(let why):
            Journal.log("codex.renew.failed", ["hat": String(hat.id.prefix(8)), "reason": why])
            pause(hat, afterSending: auth, at: now)
            return .failed(hat.id, why)
        case .renewed(let fields):
            refusals.forget(auth.renewalMark, of: hat.id)
            switch CodexRenewal.merge(fields, into: auth, owner: hat.owner, at: world.now(), encode: encode) {
            case .wrongOwner:
                Journal.log("codex.renew.wrongOwner", ["hat": String(hat.id.prefix(8))])
                heldFields.removeValue(forKey: hat.id)
                backoff.succeeded(hat.id)
                let why = "the renewed login names another account"
                return .needsSignIn(hat.id, noteRefused(auth, of: hat, because: why, isFinal: true))
            case .unreadableOwner:
                Journal.log("codex.renew.ownerUnreadable", ["hat": String(hat.id.prefix(8))])
                heldFields.removeValue(forKey: hat.id)
                pause(hat, afterSending: auth, at: now)
                return .failed(hat.id, "the renewed login names no account")
            case .unwritable:
                Journal.log("codex.renew.notEncoded", ["hat": String(hat.id.prefix(8))])
                heldFields[hat.id] = fields
                mark(hat.id, unsaved: true, spending: fields.getSpentMark(of: auth))
                pause(hat, afterSending: auth, at: now)
                return .notSaved(hat.id)
            case .merged(let data):
                heldFields.removeValue(forKey: hat.id)
                held[hat.id] = data
                mark(hat.id, unsaved: true, spending: fields.getSpentMark(of: auth))
                return save(data, for: hat)
            }
        }
    }

    private func save(_ data: Data, for hat: CodexTicket) -> CodexRenewed {
        do {
            try world.keychain.writeVerified(data, to: Slot.codexParked(hat.id), label: hat.title)
        } catch {
            Journal.log("codex.renew.notSaved", [
                "hat": String(hat.id.prefix(8)),
                "reason": error.localizedDescription,
            ])
            return .notSaved(hat.id)
        }
        held.removeValue(forKey: hat.id)
        mark(hat.id, unsaved: false)
        backoff.succeeded(hat.id)
        Journal.log("codex.renew.saved", ["hat": String(hat.id.prefix(8)), "payload": Journal.fingerprint(data)])

        return .renewed(hat.id, data)
    }
}
