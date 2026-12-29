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

    func noteTheHandWorn(_ settled: HandWornHat?, in key: WritableKeyPath<AppSettings, HandWornHat?>) {
        guard settings[keyPath: key] != settled else { return }
        settings[keyPath: key] = settled
        saveSettings()
    }
}
