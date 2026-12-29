import AppKit

extension AppDelegate {
    func decideAutoSwitch(from call: AutoSwitchCall) {
        let snapshot = popover.model.snapshot
        let now = Date()
        let world = AutoSwitchWorld.of(snapshot: snapshot, watch: usage, from: call)
            .after(loginEnd.findEnded())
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
        guard let id = outcome.wearsHat else { return }
        performAutoSwitch(to: id, outcome: outcome, at: now, titles: { snapshot.title(of: $0) })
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

    private func performAutoSwitch(
        to id: String,
        outcome: AutoSwitchOutcome,
        at now: Date,
        titles: @escaping (String) -> String
    ) {
        guard outcome.record != nil, changing == nil else { return }
        let policy = settings.autoSwitch
        _ = shownLogin.hasStartedPuttingOn(HatToPutOn(
            hat: id,
            isByHand: false,
            reportingErrors: false,
            switching: { [self] configuration in
                try AutoSwitchOvertaken.requireStillWanted(
                    policy,
                    now: settings.autoSwitch,
                    target: store.accounts.first { $0.id == id }
                )

                return try store.hasSwitched(
                    by: outcome,
                    meters: wornMetersForTheJournal(),
                    targetMeters: metersForTheJournal(of: id),
                    using: configuration
                )
            },
            settling: { [self] result in
                noteTheAutoSwitch(
                    result,
                    of: outcome,
                    at: now,
                    titles: titles
                )
            },
            refusing: { [self] error in createRefusalFlow(polling: .outOfBand).take(error, of: id) },
            done: { [self] result in
                guard case .success(true) = outcome.getSwitch(from: result) else { return }
                usage.poll(hatsForUsage(), from: .outOfBand)
            }
        ))
    }

    private func noteTheAutoSwitch(
        _ result: Result<Bool, Error>,
        of outcome: AutoSwitchOutcome,
        at now: Date,
        titles: (String) -> String
    ) {
        guard let record = outcome.record else { return }
        if case .failure(let error) = result, error is WornButNotSaved {
            Journal.log("autoSwitch.notSaved", ["to": record.to, "reason": error.localizedDescription])
        }
        switch outcome.getSwitch(from: result) {
        case .success(true):
            settings.autoSwitchRecord = record
            saveSettings()
            Journal.log("autoSwitch.done", [
                "limit": record.journalReason,
                "to": record.to,
            ])
            let seen = usage.readAt[record.from]
            let notice = AutoSwitchEngine.notice(
                for: outcome,
                lastSeen: seen.map { now.timeIntervalSince($0) },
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
            Journal.log("autoSwitch.failed", ["to": record.to, "reason": error.localizedDescription])
            loginEnd.tellTheFailure(of: outcome, because: error, title: titles)
        }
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
        settings.autoSwitchRecord = nil
        saveSettings()
        wearByHand(record.from, from: .switchBack)
    }
}
