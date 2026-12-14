import Foundation

enum CodexWornNext {
    case done(CodexWornRenewal)
    case askCodex(CodexAuth, String)
}

extension CodexDesk {
    func getWornRenewalAfterTheWait(_ next: CodexWornNext, for hat: CodexTicket) -> CodexWornRenewal {
        switch next {
        case .done(let outcome):
            return outcome
        case .askCodex(let sent, let why):
            guard let written = findCodexWrite(after: sent, for: hat) else { return .needsSignIn(why) }
            rereadTheGatewayLogin?()
            return .fresh(written)
        }
    }

    func findCodexWrite(after sent: CodexAuth, for hat: CodexTicket) -> Data? {
        let steps = max(1, Int((world.waitForCodex / Self.codexWriteStep).rounded(.up)))
        for step in 0...steps {
            if let live = try? world.home.readLiveChecked(), let auth = CodexAuth(data: live), auth.owner == hat.owner,
               auth.accessToken != sent.accessToken || auth.refreshToken != sent.refreshToken {
                Journal.log("codex.wornRenew.tookCodexWrite", [
                    "hat": String(hat.id.prefix(8)),
                ])
                return live
            }
            if step < steps { world.pause(Self.codexWriteStep) }
        }
        let waited = String(Double(steps) * Self.codexWriteStep)
        Journal.log("codex.wornRenew.codexDidNotWrite", [
            "hat": String(hat.id.prefix(8)),
            "waitedSeconds": waited,
        ])

        return nil
    }
}
