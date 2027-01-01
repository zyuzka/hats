import Foundation

extension CodexUsageRead {
    var isARefusedLogin: Bool { outcome == .failed(.loginRefused) }
}

extension CodexUsagePoll {
    static func dropRefusalsOfReplacedLogins(
        _ reads: [CodexUsageRead],
        of asks: [CodexUsageAsk],
        for tickets: [CodexTicket],
        desk: CodexDesk
    ) -> [CodexUsageRead] {
        reads.filter { read in
            guard read.isARefusedLogin,
                  let asked = asks.first(where: { $0.id == read.id })?.login,
                  let ticket = tickets.first(where: { $0.id == read.id }) else { return true }
            let now = CodexUsageStep.of(
                ticket,
                isWorn: read.isWorn,
                desk: desk,
                personAskedAt: nil
            ).getLogin(isWorn: read.isWorn)
            guard let now, now.fingerprint != asked.fingerprint else { return true }
            Journal.log("codexUsage.refusalOfAnEarlierLogin", ["hat": String(read.id.prefix(8))])

            return false
        }
    }
}
