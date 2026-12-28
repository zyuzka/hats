import Foundation

struct WornLogin: Codable, Equatable {
    let hat: String
    let slot: String
    let endsAt: Date?

    static func of(_ sighting: LiveLoginSighting?) -> WornLogin? {
        guard let sighting, let hat = sighting.hat, case .good(let endsAt) = sighting.state else { return nil }

        return WornLogin(hat: hat, slot: sighting.slot, endsAt: endsAt)
    }
}

struct WornLoginSight {
    let seen: LiveLoginSighting?
    let worn: String?
    let active: String?
    let remembered: WornLogin?

    func findHat() -> String? {
        guard let seen, let id = worn ?? active else { return nil }
        guard seen.hat == id || (seen.hat == nil && worn == nil) else { return nil }

        return id
    }

    func getEnd(of hat: Account) -> Date? {
        remembered?.hat == hat.id ? remembered?.endsAt : hat.refreshExpiresAt
    }
}

struct EndedLogin: Equatable {
    let hat: String
    let title: String

    static func find(_ sight: WornLoginSight, among hats: [Account], at now: Date) -> EndedLogin? {
        guard let seen = sight.seen, case .spent(let said) = seen.state,
              let id = sight.findHat(),
              let hat = hats.first(where: { $0.id == id }) else { return nil }
        let isOfAnotherSlot = sight.remembered?.hat == id && sight.remembered?.slot != seen.slot
        let known = isOfAnotherSlot ? nil : sight.getEnd(of: hat)
        guard let endedAt = said ?? known, endedAt <= now else { return nil }

        return EndedLogin(hat: id, title: hat.title)
    }
}

struct LoginEnd: Equatable {
    static let warnsBefore: TimeInterval = 24 * 3600

    let hat: String
    let title: String
    let endsAt: Date

    static func isSoon(_ endsAt: Date, at now: Date) -> Bool {
        let remaining = endsAt.timeIntervalSince(now)

        return remaining > 0 && remaining < warnsBefore
    }

    static func findSoon(_ sight: WornLoginSight, among hats: [Account], at now: Date) -> [LoginEnd] {
        let loggedOut = sight.seen?.state.isSpent == true ? sight.findHat() : nil

        return hats.compactMap { hat in
            guard hat.id != loggedOut, hat.id == sight.worn || hat.blocker(at: now) == nil,
                  let endsAt = sight.getEnd(of: hat), isSoon(endsAt, at: now) else { return nil }

            return LoginEnd(hat: hat.id, title: hat.title, endsAt: endsAt)
        }
    }
}

struct ToldLoginEnds: Codable, Equatable {
    static let sameEndWithin: TimeInterval = 3600

    private var soon: [String: Date] = [:]
    private var ended: Set<String> = []

    mutating func takeUntold(_ ends: [LoginEnd]) -> [LoginEnd] {
        let untold = ends.filter { end in
            soon[end.hat].map { abs($0.timeIntervalSince(end.endsAt)) > Self.sameEndWithin } ?? true
        }
        for end in untold { soon[end.hat] = end.endsAt }

        return untold
    }

    mutating func takeUntold(_ warning: AutoSwitchWarning?) -> AutoSwitchWarning? {
        guard case .loginEnded(let login, _) = warning, ended.insert(login.hat).inserted else { return nil }

        return warning
    }

    mutating func noteTheLoginWorks(of hat: String) { ended.remove(hat) }

    mutating func forget(_ hat: String) {
        soon[hat] = nil
        ended.remove(hat)
    }
}
