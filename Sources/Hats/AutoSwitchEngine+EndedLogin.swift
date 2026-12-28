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

    func shuttingOut(_ dead: [ShutOutHat]) -> AutoSwitchWorld {
        let ids = Set(dead.map(\.id))
        var world = self
        world.eligible = eligible.filter { !ids.contains($0) }
        world.blocked = blocked.filter { !ids.contains($0.id) } + dead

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
            cause: .loginEnded
        )
    }

    var offersToSwitchBack: Bool { cause != .loginEnded }
}

extension AutoSwitchWarning {
    static func whileTheSwitchIsOff(_ policy: AutoSwitchPolicy, world: AutoSwitchWorld) -> AutoSwitchWarning? {
        guard !policy.isOn, world.blindness.landedAPoll, let login = world.endedLogin else { return nil }

        return .loginEnded(login, nil)
    }

    var isAboutAnEndedLogin: Bool {
        guard case .loginEnded = self else { return false }

        return true
    }
}
