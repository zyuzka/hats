import Foundation

extension AppDelegate {
    func createHold(on hat: Account) -> HandWornHat {
        settings.createHold(
            on: hat,
            claude: usage.readings,
            codexRows: codexRows(chromeNames: [:]),
            at: Date()
        )
    }

    func keepOnTheHandWorn(_ hold: HandWornHat, on tool: Tool) {
        settings.keepOn(hold, on: tool)
        saveSettings()
    }

    func settleTheCodexHandWorn(
        rows: [HatRowState],
        keychain: KeychainStanding,
        at now: Date
    ) -> HandWornHat? {
        let world = CodexAutoSwitch.world(of: rows, keychain: keychain, at: now)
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
