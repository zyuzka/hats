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
            hat: { [weak self] id in self?.store.accounts.first { $0.id == id } },
            worn: { [weak self] tool in self?.wornHatID(on: tool) },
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
            put: { [weak self] hat, done in self?.putOn(hat, then: done) },
            redraw: { [weak self] in self?.redraw() },
            journaling: { [weak self] operation, line in self?.store.journaling(operation, line) }
        )
    }

    private func wornHatID(on tool: Tool) -> String? {
        switch tool {
        case .claudeCode: return popover.model.snapshot.wearing(on: .claudeCode)?.id
        case .codex: return store.codexActiveID
        }
    }

    private func putOn(_ hat: Account, then done: @escaping (Bool) -> Void) {
        let id = hat.id
        if ClaudeDoors.route(ofAClickOn: id, among: store.accounts) == .codex { return wearCodex(id, then: done) }
        changing = id
        let takenAway = whatTheWearTakesAway()
        redraw()
        afterThePopoverSettles { [weak self] in
            guard let self else { return }
            do {
                let hasChanged = try self.store.hasSwitched(
                    to: id,
                    meters: self.wornMetersForTheJournal(),
                    targetMeters: self.metersForTheJournal(of: id)
                )
                done(hasChanged)
                self.settings.autoSwitchRecord = nil
                self.saveSettings()
                self.changing = nil
                self.syncWithWorld()
                self.usage.poll(self.hatsForUsage())
            } catch {
                done(HandWear.hasChanged(after: error))
                self.putBackWhatTheWearTookAway(takenAway)
                self.changing = nil
                self.redrawAfterTheLiveSlotMayHaveMoved()
                HatDialogs.present(error)
            }
        }
    }
}
