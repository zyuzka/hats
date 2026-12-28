import Foundation

extension CodexAutoSwitch {
    static func findEndedLogin(in rows: [HatRowState]) -> EndedLogin? {
        guard let worn = rows.first(where: \.isWearing), hasEnded(worn) else { return nil }

        return EndedLogin(hat: worn.id, title: worn.title)
    }

    static func findRefused(in rows: [HatRowState]) -> [ShutOutHat] {
        rows.filter { !$0.isWearing && !$0.isSkippedByTheSwitch && $0.isSwitchable && hasEnded($0) }.map { row in
            ShutOutHat(
                id: row.id,
                title: row.title,
                blocker: HatsCopy.loginRefused,
                loginAction: row.loginAction
            )
        }
    }

    static func findWarningWhileOff(_ policy: AutoSwitchPolicy, rows: [HatRowState]) -> AutoSwitchWarning? {
        guard !policy.isOn else { return nil }

        return findEndedLogin(in: rows).map { .loginEnded($0, nil) }
    }

    private static func hasEnded(_ row: HatRowState) -> Bool {
        guard case .codex(let trouble, _) = row.usageTrouble else { return false }

        return trouble.provesTheLoginEnded
    }

    static func isStillEnded(_ live: Data?, seen: SeenLogin?, at now: Date) -> Bool {
        let step = CodexUsageStep.of(live, at: now)
        if step == .trouble(.needsLogin) { return true }
        guard let login = step.getLogin(isWorn: true) else { return false }

        return login.fingerprint == seen?.fingerprint
    }
}

extension AppDelegate {
    func isTheCodexLoginStillEnded(_ record: AutoSwitchRecord) -> Bool {
        guard record.cause == .loginEnded else { return true }
        guard let live = try? codex.desk.world.home.readLive() else { return false }

        return CodexAutoSwitch.isStillEnded(
            live,
            seen: codex.usage.book.logins.getLogin(of: record.from),
            at: codex.desk.world.now()
        )
    }
}
