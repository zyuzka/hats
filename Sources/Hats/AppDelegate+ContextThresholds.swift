import Foundation

extension AppDelegate {
    func startTheContextChannel() {
        contextChannel.setWiring(
            snapshot: { [weak self] in self?.popover.model.snapshot },
            stagesRead: { [weak self] in self?.writeTheHatUsage() }
        )
        contextChannel.start { [weak self] in self?.sessionWindows.windows ?? [] }
    }

    func updateContextThresholds(_ thresholds: ContextThresholds) {
        settings.contextThresholds = thresholds
        saveSettings()
        checkTheAutoCompactWindow()
        redraw()
    }

    func checkTheAutoCompactWindow() {
        sessionModels.note(sessionWindows.windows)
        autoCompactWindow = AutoCompactWindow.check(
            in: .real,
            sessionModels: sessionModels.getRecent(at: Date())
        )
    }

    func checkTheAutoCompactWindowOfNewModels() {
        let known = sessionModels.getRecent(at: Date())
        sessionModels.note(sessionWindows.windows)
        guard sessionModels.getRecent(at: Date()) != known else { return }
        checkTheAutoCompactWindow()
        popover.model.snapshot.autoCompactWindow = autoCompactWindow
    }

    func syncTheCodexWindow() {
        codexCompact.sync(
            savePercent: settings.contextThresholds.savePercent,
            window: settings.codexContextWindow
        )
        codexContinue.configure(CodexContinueRun.Wish(
            isOn: settings.continuesCodexAfterCompaction,
            warnPercent: settings.contextThresholds.warnPercent,
            savePercent: settings.contextThresholds.savePercent
        ))
    }

    func applyCodexWindow(_ window: Int) {
        guard AppSettings.isAUsableCodexWindow(window), window != settings.codexContextWindow else { return }
        settings.codexContextWindow = window
        saveSettings()
        redraw()
    }

    func setCodexContinue(_ isOn: Bool) {
        guard settings.continuesCodexAfterCompaction != isOn else { return }
        settings.continuesCodexAfterCompaction = isOn
        saveSettings()
        redraw()
    }

    func updateLimitThresholds(_ thresholds: LimitThresholds) {
        settings.limitThresholds = thresholds
        saveSettings()
        redraw()
    }
}
