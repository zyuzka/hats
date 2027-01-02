import AppKit

extension AppDelegate: HatsActions {
    func addHat(for tool: Tool) {
        popover.close()
        afterThePopoverSettles { [weak self] in
            guard let self else { return }
            self.whenNoSignInIsRunning { [weak self] in
                guard let self, let wanted = HatDialogs.addHat(
                    remembered: self.store.accounts.compactMap(\.browser),
                    tool: tool
                ) else { return }
                if wanted.tool == .codex { return self.addCodexHat(wanted) }
                HatAddition(store: self.store, login: self.login).add(wanted) { [weak self] result in
                    self?.goOn(afterAdding: result)
                }
            }
        }
    }

    private func goOn(afterAdding result: Result<HatAddition.Ending, Error>) {
        switch result {
        case .success(.tookTheLiveLogin(let hat)):
            shownLogin.syncWithTheCurrentConfiguration(reportingErrors: true) { _ in return }
            RunLoop.main.perform {
                HatDialogs.inform("Already signed in", "\(hat.title) is the account in use right now, "
                    + "so its credentials were stored as they are. No login was needed.")
            }
        case .success(.needsALogin(let hat)):
            redraw()
            login.begin(hat.id, expecting: hat.email) { [weak self] result in
                if case .failure(let error) = result { self?.tellTheHatWasNotAdded(error) }
            }
        case .failure(is SignInNoLongerWanted):
            redraw()
        case .failure(let error):
            tellTheHatWasNotAdded(error)
        }
    }

    private func tellTheHatWasNotAdded(_ error: Error) {
        redraw()
        shownLogin.readAgain { return }
        RunLoop.main.perform { HatDialogs.present(error, title: "Could not add that hat") }
    }

    func relogin(_ id: String) {
        popover.close()
        afterThePopoverSettles { [weak self] in
            guard let self, let stored = self.store.accounts.first(where: { $0.id == id }) else { return }
            let hat = self.codex.usage.book.getHatWithItsDeadLogin(stored, worn: self.store.codexActiveID)
            self.whenNoSignInIsRunning { [weak self] in
                guard let self else { return }
                if hat.isSwitchable, !HatDialogs.hasConfirmedLoginAnyway(for: hat) { return }
                if hat.browser?.overridesBrowser != true {
                    self.chooseBrowserNow(id)
                    guard self.store.accounts.first(where: { $0.id == id })?.browser?.overridesBrowser == true
                    else { return }
                }
                if hat.wornTool == .codex { return self.reloginCodex(id) }
                self.login.begin(id, expecting: self.store.accounts.first { $0.id == id }?.email) { [weak self] in
                    guard case .failure(let error) = $0 else { return }
                    self?.redraw()
                    RunLoop.main.perform { HatDialogs.present(error, title: "Could not start that login") }
                }
            }
        }
    }

    func rename(_ id: String) {
        popover.close()
        afterThePopoverSettles { [weak self] in
            guard let self, var hat = self.store.accounts.first(where: { $0.id == id }),
                  let chosen = HatDialogs.rename(hat) else { return }
            hat.name = chosen
            self.apply(hat)
        }
    }

    func chooseBrowser(_ id: String) {
        popover.close()
        afterThePopoverSettles { [weak self] in self?.chooseBrowserNow(id) }
    }

    private func chooseBrowserNow(_ id: String) {
        guard var hat = store.accounts.first(where: { $0.id == id }),
              let chosen = HatDialogs.browser(for: hat, remembered: store.accounts.compactMap(\.browser)) else { return }
        hat.browser = chosen
        apply(hat)
    }

    private func apply(_ hat: Account) {
        do {
            try store.update(hat)
            redraw()
        } catch {
            redraw()
            HatDialogs.present(error, title: "Could not save that change")
        }
    }

    func setVacation(_ id: String, on: Bool) {
        VacationChange(
            redraw: { [weak self] in self?.redraw() },
            poll: { [weak self] in
                guard let self else { return }
                self.usage.poll(self.hatsForUsage(), from: .person)
            },
            sayItCouldNotSave: { error in
                RunLoop.main.perform { HatDialogs.present(error, title: "Could not save that change") }
            }
        ).apply(id, on: on, at: Date(), in: store)
    }

    func remove(_ id: String) {
        popover.close()
        afterThePopoverSettles { [weak self] in
            guard let self, let hat = self.store.accounts.first(where: { $0.id == id }) else { return }
            if hat.wornTool == .codex { self.noticeTheWornCodexHat() }
            let codex = CodexRemoval.of(
                hat,
                in: self.store,
                home: self.codex.desk.world.home,
                unsaved: self.codex.desk.heldIDs(),
                at: Date()
            )
            guard HatDialogs.hasConfirmedRemoval(of: hat, codex: codex),
                  self.hasConfirmedLosingTheCodexGateway(by: hat) else { return }
            let worn = self.store.codexActiveID
            do {
                try self.store.remove(id, forgettingIn: self.settings) {
                    self.settings = $0
                    self.saveSettings()
                    self.codex.desk.forgetTheRemoved(id)
                }
                self.dropTheCodexSwitchBack(ifNoLongerWorn: worn)
                self.redraw()
                self.usage.poll(self.hatsForUsage(), from: .person)
            } catch {
                self.dropTheCodexSwitchBack(ifNoLongerWorn: worn)
                self.redraw()
                HatDialogs.present(error, title: "Could not remove that hat")
            }
        }
    }
}
