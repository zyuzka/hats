import Foundation

extension Account {
    func withCodexLogin(_ data: Data, identity: CodexIdentity, at signedIn: Date?) -> Account {
        let auth = CodexAuth(data: data)
        var hat = self
        hat.hasStoredCredentials = true
        hat.codexOwner = identity.owner
        hat.codexPlan = identity.plan ?? hat.codexPlan
        hat.accessExpiresAt = auth?.accessExpiry
        if let signedIn { hat.lastLoginAt = signedIn }
        if signedIn != nil || auth.map(isFreedFromTheRefusal) == true {
            hat.authRefusedAt = nil
            hat.refusedRenewal = nil
        }

        return hat
    }

    func codexTicket(at now: Date = Date()) -> CodexTicket? {
        guard wornTool == .codex, let codexOwner else { return nil }

        return CodexTicket(
            id: id,
            owner: codexOwner,
            title: title,
            needsSignIn: blocker(at: now) != nil,
            refusedRenewal: refusedRenewal,
            refusedAt: authRefusedAt
        )
    }

    func afterARefusal(of mark: String?, at now: Date) -> Account {
        let isNews = mark != nil && mark != refusedRenewal
        guard isNews || !wasRefusedSinceTheLastLogin else { return self }
        var hat = self
        hat.authRefusedAt = now
        hat.refusedRenewal = mark

        return hat
    }

    func isFreedFromTheRefusal(by auth: CodexAuth) -> Bool {
        codexTicket()?.isFreedFromTheRefusal(by: auth) == true
    }
}
