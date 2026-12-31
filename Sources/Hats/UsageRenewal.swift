import Foundation

extension AutoSwitchWatch {
    enum RenewalStep: Equatable {
        case minted(RenewedLogin)
        case notStored(RenewedLogin, UsageTrouble, detail: String?)
        case carriedByTheLiveSlot(RenewedLogin, UsageTrouble)
        case slotMoved(RenewedLogin, UsageTrouble)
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
        in slot: (service: String, raw: Data),
        for id: String,
        in batch: inout Batch,
        world: UsageWorld
    ) {
        switch Self.getRenewalStep(renewal, in: slot.service, knowing: batch, world: world) {
        case .minted(let login):
            if let stored = CredentialRewrite.merged(slot.raw, with: login) {
                batch.noteTheSize(of: stored, storedFor: id, in: world)
            }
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
            Self.askForTheUsage(
                with: login.accessToken,
                of: id,
                in: &batch,
                isWearing: false,
                world: world
            )
        case .notStored(_, let trouble, _), .carriedByTheLiveSlot(_, let trouble), .slotMoved(_, let trouble):
            batch.troubles[id] = trouble
        case .trouble(let trouble):
            batch.troubles[id] = trouble
            if trouble == .parkedNeedsLogin { batch.waiting.insert(id) }
        }
    }

    private static func getRenewalStep(
        _ renewal: (refreshToken: String, scopes: [String]),
        in service: String,
        knowing batch: Batch,
        world: UsageWorld
    ) -> RenewalStep {
        let token = renewal.refreshToken
        guard world.renewals.hasClaimed(token) else {
            world.log("renew.notAttempted", ["reason": "a switch is using this login", "slot": service])
            return .trouble(.renewalSkipped("a switch is using this login"))
        }
        defer { world.renewals.endTheClaim(of: token) }
        let step = Self.renewed(token, scopes: renewal.scopes, in: service, world: world)
        var others = batch
        others.parkedSlots.remove(service)
        let hold = { [others] (login: RenewedLogin, unwritten: String?, isStored: Bool) in
            Self.hold(
                HeldLogin(login: login, sentWith: token),
                unwrittenIn: unwritten,
                isStored: isStored,
                among: others,
                world: world
            )
        }
        switch step {
        case .minted(let login):
            hold(login, nil, true)
        case .notStored(let login, _, _), .carriedByTheLiveSlot(let login, _):
            hold(login, service, false)
        case .slotMoved(let login, _):
            hold(login, nil, false)
        case .trouble:
            break
        }

        return step
    }

    private static func hold(
        _ held: HeldLogin,
        unwrittenIn service: String?,
        isStored: Bool,
        among others: Batch,
        world: UsageWorld
    ) {
        let carriers = others.parkedSlots.filter { others.refreshTokens[$0] == held.sentWith }
        let unread = others.parkedSlots.filter { others.refreshTokens[$0] == nil }
        let unwritten = isStored ? carriers : carriers.union(service.map { [$0] } ?? [])
        world.renewals.hold(held, waiting: unread, unwritten: unwritten, isStored: isStored)
        guard !unwritten.isEmpty || (!isStored && !unread.isEmpty) else { return }
        world.log("renew.held", [
            "login": GatewayCredential.fingerprint(held.login.accessToken),
            "slots": unwritten.isEmpty ? "-" : unwritten.sorted().joined(separator: " "),
            "stored": String(isStored),
        ])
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
            if login.refreshToken != refreshToken { world.renewals.noteExchanged(refreshToken, in: service) }
            return world.writer.getStep(writing: HeldLogin(login: login, sentWith: refreshToken), in: service)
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
        world.writer.getStandingOfTheLiveSlot(refreshToken)
    }
}
