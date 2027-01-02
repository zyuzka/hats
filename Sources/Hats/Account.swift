import Foundation

enum LoginBlocker: Equatable {
    case needsLogin
    case needsOneMoreLogin
    case identityDisagrees
    case loginExpired
    case loginRefused
}

struct Account: Codable, Identifiable, Equatable {
    static let exchangedLoginsKept = 200

    let id: String
    var email: String
    var browser: BrowserChoice?
    var name: String?
    var tool: Tool?

    var hasStoredCredentials: Bool = false
    var identityDisagreement: IdentityDisagreement?
    var identity: CLIIdentity?
    var refreshExpiresAt: Date?
    var accessExpiresAt: Date?
    var lastActivatedAt: Date?
    var lastLoginAt: Date?
    var authRefusedAt: Date?
    var refusedRenewal: String?
    var exchangedLogins: [String]?
    var vacationSince: Date?
    var codexOwner: CodexOwner?
    var codexPlan: String?

    var shortNumber: String { JournalPrivacy.getShortNumber(id) }

    var display: String { email }

    var title: String { Self.storableName(name) ?? email }

    var wornTool: Tool { tool ?? .claudeCode }

    var isClaude: Bool { wornTool == .claudeCode }

    var isSwitchable: Bool { blocker() == nil }

    func blocker(at now: Date = Date()) -> LoginBlocker? {
        if !hasStoredCredentials { return .needsLogin }
        if wornTool == .codex { return codexBlocker }
        if identity == nil { return identityDisagreement == nil ? .needsOneMoreLogin : .identityDisagrees }
        if wasRefusedSinceTheLastLogin { return .loginRefused }
        if isExpired(at: now) { return .loginExpired }
        return nil
    }

    private var codexBlocker: LoginBlocker? {
        if codexOwner == nil { return .needsLogin }
        return wasRefusedSinceTheLastLogin ? .loginRefused : nil
    }

    var wasRefusedSinceTheLastLogin: Bool {
        guard let authRefusedAt else { return false }
        guard let lastLoginAt else { return true }

        return authRefusedAt > lastLoginAt
    }

    static func storableName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func withTheEndOfTheLiveLogin(_ live: WornLogin?) -> Account {
        guard let live, live.hat == id else { return self }
        var worn = self
        worn.refreshExpiresAt = live.endsAt

        return worn
    }

    func allowsARenewalFor(_ said: String?) -> Bool {
        guard let said else { return true }

        return Account.sameAddress(said, email)
    }

    func afterARenewal(_ login: RenewedLogin) -> Account {
        var renewed = self
        renewed.accessExpiresAt = login.expiresAt
        if let refreshExpiresAt = login.refreshExpiresAt {
            renewed.refreshExpiresAt = refreshExpiresAt
        }

        return renewed
    }

    func afterExchanging(_ marks: [String]) -> Account {
        var exchanged = self
        let earlier = (exchangedLogins ?? []).filter { !marks.contains($0) }
        exchanged.exchangedLogins = (earlier + marks).suffix(Self.exchangedLoginsKept)

        return exchanged
    }

    var isExpired: Bool { isExpired(at: Date()) }

    func isExpired(at now: Date) -> Bool {
        guard let refreshExpiresAt else { return false }
        return refreshExpiresAt <= now
    }

    static func == (a: Account, b: Account) -> Bool { a.id == b.id }

    static func sameAddress(_ a: String, _ b: String) -> Bool {
        normalizedAddress(a) == normalizedAddress(b)
    }

    static func normalizedAddress(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func storableAddress(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
