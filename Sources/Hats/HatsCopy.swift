import Foundation

enum HatsCopy {
    static func blocker(for hat: Account, now: Date = Date()) -> String? {
        switch hat.blocker(at: now) {
        case .none: return nil
        case .needsLogin: return "needs login"
        case .needsOneMoreLogin: return "needs one more login"
        case .identityDisagrees: return "accounts disagree"
        case .loginExpired: return "login expired"
        case .loginRefused: return "login refused — needs logging in again"
        }
    }

    static func identityDisagreement(_ disagreement: IdentityDisagreement) -> String {
        let names = disagreement.stateFileSays.map { "names \($0)" } ?? "names no account at all"
        let until = disagreement.stateFileSays == nil ? "Until that changes" : "Until they agree"

        return "Claude Code reports \(disagreement.cliSays) while its state file \(names). "
            + "\(until) this hat has no account to put back, so switching to it would refuse."
    }

    static func cannotWear(_ blocker: String) -> String { "Cannot wear this hat — \(blocker)" }

    static func expiry(for hat: Account, now: Date = Date()) -> String? {
        guard let expires = hat.refreshExpiresAt else { return nil }
        let remaining = expires.timeIntervalSince(now)
        guard remaining > 0 else { return nil }
        guard remaining < 24 * 3600 else { return nil }
        return "expires in \(humanise(remaining))"
    }

    static func loginValidity(for hat: Account, now: Date = Date()) -> String? {
        guard let expires = hat.refreshExpiresAt else { return nil }
        let remaining = expires.timeIntervalSince(now)
        return remaining > 0 ? "valid \(humanise(remaining))" : "expired"
    }

    static func getLoginLine(for hat: Account, now: Date = Date()) -> String? {
        if let validity = loginValidity(for: hat, now: now) { return validity }

        return hat.hasStoredCredentials ? "expiry unknown" : nil
    }

    static func getLoginAnywayText(for hat: Account, now: Date = Date()) -> String {
        let text = "Putting it on works without logging in. A new login replaces the token that already works."
        if let validity = loginValidity(for: hat, now: now) { return "Its stored login is \(validity). " + text }
        guard hat.hasStoredCredentials else { return text }

        return "Its stored login came without an expiry date. " + text
    }

    static func usageLine(_ reading: UsageReading, timeZone: TimeZone = .current, now: Date = Date()) -> String? {
        guard let session = reading.session else { return nil }
        var line = "5h: \(session.percent)%"
        if let resets = session.resetsAt, resets > now {
            line += " / \(UsageReading.clock(resets, timeZone: timeZone))"
        }

        return line
    }

    static func weekLine(
        percent: Int,
        resetsAt: Date?,
        isConfirmed: Bool,
        timeZone: TimeZone = .current,
        now: Date = Date()
    ) -> String {
        guard let resetsAt else { return "week: \(percent)%" + (isConfirmed ? "" : "?") }
        let when = UsageReading.dayAndClock(resetsAt, timeZone: timeZone)
        guard resetsAt > now else { return "week: ? / \(when)" }

        return "week: \(percent)%" + (isConfirmed ? "" : "?") + " / \(when)"
    }

    static func staleReading(_ trouble: UsageTrouble?, timeZone: TimeZone = .current, now: Date = Date()) -> String? {
        guard let trouble, trouble.keepsAnEarlierReading else { return nil }
        return trouble.staleLine(timeZone: timeZone, now: now) ?? "latest check failed — \(trouble.journalLine)"
    }

    static func parkedUsage(
        _ reading: UsageReading,
        rose: Int? = nil,
        timeZone: TimeZone = .current,
        now: Date = Date()
    ) -> String? {
        guard let line = usageLine(
            reading,
            timeZone: timeZone,
            now: now
        ) else { return nil }
        guard let rose, rose > 0 else { return line }

        return line + " · up \(rose) while not being worn"
    }

    static func handover(to title: String) -> String { "next: \(title)" }

    static func sessions(count: Int?) -> String {
        guard let count else { return "Live sessions unknown — the process table could not be read" }
        guard count > 0 else { return "No live sessions" }
        return "\(count) live session\(count == 1 ? "" : "s") — \(unknownHat(plural: count != 1))"
    }

    static func sessions(
        _ state: SessionsState,
        gatewayBaseURLs: [String],
        serving: Bool
    ) -> String {
        guard case .counted(let live) = state, !live.isEmpty else {
            return sessions(count: state.count)
        }
        let through = live.filter { $0.route.isThrough(anyOf: gatewayBaseURLs) }.count
        let noun = "\(live.count) live session\(live.count == 1 ? "" : "s")"
        let via = serving ? "through the gateway" : "pointed at the gateway, which is off"
        if live.count == 1 {
            return through == 1
                ? "\(noun) — \(via)"
                : "\(noun) — not through the gateway, \(unknownHat(plural: false))"
        }
        if through == live.count { return "\(noun) — all \(via)" }
        if through == 0 { return "\(noun) — none through the gateway, \(unknownHat(plural: true))" }
        return "\(noun) — \(through) \(via), \(live.count - through) not"
    }

    static func shortSession(_ session: String) -> String {
        session == GatewayRefusal.unidentifiedSession ? "unidentified" : String(session.prefix(8))
    }

    static func relaySessions(_ rows: [GatewaySessionRow], serving: Bool) -> String {
        guard serving else { return "The relay is off, so it is seeing nothing" }
        guard !rows.isEmpty else { return "The relay has served no session yet" }
        let noun = rows.count >= GatewaySessions.kept
            ? "the \(rows.count) most recent sessions"
            : "\(rows.count) session\(rows.count == 1 ? "" : "s")"
        let credentials = Set(rows.map(\.credential)).count
        guard credentials > 1 else {
            return rows.count > 1
                ? "\(noun) through the relay, all on one credential"
                : "\(noun) through the relay"
        }
        return "\(noun) through the relay on \(credentials) credentials"
    }

    static let theTwoSessionListsDiffer =
        "The table above is every Claude Code process alive now, relay or not. This one is the "
            + "\(GatewaySessions.kept) most recently seen sessions the relay has served, including "
            + "sessions that have since ended; older ones are dropped. They are different questions "
            + "and need not agree."

    static func releaseNotesMissing(running: String) -> String {
        "This build reports \(running) and no release notes could be read out of it — the file is "
            + "missing, unreadable, or carries no version heading. A build packaged by package.sh "
            + "carries them, so ask for one rather than trusting the number."
    }

    static func quitCost(_ state: SessionsState) -> String? {
        let ending = "Quitting stops the gateway. A Claude Code session running through it cannot "
            + "reach Claude until Hats is running again, or until you unset the gateway variables in "
            + "that session's shell and start the session again."
        switch state {
        case .unknown:
            return "The process table could not be read, so Hats cannot say what is running. \(ending)"
        case .counted(let live) where live.isEmpty:
            return nil
        case .counted(let live):
            return "\(live.count) live session\(live.count == 1 ? "" : "s") running. \(ending)"
        }
    }

    private static func unknownHat(plural: Bool) -> String {
        plural ? "which hats they keep is not known" : "which hat it keeps is not known"
    }

    static func cannotReadTheUsage(of hat: String) -> (String, String) {
        ("Can't read usage",
         "Hats can't read \(hat)'s usage. It will switch to a hat with room as soon as it can.")
    }

    static func cannotReadTheUsageAndHasNowhereToGo(of hat: String) -> (String, String) {
        ("Can't read usage",
         "Hats can't read \(hat)'s usage, and no other hat has a fresh reading to switch to.")
    }

    static func cannotReadTheUsageAndTheOthersAreSpent(of hat: String) -> (String, String) {
        ("Can't read usage",
         "Hats can't read \(hat)'s usage, and the other hats are spent.")
    }

    static let theWornUsageCannotBeReadAloud = "usage can't be read"

    static let theKeychainIsSilentAloud = "the keychain does not answer"

    static func cannotSwitchBecauseOfTheKeychain(from hat: String) -> (String, String) {
        ("Can't switch hats",
         "The keychain did not answer, so Hats can't switch from \(hat) yet. It will as soon as the keychain answers.")
    }

    static let aRenewedLoginIsNotSavedAloud = "a renewed login is not saved yet"

    static func cannotSwitchBecauseOfARenewedLogin(from hat: String) -> (String, String) {
        ("Can't switch hats",
         "The renewed login of another hat is not saved yet, so Hats can't switch from \(hat). "
            + "It will as soon as that login is saved.")
    }

    static func signingIn(_ only: ShutOutHat, alsoShutOut others: [ShutOutHat]) -> String {
        guard others.isEmpty else { return "the other hats have room but none of them can be worn" }

        return "\(only.title) has room but \(only.blocker)"
    }

    private static func freesUp(_ freesUpAt: Date?, now: Date, timeZone: TimeZone) -> String? {
        guard let freesUpAt, freesUpAt > now else { return nil }

        return "Something frees up \(UsageReading.when(freesUpAt, sameDayAs: now, timeZone: timeZone))"
    }

    static func nowhereToGoAloud(limit: UsageLimit) -> String {
        "\(limit.displayName) reached, nowhere to go"
    }

    static func nowhereToGo(
        of hat: String,
        limit: UsageLimit,
        strandedBy: AutoSwitchDeadEnd.StrandedBy,
        now: Date,
        timeZone: TimeZone = .current
    ) -> (String, String) {
        let reached = "\(hat) reached its \(limit.displayName)"
        switch strandedBy {
        case .noOtherHat:
            return ("Nowhere to switch", "\(reached). There is no other hat to switch to.")
        case .othersNeedSigningIn(let only, let also):
            return ("Nowhere to switch", "\(reached), and \(signingIn(only, alsoShutOut: also)).")
        case .othersAreSpent(let freesUpAt):
            guard let frees = freesUp(freesUpAt, now: now, timeZone: timeZone) else {
                return ("Nowhere to switch", "\(reached), and no other hat has room.")
            }

            return ("Nowhere to switch",
                    "\(reached), and no other hat has room. \(frees), or sooner if you reset a limit.")
        case .othersAreSpentOrOnVacation(let freesUpAt, let away):
            let spent = "\(reached), and no other hat has room; \(getAlsoOnVacation(away))."
            guard let frees = freesUp(
                freesUpAt,
                now: now,
                timeZone: timeZone
            ) else {
                return ("Nowhere to switch", spent)
            }

            return ("Nowhere to switch", "\(spent) \(frees), or sooner if you reset a limit.")
        case .othersAreOnVacation(let away):
            return ("Nowhere to switch", "\(reached), and \(getOthersOnVacation(away))")
        }
    }

    static func switched(to title: String) -> String { "Switched to \(title)" }

    static func switchedBecauseTheUsageWasUnreadable(
        from: String,
        lastSeen: LastLiveWindow,
        age: TimeInterval? = nil
    ) -> String {
        let ago = (age.map { $0 > 0 } ?? false) ? " \(humanise(age ?? 0)) ago" : ""

        return "Hats couldn't read \(from)'s usage. "
            + "Its \(lastSeen.limit.displayName) was at \(lastSeen.percent)% when last seen\(ago)."
    }

    static func banner(_ record: AutoSwitchRecord, fromTitle: String, timeZone: TimeZone = .current) -> String {
        let at = UsageReading.clock(record.firedAt, timeZone: timeZone)
        guard record.cause != .usageCouldNotBeRead, let limit = record.limit else {
            return "Switched automatically at \(at) — \(fromTitle)'s usage could not be read"
        }
        var line = "Switched automatically at \(at) — \(fromTitle) reached its \(limit.displayName)"
        if let resets = record.resetsAt {
            line += " · it comes back " + UsageReading.when(resets, sameDayAs: record.firedAt, timeZone: timeZone)
        }
        return line
    }

    static func humanise(_ seconds: TimeInterval) -> String {
        guard seconds > 0 else { return "expired" }
        let whole = Int(exactly: seconds.rounded(.towardZero)) ?? Int.max
        let days = whole / 86400
        let hours = (whole % 86400) / 3600
        if days > 0 { return "\(days)d \(hours)h" }
        let minutes = (whole % 3600) / 60
        return hours > 0 ? "\(hours)h \(minutes)m" : "\(minutes)m"
    }

    static let contextHeader = "Context (beta)"

    static func getContextLabel(
        title: String?,
        cwd: String?,
        session: String
    ) -> String {
        let named = Journal.onOneLine(title ?? "").trimmingCharacters(in: .whitespaces)
        if !named.isEmpty { return named }
        let folder = (Journal.onOneLine(cwd ?? "") as NSString).lastPathComponent
        if !folder.isEmpty, folder != "/" { return folder }

        return String(session.prefix(8))
    }

    static func getContextLabel(_ label: String, telling session: String) -> String {
        "\(label) · \(session.prefix(4))"
    }

    static func getContextValue(_ window: SessionWindow) -> String {
        if window.state == .compacted { return "compacted" }
        if let percent = window.percent { return "\(percent)%" }
        guard let tokens = window.tokens else { return "" }

        return "\(tokens / 1000 + (tokens % 1000 >= 500 ? 1 : 0))k"
    }
}
