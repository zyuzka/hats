import Foundation

extension AutoSwitchPolicy {
    func decide(afterTheEndOf login: EndedLogin, world: AutoSwitchWorld, at now: Date) -> AutoSwitchDecision {
        guard isOn else { return .hold }
        let known = getReadingsForChoosing(
            world.readings.filter { $0.key != login.hat },
            roomSeenAt: world.roomSeenAt,
            at: now
        )
        if let next = nextHat(after: login.hat, among: world.eligible, readings: known) {
            return .fireAfterTheEnd(to: next, of: login)
        }
        let by = strandedBy(
            after: login.hat,
            among: world.eligible,
            blocked: world.blocked,
            onVacation: world.onVacation,
            readings: known,
            at: now
        )

        return .nowhereToGo(.loginEnded(login, by))
    }
}

extension AutoSwitchWorld {
    func after(_ login: EndedLogin?) -> AutoSwitchWorld {
        guard let login else { return self }
        var world = self
        world.endedLogin = login
        world.wearing = login.hat
        world.onVacation = onVacation.filter { $0.id != login.hat }

        return world
    }
}

extension AutoSwitchRecord {
    static func afterTheEnd(of login: EndedLogin, to id: String, at now: Date) -> AutoSwitchRecord {
        AutoSwitchRecord(
            firedAt: now,
            from: login.hat,
            to: id,
            limit: nil,
            resetsAt: nil,
            hasTheLoginEnded: true
        )
    }

    var offersToSwitchBack: Bool { hasTheLoginEnded != true }
}

extension AutoSwitchOutcome {
    func getSwitch(from result: Result<Bool, Error>) -> Result<Bool, Error> {
        guard case .fireAfterTheEnd = decision, case .failure(let error) = result, error is WornButNotSaved else {
            return result
        }

        return .success(true)
    }
}

extension AutoSwitchWarning {
    static func whileTheEndedHatStays(
        _ policy: AutoSwitchPolicy,
        world: AutoSwitchWorld,
        holding: AutoSwitchHold?
    ) -> AutoSwitchWarning? {
        guard world.blindness.landedAPoll, let login = world.endedLogin else { return nil }
        guard policy.isOn else { return .loginEnded(login, .switchIsOff) }
        switch holding {
        case .keychainSilent, .hatsWaitForTheKeychain, .hatsWaitForARenewedLogin:
            return holding.map { .loginEnded(login, .nextHatWaits($0)) }
        default:
            return nil
        }
    }

    var isAboutAnEndedLogin: Bool {
        guard case .loginEnded = self else { return false }

        return true
    }
}
