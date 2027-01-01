import AppKit

extension AppDelegate {
    func wear(_ id: String) {
        handWear.click(id)
    }

    func wearByHand(_ id: String, from: HandWear.From) {
        handWear.wear(id, from: from)
    }

    private var handWear: HandWearFlow {
        HandWearFlow(
            hat: { [weak self] id in
                guard let self, let stored = self.store.accounts.first(where: { $0.id == id }) else { return nil }

                return self.codex.usage.book.getHatWithItsDeadLogin(stored, worn: self.store.codexActiveID)
            },
            worn: { [weak self] tool in self?.wornHatID(on: tool) },
            shownIn: { [weak self] in self?.shownLogin.shown.configuration },
            settle: { [weak self] work in
                guard let self else { return }
                PopoverSettle.run(
                    isShown: self.popover.isShown,
                    close: { self.popover.close() },
                    later: self.afterThePopoverSettles,
                    work: work
                )
            },
            confirm: { HatDialogs.hasConfirmedWearingOnVacation($0) },
            leave: { [weak self] hat, from, asked, go in
                self?.askBeforeAnotherCodexOrganization(hat, from: from, asked: asked, go: go)
            },
            put: { [weak self] hat, asked, done in self?.putOn(hat, asked: asked, then: done) },
            redraw: { [weak self] in self?.redraw() },
            journaling: { [weak self] operation, line in self?.store.journaling(operation, line) },
            noteTheClick: { [weak self] in self?.noteTheClick(on: $0) },
            keepOn: { [weak self] in self?.keepOnTheHandWorn($0) }
        )
    }

    private func codexOwner(of id: String?) -> CodexOwner? {
        guard let id, let hat = store.codexHats.first(where: { $0.id == id }) else { return nil }

        return store.codexTicket(hat)?.owner
    }

    private func wornHatID(on tool: Tool) -> String? {
        switch tool {
        case .claudeCode: return popover.model.snapshot.wearing(on: .claudeCode)?.id
        case .codex: return store.codexActiveID
        }
    }

    private func putOn(_ hat: Account, asked: HandWear.Asked, then done: @escaping (Bool) -> Void) {
        let (id, worn) = (hat.id, asked.over)
        if ClaudeDoors.route(ofAClickOn: id, among: store.accounts) == .codex {
            return wearCodex(id, over: codexOwner(of: worn), then: done)
        }
        guard changing == nil, shownLogin.canStartASwitch(byHand: true) else { return redraw() }
        changing = id
        let clicked = HatClicked(hat)
        let takenAway = whatTheWearTakesAway()
        redraw()
        let expected = worn.flatMap { worn in store.accounts.first { $0.id == worn }?.email }
        let work: () -> Void = { [weak self] in
            self?.switchClaude(
                to: clicked,
                over: (expected, asked.shownIn),
                puttingBack: takenAway,
                then: done
            )
        }
        guard popover.isShown else { return work() }
        afterThePopoverSettles(work)
    }

    private func switchClaude(
        to clicked: HatClicked,
        over shown: (expected: String?, configuration: CLIConfiguration?),
        puttingBack takenAway: WhatTheWearTookAway,
        then done: @escaping (Bool) -> Void
    ) {
        let id = clicked.id
        let hasStarted = shownLogin.hasStartedPuttingOn(HatToPutOn(
            hat: id,
            isByHand: true,
            reportingErrors: true,
            requireStillWanted: { [store] in try clicked.requireStillReady(among: store.claudeHats) },
            switching: { [self] configuration in
                try store.hasSwitched(
                    to: id,
                    over: shown.expected,
                    shownIn: shown.configuration,
                    meters: wornMetersForTheJournal(),
                    targetMeters: metersForTheJournal(of: id),
                    using: configuration
                )
            },
            settling: { [self] result in
                changing = nil
                switch result {
                case .success(let hasChanged):
                    done(hasChanged)
                case .failure(let error):
                    done(HandWear.hasChanged(after: error))
                    putBackWhatTheWearTookAway(takenAway)
                }
                guard HandWear.isWorn(after: result) else { return }
                settings.autoSwitchRecord = nil
                saveSettings()
                previousLoginNotice.forget()
            },
            refusing: { [self] error in createRefusalFlow(polling: .person).take(error, of: id) },
            done: { [self] result in
                switch result {
                case .success:
                    usage.poll(hatsForUsage(), from: .person)
                case .failure(SwitchError.liveMoved) where shown.expected != nil:
                    break
                case .failure(SwitchError.loginOfAnotherOwner):
                    break
                case .failure(let error):
                    if HandWear.hasChanged(after: error) { usage.poll(hatsForUsage(), from: .person) }
                    RunLoop.main.perform { HatDialogs.present(error, title: HandWear.getTitle(of: error)) }
                }
            }
        ))
        guard !hasStarted else { return }
        changing = nil
        redraw()
    }
}
