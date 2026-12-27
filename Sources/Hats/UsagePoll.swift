import Foundation

extension AutoSwitchWatch {
    enum PollStep: Equatable {
        case fetch(String)
        case renew(String, [String])
        case trouble(UsageTrouble)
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
        let reads = SlotReads(world: world)
        var world = world
        world.read = reads.getValue
        for hat in hats.filter(\.isWearing) + hats.filter({ !$0.isWearing }) {
            let slot = hat.isWearing ? world.liveSlot() : Slot.parked(hat.id)
            if hat.isWearing { batch.liveSlot = slot }
            guard let service = slot else {
                batch.troubles[hat.id] = .liveSlotUnknown
                continue
            }
            let stored: Data?
            do {
                stored = try world.read(service)
            } catch {
                batch.recordUnread(hat.id, because: error)
                continue
            }
            guard let raw = stored else {
                batch.troubles[hat.id] = .nothingStored
                continue
            }
            let payload = CredentialPayload(raw: raw)
            let login = SeenLogin(token: payload.accessToken, isWorn: hat.isWearing)
            batch.logins[hat.id] = login
            let mayAsk = world.mayAsk(hat.id, login)
            switch Self.step(for: payload, isWearing: hat.isWearing, at: world.now()) {
            case .trouble(let trouble):
                batch.troubles[hat.id] = trouble
            case .fetch(let token):
                batch.setLiveCredential(
                    from: token,
                    of: hat.id,
                    isWearing: hat.isWearing
                )
                guard mayAsk else { continue }
                Self.record(
                    world.usage(token),
                    for: hat.id,
                    in: &batch,
                    isWearing: hat.isWearing
                )
            case .renew(let refreshToken, let scopes):
                guard mayAsk else { continue }
                Self.recordAfterARenewal(
                    (refreshToken, scopes),
                    in: service,
                    for: hat.id,
                    in: &batch,
                    world: world
                )
            }
            if batch.readings[hat.id] != nil { batch.readAt[hat.id] = world.now() }
        }
        batch.answeredSlots = reads.answered
        batch.unansweredSlots = reads.unanswered

        return batch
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
