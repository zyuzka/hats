import Foundation

extension AutoSwitchWatch {
    enum RenewalStep: Equatable {
        case minted(RenewedLogin)
        case notStored(RenewedLogin, UsageTrouble)
        case slotMoved(RenewedLogin, UsageTrouble)
        case trouble(UsageTrouble)
    }

    enum LiveSlotStanding: Equatable {
        case doesNotCarryIt
        case carriesIt
        case cannotBeRead
        case silent
    }

    static func recordAfterARenewal(
        _ renewal: (refreshToken: String, scopes: [String]),
        in service: String,
        for id: String,
        in batch: inout Batch,
        world: UsageWorld
    ) {
        let others = batch.parkedSlots.subtracting([service])
        switch Self.renewed(renewal.refreshToken, scopes: renewal.scopes, in: service, world: world) {
        case .minted(let login):
            Self.hold((login, renewal.refreshToken), for: others, isStored: true, in: &batch, world: world)
            let seen = SeenLogin(token: login.accessToken, isWorn: false)
            batch.logins[id] = seen
            if let owner = Self.findAnotherOwner(
                of: seen,
                askingWith: login.accessToken,
                for: (id, false),
                in: &batch,
                world: world
            ) {
                batch.refuse(id, asTheLoginOf: owner)
                return
            }
            batch.renewals[id] = login
            Self.record(world.usage(login.accessToken), for: id, in: &batch, isWearing: false)
        case .notStored(let login, let trouble):
            let slots = others.union([service])
            Self.hold((login, renewal.refreshToken), for: slots, isStored: false, in: &batch, world: world)
            batch.troubles[id] = trouble
        case .slotMoved(let login, let trouble):
            Self.hold((login, renewal.refreshToken), for: others, isStored: false, in: &batch, world: world)
            batch.troubles[id] = trouble
        case .trouble(let trouble):
            batch.troubles[id] = trouble
            if trouble == .parkedNeedsLogin { batch.waiting.insert(id) }
        }
    }

    static func renewed(_ refreshToken: String,
                        scopes: [String],
                        in service: String,
                        world: UsageWorld) -> RenewalStep {
        if let refusal = Self.refusalBeforeSpending(refreshToken, in: service, world: world) {
            return .trouble(refusal)
        }
        switch world.renew(refreshToken, scopes) {
        case .needsLogin:
            world.log("renew.refused", ["slot": service])
            return .trouble(.parkedNeedsLogin)
        case .failed(let reason):
            world.log("renew.failed", ["reason": reason, "slot": service])
            return .trouble(.renewalFailed(reason))
        case .renewed(let login):
            return Self.stored(login, sentWith: refreshToken, in: service, world: world)
        }
    }

    private static func refusalBeforeSpending(_ refreshToken: String,
                                              in service: String,
                                              world: UsageWorld) -> UsageTrouble? {
        switch Self.standingOfTheLiveSlot(refreshToken, world: world) {
        case .carriesIt:
            world.log("renew.notAttempted", ["reason": "the hat is worn", "slot": service])
            return .renewalFailed("the hat is worn, so the CLI renews this login itself")
        case .cannotBeRead:
            world.log("renew.notAttempted", ["reason": "the worn login could not be read", "slot": service])
            return .renewalFailed("the worn login could not be checked")
        case .silent:
            world.log("renew.notAttempted", ["reason": "the keychain is silent about the worn login", "slot": service])
            return .credentialUnanswered
        case .doesNotCarryIt:
            return nil
        }
    }

    static func standingOfTheLiveSlot(_ refreshToken: String, world: UsageWorld) -> LiveSlotStanding {
        guard let liveSlot = world.liveSlot() else { return .doesNotCarryIt }
        let live: Data?
        do {
            live = try world.readUnlessWaiting(liveSlot)
        } catch {
            return error.isASilentKeychain ? .silent : .cannotBeRead
        }
        guard let live else { return .doesNotCarryIt }

        return CredentialRewrite.matches(refreshToken, in: live) ? .carriesIt : .doesNotCarryIt
    }
}
