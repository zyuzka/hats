import Foundation

enum UsageTrouble: Equatable {
    case nothingStored
    case credentialUnreadable
    case credentialUnanswered
    case noTokenStored
    case tokenExpired
    case parkedNeedsLogin
    case anothersLogin(String)
    case wornLoginIsAnothers(String, isAHat: Bool)
    case renewalFailed(String)
    case renewalSkipped(String)
    case fetchFailed(String)
    case liveSlotUnknown
    case sessionsUnread
    case codex(CodexUsageTrouble, seenAt: Date?)

    var keepsAnEarlierReading: Bool {
        switch self {
        case .codex(let trouble, _):
            return trouble.keepsAnEarlierReading
        case .fetchFailed, .renewalFailed, .renewalSkipped, .credentialUnanswered, .sessionsUnread,
             .wornLoginIsAnothers:
            return true
        case .nothingStored, .credentialUnreadable, .noTokenStored, .tokenExpired,
             .parkedNeedsLogin, .anothersLogin, .liveSlotUnknown:
            return false
        }
    }

    var provesADeadLogin: Bool {
        switch self {
        case .parkedNeedsLogin, .anothersLogin, .noTokenStored, .nothingStored:
            return true
        case .credentialUnreadable, .credentialUnanswered, .tokenExpired, .renewalFailed, .fetchFailed,
             .liveSlotUnknown, .sessionsUnread, .renewalSkipped, .wornLoginIsAnothers, .codex:
            return false
        }
    }

    var isAboutTheWornLogin: Bool {
        guard case .wornLoginIsAnothers = self else { return false }

        return true
    }

    var isAboutAnothersLogin: Bool {
        guard case .anothersLogin = self else { return isAboutTheWornLogin }

        return true
    }

    var journalLine: String {
        switch self {
        case .nothingStored: return "no credential"
        case .credentialUnreadable: return "credential unreadable"
        case .credentialUnanswered: return "the keychain did not answer"
        case .noTokenStored: return "no token in the credential"
        case .tokenExpired: return "no usable token"
        case .parkedNeedsLogin: return "parked login cannot be renewed"
        case .anothersLogin(let owner): return "the stored login is \(owner)'s"
        case .wornLoginIsAnothers(let owner, _): return "the login in use is \(owner)'s"
        case .renewalFailed(let reason), .renewalSkipped(let reason): return "renewal \(reason)"
        case .fetchFailed(let reason): return reason
        case .liveSlotUnknown: return "which account file or keychain item the CLI uses cannot be told"
        case .sessionsUnread: return "the running Claude Code sessions could not be listed"
        case .codex(let trouble, _): return trouble.journalLine
        }
    }

    func staleLine(timeZone: TimeZone, now: Date) -> String? {
        if isAboutTheWornLogin { return onTheRow }
        guard case .codex(let codex, let seenAt) = self, let seenAt, codex.keepsAnEarlierReading else { return nil }
        return codex.staleLine(seenAt: seenAt, timeZone: timeZone, now: now)
    }

    func line(timeZone: TimeZone, now: Date) -> String {
        staleLine(timeZone: timeZone, now: now) ?? onTheRow
    }

    var onTheRow: String {
        switch self {
        case .nothingStored:
            return "limits unknown — nothing is stored for this hat yet"
        case .credentialUnreadable:
            return "limits unknown — the credential is stored but could not be read; the keychain may be locked"
        case .credentialUnanswered:
            return "limits unknown — the keychain did not answer, so the credential was not read; "
                + "Hats will ask again later, or at once when you open this list"
        case .noTokenStored:
            return "limits unknown — the stored credential carries no token, so this hat needs logging in again"
        case .tokenExpired:
            return "limits unknown — the stored token has expired, and Claude Code renews it on its next request"
        case .parkedNeedsLogin:
            return "limits unknown — the login stored for this hat can no longer be renewed, so this "
                + "hat needs signing in again"
        case .anothersLogin(let owner):
            return "limits unknown — the login stored for this hat is really \(owner)'s, so this "
                + "hat needs signing in again"
        case .wornLoginIsAnothers(let owner, let isAHat):
            return "the login in use is really \(owner)'s, so this work counts against the limits of \(owner); "
                + (isAHat ? "" : "\(owner) has no hat here, so add it first, then ")
                + "click this hat to put its own login back"
        case .renewalFailed(let reason), .renewalSkipped(let reason):
            return "limits unknown — the parked login could not be renewed: \(reason)"
        case .fetchFailed(let reason):
            return "limits unknown — \(reason)"
        case .liveSlotUnknown:
            return "limits unknown — which account file or keychain item Claude Code uses cannot be told, so "
                + "there is no telling which credential to measure"
        case .sessionsUnread:
            return "limits unknown — the running Claude Code sessions could not be listed, so the login of this "
                + "hat was not renewed; Hats will try again at the next check"
        case .codex(let trouble, _):
            return trouble.onTheRow
        }
    }
}
