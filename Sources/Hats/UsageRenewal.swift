import Foundation

extension AutoSwitchWatch {
    enum RenewalStep: Equatable {
        case minted(RenewedLogin)
        case trouble(UsageTrouble)
    }

    enum LiveSlotStanding: Equatable {
        case doesNotCarryIt
        case carriesIt
        case cannotBeRead
        case silent
        case sessionsUnread
    }

    static func recordAfterARenewal(
        _ renewal: (refreshToken: String, scopes: [String]),
        in service: String,
        for id: String,
        in batch: inout Batch,
        world: UsageWorld
    ) {
        switch Self.renewed(renewal.refreshToken, scopes: renewal.scopes, in: service, world: world) {
        case .minted(let login):
            batch.renewals[id] = login
            batch.logins[id] = SeenLogin(token: login.accessToken, isWorn: false)
            Self.record(world.usage(login.accessToken), for: id, in: &batch, isWearing: false)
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
            return .renewalSkipped("the hat is worn, so the CLI renews this login itself")
        case .cannotBeRead:
            world.log("renew.notAttempted", ["reason": "the worn login could not be read", "slot": service])
            return .renewalSkipped("the worn login could not be checked")
        case .silent:
            world.log("renew.notAttempted", ["reason": "the keychain is silent about the worn login", "slot": service])
            return .credentialUnanswered
        case .sessionsUnread:
            world.log("renew.notAttempted", ["reason": "the running sessions could not be listed", "slot": service])
            return .sessionsUnread
        case .doesNotCarryIt:
            return nil
        }
    }

    static func standingOfTheLiveSlot(_ refreshToken: String, world: UsageWorld) -> LiveSlotStanding {
        guard let slots = world.sessionSlots() else { return .sessionsUnread }
        var standings: [LiveSlotStanding] = []
        for slot in slots {
            let standing = Self.getStanding(
                of: refreshToken,
                in: slot,
                world: world
            )
            guard standing != .carriesIt else { return .carriesIt }
            standings.append(standing)
        }

        return [.cannotBeRead, .silent].first { standings.contains($0) } ?? .doesNotCarryIt
    }

    private static func getStanding(
        of refreshToken: String,
        in slot: String,
        world: UsageWorld
    ) -> LiveSlotStanding {
        let live: Data?
        do {
            live = try world.readUnlessWaiting(slot)
        } catch {
            return error.isASilentKeychain ? .silent : .cannotBeRead
        }
        guard let live else { return .doesNotCarryIt }

        return CredentialRewrite.matches(refreshToken, in: live) ? .carriesIt : .doesNotCarryIt
    }
}
