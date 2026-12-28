import AppKit

extension AppDelegate {
    func findTheEndedLogin(at now: Date) -> EndedLogin? {
        EndedLogin.find(getTheWornLoginSight(), among: store.claudeHats, at: now)
    }

    private func getTheWornLoginSight() -> WornLoginSight {
        WornLoginSight(
            seen: usage.liveLogin,
            worn: hatsForUsage().first(where: \.isWearing)?.id,
            active: store.activeID,
            remembered: settings.wornLogin
        )
    }

    func hasSwitched(
        to id: String,
        by record: AutoSwitchRecord,
        using configuration: CLIConfiguration
    ) throws -> Bool {
        let (meters, targetMeters) = (wornMetersForTheJournal(), metersForTheJournal(of: id))
        guard record.cause == .loginEnded else {
            return try store.hasSwitched(
                to: id,
                insteadOf: record.from,
                meters: meters,
                targetMeters: targetMeters,
                using: configuration
            )
        }

        return try store.hasSwitched(
            to: id,
            afterTheEndOf: record.from,
            meters: meters,
            targetMeters: targetMeters,
            using: configuration
        )
    }

    func noteTheWornLogin(at now: Date = Date()) {
        let before = settings
        settings.noteTheLiveLogin(usage.liveLogin)
        let ends = LoginEnd.findSoon(getTheWornLoginSight(), among: store.claudeHats, at: now)
        let untold = settings.autoSwitch.notifies ? settings.takeUntold(ends) : []
        if settings != before { saveSettings() }
        for end in untold {
            let text = HatsCopy.loginEndsSoon(end, now: now)
            Notifier.post(title: text.0, body: text.1)
        }
    }

    func tellAboutTheEndedLogin(_ warning: AutoSwitchWarning?, notifies: Bool, at now: Date) {
        guard notifies, let untold = settings.takeUntold(warning) else { return }
        saveSettings()
        let text = untold.text(hat: "this hat", now: now)
        Notifier.post(title: text.0, body: text.1)
    }

    func noteTheCodexLoginsThatWork(_ rows: [HatRowState]) {
        let before = settings.toldLoginEnds
        for row in rows where row.isWearing && row.usageTrouble == nil && row.usage != nil {
            settings.toldLoginEnds?.noteTheLoginWorks(of: row.id)
        }
        if settings.toldLoginEnds != before { saveSettings() }
    }
}

extension AppSettings {
    mutating func noteTheLiveLogin(_ seen: LiveLoginSighting?) {
        guard let login = WornLogin.of(seen) else { return }
        wornLogin = login
        toldLoginEnds?.noteTheLoginWorks(of: login.hat)
    }

    mutating func takeUntold(_ ends: [LoginEnd]) -> [LoginEnd] {
        guard !ends.isEmpty else { return [] }
        var told = toldLoginEnds ?? ToldLoginEnds()
        defer { toldLoginEnds = told }

        return told.takeUntold(ends)
    }

    mutating func takeUntold(_ warning: AutoSwitchWarning?) -> AutoSwitchWarning? {
        guard warning?.isAboutAnEndedLogin == true else { return nil }
        var told = toldLoginEnds ?? ToldLoginEnds()
        defer { toldLoginEnds = told }

        return told.takeUntold(warning)
    }
}
