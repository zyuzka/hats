import Foundation

typealias CodexLimitAnswer = (@escaping (CodexGatewayLogin?) -> Void) -> Void

extension CodexGatewayDesk {
    func usageLimit(_ refused: CodexGatewayLogin, tried: Set<String>, then: @escaping (CodexGatewayLogin?) -> Void) {
        world.run { [self] in
            let hats = self.hats
            guard isAWearAhead(refused, tried: tried, among: hats) else {
                return answerTheLimit(refused, tried, seen: state.login, among: hats, then)
            }
            let skip = CodexLineSkip { [self] in
                let hats = self.hats
                guard !isAWearAhead(refused, tried: tried, among: hats) else { return nil }
                let seen = state.login
                return { [self] in
                    world.run { [self] in answerTheLimit(refused, tried, seen: seen, among: hats, then) }
                }
            }
            desk.inLine(.wear, isOnTheQueue: true, skipping: skip) { [self] job in
                let answer = findLimitAnswer(refused, tried, among: self.hats, hush: job)
                return { answer(then) }
            }
        }
    }

    private func isAWearAhead(
        _ refused: CodexGatewayLogin,
        tried: Set<String>,
        among hats: CodexGatewayHats
    ) -> Bool {
        guard let current = state.login, current.shift == refused.shift else { return false }

        return !getReachable(
            after: refused.hatID,
            skipping: tried,
            among: hats
        ).isEmpty
    }

    private func getReachable(
        after hatID: String,
        skipping tried: Set<String>,
        among hats: CodexGatewayHats
    ) -> [CodexTicket] {
        let next = hats.next(after: hatID, skipping: tried)
        let wait = SlotWait(silence: world.keychain.silence, interval: SlotWait.usualInterval)
        let waiting = wait.findWaiting(
            next.map(\.id) + [hatID],
            slot: Slot.codexParked,
            at: world.now()
        )
        let reachable = KeychainStanding(isLiveSlotSilent: false, waitingHats: waiting)
            .getReachable(next.map(\.id), wearing: hatID)

        return next.filter { reachable.contains($0.id) }
    }

    func answerTheLimit(
        _ refused: CodexGatewayLogin,
        _ tried: Set<String>,
        seen current: CodexGatewayLogin?,
        among hats: CodexGatewayHats,
        _ then: @escaping (CodexGatewayLogin?) -> Void
    ) {
        guard let current else { return then(nil) }
        guard current.shift != refused.shift, !tried.contains(current.hatID) else {
            tellAllAtLimit(hats, tried: tried, refusedBy: refused.hatID, wearing: current.hatID)
            return then(nil)
        }
        then(current)
    }

    private func findLimitAnswer(
        _ refused: CodexGatewayLogin,
        _ tried: Set<String>,
        among hats: CodexGatewayHats,
        hush: CodexWriteJob?
    ) -> CodexLimitAnswer {
        let untried: CodexLimitAnswer = { [state] then in
            then(state.login.flatMap { tried.contains($0.hatID) ? nil : $0 })
        }
        let none: CodexLimitAnswer = { then in then(nil) }
        guard let current = state.login else { return none }
        guard current.shift == refused.shift else {
            guard tried.contains(current.hatID) else { return untried }
            tellAllAtLimit(hats, tried: tried, refusedBy: refused.hatID, wearing: current.hatID)
            return none
        }
        let expected = hats.all.first { $0.id == refused.hatID }?.owner
        let reachable = getReachable(
            after: refused.hatID,
            skipping: tried,
            among: hats
        )
        for hat in reachable {
            do {
                let worn = try desk.wearNow(
                    hat,
                    among: hats.all,
                    over: expected,
                    mayLeave: createLeaveCheck(to: hat),
                    needsALiveLogin: true,
                    hush: hush
                )
                Journal.log("codexGateway.autoWorn", [
                    "from": String(refused.hatID.prefix(8)),
                    "to": String(hat.id.prefix(8)),
                ])
                return { [self] then in
                    untried(then)
                    let renewed = desk.getRenewalsOfTheParked(after: worn, among: hats.all)
                    world.onMain { self.onWorn?(hat.id, worn, renewed) }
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
        tellAllAtLimit(self.hats, tried: tried, refusedBy: refused.hatID, wearing: current.hatID)

        return none
    }
}
