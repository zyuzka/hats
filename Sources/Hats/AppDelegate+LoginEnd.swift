import AppKit

extension AppDelegate {
    var loginEnd: LoginEndFlow {
        LoginEndFlow(
            seen: { [usage] in usage.liveLogin },
            worn: { [weak self] in self?.hatsForUsage().first(where: \.isWearing)?.id },
            active: { [store] in store.activeID },
            hats: { [store] in store.claudeHats },
            read: { [store] in try store.keychain.read($0.credentialService) },
            settings: { [weak self] in self?.settings ?? AppSettings() },
            change: { [weak self] edit in self?.changeSettings(edit) },
            post: { Notifier.post(title: $0, body: $1) },
            now: Date.init
        )
    }

    private func changeSettings(_ edit: (inout AppSettings) -> Void) {
        let before = settings
        edit(&settings)
        if settings != before { saveSettings() }
    }

    func isTheCodexLoginStillEnded(_ login: EndedLogin) -> Bool {
        guard let live = try? codex.desk.world.home.readLive() else { return false }

        return CodexAutoSwitch.isStillEnded(
            live,
            of: login.hat,
            in: codex.usage.book,
            at: codex.desk.world.now()
        )
    }
}
