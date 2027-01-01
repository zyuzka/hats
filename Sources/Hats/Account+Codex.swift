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

    func afterARefusal(of mark: String?, at now: Date) -> Account {
        let isNews = mark != nil && mark != refusedRenewal
        guard isNews || !wasRefusedSinceTheLastLogin else { return self }
        var hat = self
        hat.authRefusedAt = now
        hat.refusedRenewal = mark

        return hat
    }

    func isFreedFromTheRefusal(by auth: CodexAuth) -> Bool {
        guard let authRefusedAt, auth.owner == codexOwner, let mark = auth.renewalMark else { return false }
        if let refusedRenewal { return mark != refusedRenewal }
        guard let issuedAt = auth.lastRefresh else { return false }

        return issuedAt > authRefusedAt
    }
}
