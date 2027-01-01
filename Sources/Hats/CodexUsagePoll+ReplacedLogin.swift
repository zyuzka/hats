import Foundation

extension CodexUsageRead {
    var isARefusedLogin: Bool { outcome == .failed(.loginRefused) }
}

extension CodexUsagePoll {
    static func findReplacedLogins(
        _ reads: [CodexUsageRead],
        of asks: [CodexUsageAsk],
        for tickets: [CodexTicket],
        desk: CodexDesk,
        then: @escaping ([String: SeenLogin]) -> Void
    ) {
        guard reads.contains(where: \.isARefusedLogin) else { return then([:]) }
        desk.world.run {
            then(getReplacedLogins(
                reads,
                of: asks,
                for: tickets,
                desk: desk
            ))
        }
    }

    private static func getReplacedLogins(
        _ reads: [CodexUsageRead],
        of asks: [CodexUsageAsk],
        for tickets: [CodexTicket],
        desk: CodexDesk
    ) -> [String: SeenLogin] {
        var replaced: [String: SeenLogin] = [:]
        for read in reads where read.isARefusedLogin {
            guard let asked = asks.first(where: { $0.id == read.id })?.login,
                  let ticket = tickets.first(where: { $0.id == read.id }),
                  let token = desk.findAccessToken(of: ticket) else { continue }
            let now = SeenLogin(token: token, isWorn: read.isWorn)
            guard now.fingerprint != asked.fingerprint else { continue }
            Journal.log("codexUsage.refusalOfAnEarlierLogin", ["hat": String(read.id.prefix(8))])
            replaced[read.id] = now
        }

        return replaced
    }
}
