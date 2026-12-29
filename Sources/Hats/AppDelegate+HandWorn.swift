import Foundation

extension AppDelegate {
    func keepOnTheHandWorn(_ hat: Account) {
        let now = Date()
        let reading = hat.wornTool == .codex
            ? CodexAutoSwitch.readings(of: codexRows(chromeNames: [:]), at: now)[hat.id]
            : usage.readings[hat.id]
        settings.keepOn(hat.id, on: hat.wornTool, reading: reading, at: now)
        saveSettings()
    }

    func settleTheCodexHandWorn(
        rows: [HatRowState],
        keychain: KeychainStanding,
        at now: Date
    ) -> HandWornHat? {
        let settled = settings.codexHandWorn?.settled(
            in: CodexAutoSwitch.world(of: rows, keychain: keychain, at: now),
            policy: settings.codexAutoSwitch,
            at: now
        )
        noteTheHandWorn(settled, in: \.codexHandWorn)

        return settled
    }

    func noteTheHandWorn(_ settled: HandWornHat?, in key: WritableKeyPath<AppSettings, HandWornHat?>) {
        guard settings[keyPath: key] != settled else { return }
        settings[keyPath: key] = settled
        saveSettings()
    }
}
