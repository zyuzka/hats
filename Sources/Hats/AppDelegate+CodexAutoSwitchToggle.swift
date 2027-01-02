import AppKit

extension AppDelegate {
    func updateCodexAutoSwitch(_ policy: AutoSwitchPolicy) {
        let switchedOn = policy.hasJustBeenTurnedOn(from: settings.codexAutoSwitch)
        settings.codexAutoSwitch = policy
        saveSettings()
        if policy.wantsNotifications { Notifier.askOnce() }
        decideCodexAutoSwitch(from: .theToggleChanged)
        redraw()
        if switchedOn { readTheCodexUsage() }
    }

    func switchBackCodex() {
        guard let record = settings.startTheCodexSwitchBack(whileChanging: changingOnCodex) else { return }
        saveSettings()
        wearByHand(record.from, from: .switchBack)
    }

    func dropTheCodexSwitchBack(ifNoLongerWorn worn: String?) {
        guard store.codexActiveID != worn else { return }
        codex.desk.noteWorn(store.codexActiveID)
        dropTheCodexSwitchBack()
    }

    func dropTheCodexSwitchBack() {
        codexSwitch.lastWarning = nil
        codexSwitch.lastAnnounced = nil
        guard settings.codexAutoSwitchRecord != nil else { return }
        settings.codexAutoSwitchRecord = nil
        saveSettings()
    }
}
