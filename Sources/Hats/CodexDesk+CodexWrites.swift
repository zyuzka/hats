import Foundation

enum CodexWornNext {
    case done(CodexWornRenewal)
    case askCodex(CodexAuth, String)
}

extension CodexDesk {
    func settleWornRenewal(_ next: CodexWornNext, for hat: CodexTicket, then: @escaping (CodexWornRenewal) -> Void) {
        switch next {
        case .done(let outcome):
            then(outcome)
        case .askCodex(let sent, let why):
            let steps = max(1, Int((world.waitForCodex / Self.codexWriteStep).rounded(.up)))
            lookForCodexWrite(after: sent, for: hat, step: 0, of: steps) { [self] written in
                let login = noteRefused(sent, of: hat, because: why, isFinal: true)
                guard let written else { return then(.needsSignIn(login)) }
                rereadTheGatewayLogin?()
                then(.fresh(written))
            }
        }
    }

    private func lookForCodexWrite(
        after sent: CodexAuth,
        for hat: CodexTicket,
        step: Int,
        of steps: Int,
        then: @escaping (Data?) -> Void
    ) {
        if let live = try? world.home.readLiveChecked(), let auth = CodexAuth(data: live), auth.owner == hat.owner,
           auth.accessToken != sent.accessToken || auth.refreshToken != sent.refreshToken {
            Journal.log("codex.wornRenew.tookCodexWrite", [
                "hat": String(hat.id.prefix(8)),
            ])
            return then(live)
        }
        guard step < steps else {
            Journal.log("codex.wornRenew.codexDidNotWrite", [
                "hat": String(hat.id.prefix(8)),
                "waitedSeconds": String(Double(steps) * Self.codexWriteStep),
            ])
            return then(nil)
        }
        world.pause(Self.codexWriteStep) { [self] in
            world.run { [self] in lookForCodexWrite(after: sent, for: hat, step: step + 1, of: steps, then: then) }
        }
    }
}
