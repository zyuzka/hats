import AppKit

extension AppDelegate {
    func decideAutoSwitch(from call: AutoSwitchCall) {
        previousLoginNotice.forget(whenProvenAt: usage.wornLoginProvenAt)
        let snapshot = popover.model.snapshot
        let now = Date()
        let world = getAutoSwitchWorld(from: call)
        handWornClicks.settle(in: world, at: now)
        noteTheHandWorn(world.handWorn, in: \.handWorn)
        let outcome = AutoSwitchEngine.outcome(policy: settings.autoSwitch, world: world, now: now)
        let holding = AutoSwitchEngine.reasonForHolding(policy: settings.autoSwitch, world: world, at: now)
        if world.blindness.landedAPoll {
            pollsLanded += 1
            let raised = AutoSwitchWarning.whileTheEndedHatStays(
                settings.autoSwitch,
                world: world,
                holding: holding
            ) ?? AutoSwitchWarning.of(
                decision: outcome.decision,
                holding: holding,
                blindness: world.blindness,
                onVacation: world.onVacation,
                stranded: AutoSwitchEngine.strandedWhileBlind(policy: settings.autoSwitch, world: world, at: now)
            )
            let warning = loginEnd.confirm(raised, isStillEnded: loginEnd.isStillGone)
            noteTheWarning(warning, on: snapshot, at: now)
        } else if lastAutoSwitchWarning != nil,
                  loginEnd.confirm(lastAutoSwitchWarning, isStillEnded: loginEnd.isStillGone) == nil {
            lastAutoSwitchWarning = nil
            redraw()
        }
        if case .hold = outcome.decision {
            lastAutoSwitchNowhere.clear()
            noteHolding(holding, missedPolls: world.blindness.missedPolls)
            return
        }
        lastAutoSwitchHold = nil
        if case .nowhereToGo(let deadEnd) = outcome.decision {
            noteNowhereToGo(deadEnd, wearing: world.wearing)
            return
        }
        lastAutoSwitchNowhere.clear()
        performAutoSwitch(outcome, from: call)
    }

    private func noteTheWarning(_ warning: AutoSwitchWarning?, on snapshot: HatsSnapshot, at now: Date) {
        let change = AutoSwitchWarningChange.of(
            warning,
            held: lastAutoSwitchWarning,
            announced: lastAnnouncedWarning,
            notifies: settings.autoSwitch.wantsNotifications
        )
        lastAutoSwitchWarning = change.keeps
        lastAnnouncedWarning = change.remembers
        if change.redraws { redraw() }
        loginEnd.tell(warning, notifies: settings.autoSwitch.notifies)
        guard change.announces, let warning else { return }
        let text = warning.text(hat: snapshot.wearing?.title ?? "this hat", now: now)
        Notifier.post(title: text.0, body: text.1)
    }

    func getAutoSwitchWorld(from call: AutoSwitchCall) -> AutoSwitchWorld {
        var snapshot = popover.model.snapshot
        snapshot.rows = createClaudeRows()

        return AutoSwitchWorld.of(snapshot: snapshot, watch: usage, from: call)
            .after(loginEnd.findEnded())
            .keeping(settings.handWorn, at: Date())
    }

    private func performAutoSwitch(_ outcome: AutoSwitchOutcome, from call: AutoSwitchCall) {
        guard changing == nil else { return }
        let landedBefore = pollsLanded
        let flow = AutoSwitchFlow(
            desk: shownLogin,
            decide: { [self] call in
                AutoSwitchEngine.outcome(
                    policy: settings.autoSwitch,
                    world: getAutoSwitchWorld(from: call),
                    now: Date()
                )
            },
            switching: { [self] outcome, configuration in
                try store.hasSwitched(
                    by: outcome,
                    meters: wornMetersForTheJournal(),
                    targetMeters: outcome.wearsHat.map(metersForTheJournal) ?? .unavailable,
                    using: configuration
                )
            },
            settled: { [self] in noteTheAutoSwitch($0, of: $1) },
            refused: { [self] in createRefusalFlow(polling: .outOfBand).take($0, of: $1) },
            hasPutOn: { [self] in usage.poll(hatsForUsage(), from: .outOfBand) },
            decideAgain: { [self] in decideAutoSwitch(from: pollsLanded == landedBefore ? call : .aPollLanded) }
        )
        flow.start(outcome, from: call)
    }

    private func noteTheAutoSwitch(_ result: Result<Bool, Error>, of outcome: AutoSwitchOutcome) {
        guard let record = outcome.record else { return }
        let titles = popover.model.snapshot.title
        if case .failure(let error) = result, error is WornButNotSaved {
            Journal.log("autoSwitch.notSaved", ["to": record.to, "reason": error.localizedDescription])
        }
        switch outcome.getSwitch(from: result) {
        case .success(true):
            previousLoginNotice.forget()
            settings.autoSwitchRecord = record
            saveSettings()
            Journal.log("autoSwitch.done", [
                "limit": record.journalReason,
                "to": record.to,
            ])
            let seen = usage.readAt[record.from]
            let notice = AutoSwitchEngine.notice(
                for: outcome,
                lastSeen: seen.map { record.firedAt.timeIntervalSince($0) },
                title: titles
            )
            if let notice, record.hasTheLoginEnded == true {
                Notifier.postShownInFront(title: notice.0, body: notice.1)
            } else if let notice {
                Notifier.post(title: notice.0, body: notice.1)
            }
        case .success(false), .failure(SwitchError.liveMoved):
            noteTheLoginMoved(record)
        case .failure(is AutoSwitchOvertaken):
            Journal.log("autoSwitch.overtaken", ["to": record.to])
        case .failure(let error):
            noteTheFailure(error, of: outcome, to: record.to)
        }
    }

    private func noteTheFailure(_ error: Error, of outcome: AutoSwitchOutcome, to hat: String) {
        guard !error.isAboutAnotherOwner else { return }
        Journal.log("autoSwitch.failed", ["to": hat, "reason": error.localizedDescription])
        if let notice = previousLoginNotice.findUntold(error, of: outcome) {
            Notifier.postShownInFront(title: notice.title, body: notice.body)
        }
        guard !(error is PreviousLoginTooLarge) else { return }
        loginEnd.tellTheFailure(of: outcome, because: error, title: popover.model.snapshot.title)
    }

    private func noteTheLoginMoved(_ record: AutoSwitchRecord) {
        Journal.log("autoSwitch.loginMoved", [
            "from": record.from,
            "to": record.to,
        ])
        settings.autoSwitchRecord = nil
        saveSettings()
    }

    func noteNowhereToGo(_ deadEnd: AutoSwitchDeadEnd, wearing: String?) {
        let line = NowhereToGoLine.of(deadEnd)
        guard lastAutoSwitchNowhere.shouldWrite(line.key) else { return }
        Journal.log("autoSwitch.nowhereToGo", [
            "limit": line.limit,
            "reason": line.reason,
            "wearing": wearing ?? "-",
        ])
    }

    func noteHolding(_ reason: AutoSwitchHold?, missedPolls: Int = 0) {
        guard lastAutoSwitchHold != reason else { return }
        lastAutoSwitchHold = reason
        guard let reason, reason.isWorthAJournalLine else { return }
        let meter = wornMetersForTheJournal()
        Journal.log("autoSwitch.holding", [
            "reason": reason.rawValue,
            "missedPolls": String(missedPolls),
            "usage": meter.line,
            "usageAge": meter.age,
        ])
    }

    func updateAutoSwitch(_ policy: AutoSwitchPolicy) {
        let switchedOn = policy.hasJustBeenTurnedOn(from: settings.autoSwitch)
        settings.autoSwitch = policy
        saveSettings()
        if policy.wantsNotifications { Notifier.askOnce() }
        if switchedOn { forgetWhatTheSwitchHasSeen() }
        decideAutoSwitch(from: .theToggleChanged)
        redraw()
        if switchedOn { usage.poll(hatsForUsage(), from: .person) }
    }

    func forgetWhatTheSwitchHasSeen() {
        usage.forgetTheMissedPolls()
        lastAutoSwitchWarning = nil
        lastAnnouncedWarning = nil
    }

    func switchBack() {
        guard let record = settings.autoSwitchRecord else { return }
        settings.autoSwitchRecord?.seenInPopover = false
        saveSettings()
        wearByHand(record.from, from: .switchBack)
    }
}
