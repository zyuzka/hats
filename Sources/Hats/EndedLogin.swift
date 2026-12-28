import Foundation

struct EndedLogin: Equatable {
    let hat: String
    let title: String
    var configuration: CLIConfiguration?

    static func find(_ sight: WornLoginSight, among hats: [Account], at now: Date) -> EndedLogin? {
        guard let login = sight.findTheEmptied(), !login.hasLoggedOut,
              let endedAt = login.endsAt, endedAt <= now,
              let hat = hats.first(where: { $0.id == login.hat }) else { return nil }

        return EndedLogin(hat: hat.id, title: hat.title, configuration: sight.seen?.configuration)
    }
}

enum AfterTheEnd: Equatable {
    case switchIsOff
    case nowhereToGo(AutoSwitchDeadEnd.StrandedBy)
    case switchFailed(to: String, reason: String)
    case codex

    var strandedBy: AutoSwitchDeadEnd.StrandedBy? {
        guard case .nowhereToGo(let by) = self else { return nil }

        return by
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
        hats.compactMap { hat in
            guard let endsAt = sight.getEnd(of: hat), isSoon(endsAt, at: now) else { return nil }

            return LoginEnd(hat: hat.id, title: hat.title, endsAt: endsAt)
        }
    }
}

struct ToldLoginEnds: Codable, Equatable {
    static let sameEndWithin: TimeInterval = 3600

    private var soon: [String: [Date]] = [:]
    private var ended: Set<String> = []

    mutating func takeUntold(_ ends: [LoginEnd], at now: Date) -> [LoginEnd] {
        soon = soon.mapValues { $0.filter { $0.addingTimeInterval(Self.sameEndWithin) > now } }
            .filter { !$0.value.isEmpty }
        let untold = ends.filter { end in
            !(soon[end.hat] ?? []).contains { abs($0.timeIntervalSince(end.endsAt)) <= Self.sameEndWithin }
        }
        for end in untold { soon[end.hat, default: []].append(end.endsAt) }

        return untold
    }

    func hasToldTheEnd(of hat: String) -> Bool { ended.contains(hat) }

    mutating func noteTheToldEnd(of hat: String) { ended.insert(hat) }

    mutating func noteTheLoginWorks(of hat: String) { ended.remove(hat) }

    mutating func forget(_ hat: String) {
        soon[hat] = nil
        ended.remove(hat)
    }
}
