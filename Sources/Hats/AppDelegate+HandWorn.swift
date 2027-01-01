import Foundation

extension AppDelegate {
    func noteTheClick(on hat: Account) {
        handWornClicks.note(settings.createHold(
            on: hat,
            claude: usage.readings,
            codexRows: codexRows(chromeNames: [:]),
            at: Date()
        ))
    }

    func keepOnTheHandWorn(_ hat: Account) {
        settings.keepOn(handWornClicks.take(hat.id), on: hat.wornTool)
        saveSettings()
    }

    func settleTheCodexHandWorn(
        rows: [HatRowState],
        keychain: KeychainStanding,
        at now: Date
    ) -> HandWornHat? {
        let world = CodexAutoSwitch.world(
            of: rows,
            keychain: keychain,
            allowed: settings.codexAllowedPairs,
            at: now
        )
        handWornClicks.settle(in: world, at: now)
        let settled = settings.codexHandWorn?.settled(in: world, at: now)
        noteTheHandWorn(settled, in: \.codexHandWorn)

        return settled
    }

    func noteTheHandWorn(_ settled: HandWornHat?, in key: WritableKeyPath<AppSettings, HandWornHat?>) {
        guard settings[keyPath: key] != settled else { return }
        settings[keyPath: key] = settled
        saveSettings()
    }
}
