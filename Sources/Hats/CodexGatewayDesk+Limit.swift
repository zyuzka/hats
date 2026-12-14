import Foundation

extension CodexGatewayDesk {
    func usageLimit(_ refused: CodexGatewayLogin, tried: Set<String>, then: @escaping (CodexGatewayLogin?) -> Void) {
        world.run { [self] in
            let hats = self.hats
            guard isAWearAhead(refused, tried: tried, among: hats) else {
                return answerTheLimit(refused, tried, among: hats, hush: nil, then)
            }
            desk.whenQuiet(.wear, isOnTheQueue: true) { [self] hush in
                answerTheLimit(refused, tried, among: self.hats, hush: hush, then)
            }
        }
    }

    private func isAWearAhead(
        _ refused: CodexGatewayLogin,
        tried: Set<String>,
        among hats: CodexGatewayHats
    ) -> Bool {
        guard let current = state.login, current.shift == refused.shift else { return false }

        return !hats.next(after: refused.hatID, skipping: tried).isEmpty
    }

    func answerTheLimit(
        _ refused: CodexGatewayLogin,
        _ tried: Set<String>,
        among hats: CodexGatewayHats,
        hush: CodexHush?,
        _ then: @escaping (CodexGatewayLogin?) -> Void
    ) {
        guard let current = state.login else { return then(nil) }
        guard current.shift == refused.shift else {
            guard tried.contains(current.hatID) else { return then(current) }
            tellAllAtLimit(hats, tried: tried)
            return then(nil)
        }
        let expected = hats.all.first { $0.id == refused.hatID }?.owner
        for hat in hats.next(after: refused.hatID, skipping: tried) {
            do {
                let worn = try desk.wearNow(hat, among: hats.all, over: expected, hush: hush)
                Journal.log("codexGateway.autoWorn", [
                    "from": String(refused.hatID.prefix(8)),
                    "to": String(hat.id.prefix(8)),
                ])
                var renewed: [CodexRenewed] = []
                if case .worn(_, let outgoing?, _) = worn,
                   let parked = hats.all.first(where: { $0.id == outgoing }) {
                    renewed = desk.renewOne(parked, forced: true).map { [$0] } ?? []
                }
                world.onMain { self.onWorn?(hat.id, worn, renewed) }
                return then(state.login)
            } catch CodexError.liveMoved {
                Journal.log("codexGateway.liveMovedAtLimit", ["from": String(refused.hatID.prefix(8))])
                readTheLiveFile()
                guard let now = state.login, !tried.contains(now.hatID) else { return then(nil) }
                return then(now)
            } catch {
                Journal.log("codexGateway.autoWearRefused", [
                    "to": String(hat.id.prefix(8)),
                    "reason": error.localizedDescription,
                ])
            }
        }
        tellAllAtLimit(hats, tried: tried.union([refused.hatID]))
        then(nil)
    }
}
