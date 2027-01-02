import AppKit

extension AppDelegate {
    var loginEnd: LoginEndFlow {
        LoginEndFlow(
            seen: { [usage] in usage.liveLogin },
            worn: { [weak self] in self?.hatsForUsage().first(where: \.isWearing)?.id },
            active: { [store] in store.activeID },
            hats: { [store] in store.claudeHats },
            withoutALogin: { [usage] in usage.hatsWithoutALoginOfTheirOwn },
            read: { [store] configuration in
                let slot = configuration.credentialService
                guard !store.keychain.mustWait(slot, at: Date()) else { throw SlotStillWaiting() }

                return try store.keychain.read(slot)
            },
            settings: { [weak self] in self?.settings ?? AppSettings() },
            change: { [weak self] edit in self?.changeSettings(edit) },
            post: { Notifier.postShownInFront(title: $0, body: $1) },
            journaling: { [store] in store.journaling($0, $1) },
            now: Date.init
        )
    }

    private func changeSettings(_ edit: (inout AppSettings) -> Void) {
        let before = settings
        edit(&settings)
        if settings != before { saveSettings() }
    }

    func isTheCodexLoginStillEnded(_ login: EndedLogin) -> Bool {
        let home = codex.desk.world.home
        guard let hat = store.codexHats.first(where: { $0.id == login.hat }),
              (try? home.requireFileStore()) != nil,
              let live = try? home.readLive() else { return false }

        return CodexAutoSwitch.isStillEnded(
            live,
            of: hat,
            in: codex.usage.book,
            at: codex.desk.world.now()
        )
    }
}
