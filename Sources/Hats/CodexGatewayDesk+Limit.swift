import Foundation

extension CodexGatewayDesk {
    func usageLimit(_ refused: CodexGatewayLogin, tried: Set<String>, then: @escaping (CodexGatewayLogin?) -> Void) {
        world.run { [self] in
            let hats = self.hats
            guard isAWearAhead(refused, tried: tried, among: hats) else {
                return answerTheLimit(refused, tried, among: hats, hush: nil, then)
            }
            desk.inLine(.wear, isOnTheQueue: true) { [self] job in
                let answer = limitAnswer(refused, tried, among: self.hats, hush: job)
                return { then(answer()) }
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
        hush: CodexWriteJob?,
        _ then: @escaping (CodexGatewayLogin?) -> Void
    ) {
        then(limitAnswer(refused, tried, among: hats, hush: hush)())
    }

    private func limitAnswer(
        _ refused: CodexGatewayLogin,
        _ tried: Set<String>,
        among hats: CodexGatewayHats,
        hush: CodexWriteJob?
    ) -> () -> CodexGatewayLogin? {
        let untried: () -> CodexGatewayLogin? = { [state] in
            state.login.flatMap { tried.contains($0.hatID) ? nil : $0 }
        }
        guard let current = state.login else { return { nil } }
        guard current.shift == refused.shift else {
            guard tried.contains(current.hatID) else { return untried }
            tellAllAtLimit(hats, tried: tried)
            return { nil }
        }
        let expected = hats.all.first { $0.id == refused.hatID }?.owner
        for hat in hats.next(after: refused.hatID, skipping: tried) {
            do {
                let worn = try desk.wearNow(hat, among: hats.all, over: expected, hush: hush)
                Journal.log("codexGateway.autoWorn", [
                    "from": String(refused.hatID.prefix(8)),
                    "to": String(hat.id.prefix(8)),
                ])
                return { [self] in
                    let renewed = desk.renewTheParked(after: worn, among: hats.all)
                    world.onMain { self.onWorn?(hat.id, worn, renewed) }
                    return untried()
                }
            } catch CodexError.liveMoved {
                Journal.log("codexGateway.liveMovedAtLimit", ["from": String(refused.hatID.prefix(8))])
                return untried
            } catch {
                Journal.log("codexGateway.autoWearRefused", [
                    "to": String(hat.id.prefix(8)),
                    "reason": error.localizedDescription,
                ])
            }
        }
        tellAllAtLimit(hats, tried: tried.union([refused.hatID]))

        return { nil }
    }
}
