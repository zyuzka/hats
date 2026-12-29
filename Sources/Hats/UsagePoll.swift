import Foundation

extension AutoSwitchWatch {
    enum PollStep: Equatable {
        case fetch(String)
        case renew(String, [String])
        case trouble(UsageTrouble)

        var tokenToFetchWith: String? {
            guard case .fetch(let token) = self else { return nil }

            return token
        }
    }

    static func step(for payload: CredentialPayload, isWearing: Bool, at now: Date) -> PollStep {
        if payload.hasAUsableAccessToken(at: now), let token = payload.accessToken {
            return .fetch(token)
        }
        let hasAToken = !(payload.accessToken ?? "").isEmpty
        guard !isWearing else { return .trouble(hasAToken ? .tokenExpired : .noTokenStored) }
        guard let refreshToken = payload.refreshTokenStillGoodForARenewal(at: now) else {
            return .trouble(hasAToken ? .parkedNeedsLogin : .noTokenStored)
        }

        return .renew(refreshToken, payload.scopes)
    }

    static func fetched(_ hats: Hats, world: UsageWorld) -> Batch {
        var batch = Batch()
        batch.configuration = world.configuration()
        batch.owners = world.memory.owners
        batch.refusalsKnown = world.memory.refused.mapValues(\.number)
        batch.parkedSlots = Set(hats.filter { !$0.isWearing }.map { Slot.parked($0.id) })
        for hat in hats.filter(\.isWearing) + hats.filter({ !$0.isWearing }) {
            guard let slot = Self.findSlot(of: hat, in: &batch, world: world) else { continue }
            Self.ask(for: hat, with: slot, in: &batch, world: world)
        }
        Self.noteTheRememberedLogin(of: hats, in: &batch, world: world)

        return batch
    }

    private static func findSlot(
        of hat: (id: String, isWearing: Bool),
        in batch: inout Batch,
        world: UsageWorld
    ) -> (service: String, raw: Data)? {
        let slot = hat.isWearing ? batch.configuration?.credentialService : Slot.parked(hat.id)
        if hat.isWearing { batch.liveSlot = slot }
        guard let service = slot else {
            batch.troubles[hat.id] = .liveSlotUnknown
            return nil
        }
        let stored: Data?
        do {
            stored = try world.readForTheUsage(service, isWearing: hat.isWearing)
        } catch {
            batch.troubles[hat.id] = error.isASilentKeychain ? .credentialUnanswered : .credentialUnreadable
            return nil
        }
        if hat.isWearing { batch.noteTheLiveLogin(stored, of: hat.id, at: world.now()) }
        guard let raw = stored else {
            batch.troubles[hat.id] = .nothingStored
            Self.releaseTheHeldRenewals(of: service, because: "the slot is empty", world: world)
            return nil
        }
        guard !hat.isWearing else { return (service, raw) }
        batch.refreshTokens[service] = CredentialPayload(raw: raw).oauth?.refreshToken ?? ""
        switch Self.setHeldRenewals(over: raw, in: service, for: hat.id, in: &batch, world: world) {
        case .goOn(let current):
            batch.refreshTokens[service] = CredentialPayload(raw: current).oauth?.refreshToken ?? ""
            return (service, current)
        case .trouble(let trouble):
            batch.logins[hat.id] = SeenLogin(token: CredentialPayload(raw: raw).accessToken, isWorn: false)
            batch.troubles[hat.id] = trouble
            return nil
        }
    }

    private static func ask(
        for hat: (id: String, isWearing: Bool),
        with slot: (service: String, raw: Data),
        in batch: inout Batch,
        world: UsageWorld
    ) {
        let payload = CredentialPayload(raw: slot.raw)
        let login = SeenLogin(token: payload.accessToken, isWorn: hat.isWearing)
        batch.logins[hat.id] = login
        let mayAsk = world.mayAsk(hat.id, login)
        let step = Self.step(for: payload, isWearing: hat.isWearing, at: world.now())
        let owner = Self.findAnotherOwner(
            of: login,
            askingWith: mayAsk ? step.tokenToFetchWith : nil,
            for: hat,
            in: &batch,
            world: world
        )
        if let owner, !hat.isWearing { return batch.refuse(hat.id, asTheLoginOf: owner) }
        if hat.isWearing, batch.ownerships[hat.id]?.isOfAnotherAccount == true { batch.mustRereadTheName = true }
        switch step {
        case .trouble(let trouble):
            batch.troubles[hat.id] = trouble
        case .fetch(let token):
            batch.setLiveCredential(
                from: token,
                of: hat.id,
                isWearing: hat.isWearing
            )
            guard mayAsk else { return }
            Self.askForTheUsage(
                with: token,
                of: hat.id,
                in: &batch,
                isWearing: hat.isWearing,
                world: world
            )
        case .renew(let refreshToken, let scopes):
            guard mayAsk else { return }
            Self.recordAfterARenewal(
                (refreshToken, scopes),
                in: slot.service,
                for: hat.id,
                in: &batch,
                world: world
            )
        }
    }

    static func askForTheUsage(
        with token: String,
        of id: String,
        in batch: inout Batch,
        isWearing: Bool,
        world: UsageWorld
    ) {
        let askedAt = world.now()
        Self.record(world.usage(token), for: id, in: &batch, isWearing: isWearing)
        if batch.readings[id] != nil { batch.answered[id] = AnswerTime(askedAt: askedAt, readAt: world.now()) }
    }

    static func record(
        _ outcome: UsageFetch,
        for id: String,
        in batch: inout Batch,
        isWearing: Bool = true
    ) {
        batch.record(outcome, for: id, isWearing: isWearing)
    }
}
