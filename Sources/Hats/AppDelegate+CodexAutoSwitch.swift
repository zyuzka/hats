import AppKit

struct CodexAutoSwitchMemory {
    var lastHold: AutoSwitchHold?
    var lastNowhere = NoteOnChange()
    var isWearing = false
    var failures = CodexAutoSwitchFailures()
    var lastWarning: AutoSwitchWarning?
    var lastAnnounced: AutoSwitchWarning?
    var roomNotices = CodexRoomNotices()
}

extension AppDelegate {
    func decideEverySwitch(from call: AutoSwitchCall) {
        decideAutoSwitch(from: call)
        decideCodexAutoSwitch(from: call)
    }

    func decideCodexAutoSwitch(from call: AutoSwitchCall) {
        let rows = codexRows(chromeNames: [:])
        let now = Date()
        let keychain = codex.usage.getKeychainStanding(of: rows.map(\.id))
        let handWorn = settleTheCodexHandWorn(rows: rows, keychain: keychain, at: now)
        guard !codexSwitch.isWearing else { return }
        let outcome = CodexAutoSwitch.outcome(
            policy: settings.codexAutoSwitch,
            rows: rows,
            keychain: keychain,
            handWorn: handWorn,
            allowed: settings.codexAllowedPairs,
            at: now
        )
        let reason = CodexAutoSwitch.reasonForHolding(
            policy: settings.codexAutoSwitch,
            rows: rows,
            keychain: keychain,
            handWorn: handWorn,
            allowed: settings.codexAllowedPairs,
            at: now
        )
        let warning = findCodexWarning(for: outcome, rows: rows, holding: reason)
        loginEnd.noteTheCodexLogins(codex.usage.book)
        noteTheCodexWarning(
            loginEnd.confirm(warning, isStillEnded: isTheCodexLoginStillEnded),
            rows: rows,
            at: now
        )
        switch outcome.decision {
        case .hold:
            codexSwitch.lastNowhere.clear()
            noteCodexHolding(reason, call: call)
        case .nowhereToGo(let deadEnd):
            codexSwitch.lastHold = nil
            noteCodexNowhereToGo(deadEnd, wearing: rows.first(where: \.isWearing)?.id)
        case .fireAfterTheEnd:
            break
        case .fire, .fireBlind:
            codexSwitch.lastHold = nil
            codexSwitch.lastNowhere.clear()
            let choice = createCodexAutoChoice(from: outcome, rows: rows) { [self] record in
                noteTheCodexFailure(record, reason: "the hat is gone", line: Self.createCodexSwitchLine(record))
            }
            guard let choice else { return }
            performCodexAutoSwitch(choice)
        }
    }

    private func findCodexWarning(
        for outcome: AutoSwitchOutcome,
        rows: [HatRowState],
        holding: AutoSwitchHold?
    ) -> AutoSwitchWarning? {
        let ended = CodexAutoSwitch.findEndedLogin(in: rows, book: codex.usage.book)

        return ended.map { .loginEnded($0, .codex) } ?? CodexAutoSwitch.warning(
            for: outcome,
            rows: rows,
            holding: holding
        )
    }

    private func performCodexAutoSwitch(_ first: CodexAutoChoice) {
        codexSwitch.isWearing = true
        var chosen: CodexAutoChoice?
        let decide = { [weak self] () -> CodexAutoPick? in
            chosen = self?.findFreshCodexAutoChoice()
            return chosen?.pick
        }
        codex.desk.wear(deciding: decide) { [weak self] result in
            guard let self else { return }
            self.codexSwitch.isWearing = false
            let decided = chosen?.record ?? first.record
            let line = Self.createCodexSwitchLine(decided)
            switch result {
            case .moved, .worn(.alreadyWorn, _):
                Journal.log("codexAutoSwitch.cancelled", line.merging(["reason": "theWornHatChanged"]) { $1 })
            case .notWanted:
                Journal.log("codexAutoSwitch.cancelled", line.merging(["reason": "theTargetIsNoLongerWanted"]) { $1 })
            case .failed(let reason):
                self.noteTheCodexFailure(decided, reason: reason, line: line)
            case .worn(let worn, let renewed):
                self.noteTheCodexAutoWear(worn, renewed: renewed, record: decided, line: line)
                self.readTheCodexUsage()
                let made = chosen ?? first
                if let notice = AutoSwitchEngine.notice(for: made.outcome, title: made.titles) {
                    Notifier.post(title: notice.0, body: notice.1)
                }
            }
            self.redraw()
        }
    }

    static func createCodexSwitchLine(_ record: AutoSwitchRecord) -> [String: String] {
        [
            "from": String(record.from.prefix(8)),
            "to": String(record.to.prefix(8)),
        ]
    }

    private func noteTheCodexFailure(_ record: AutoSwitchRecord, reason: String, line: [String: String]) {
        guard codexSwitch.failures.shouldWriteAFailure(from: record.from, to: record.to, reason: reason) else { return }
        Journal.log("codexAutoSwitch.failed", line.merging(["reason": reason]) { $1 })
    }

    private func noteTheCodexWarning(_ warning: AutoSwitchWarning?, rows: [HatRowState], at now: Date) {
        let change = AutoSwitchWarningChange.of(
            warning,
            held: codexSwitch.lastWarning,
            announced: codexSwitch.lastAnnounced,
            notifies: settings.codexAutoSwitch.wantsNotifications
        )
        codexSwitch.lastWarning = change.keeps
        codexSwitch.lastAnnounced = change.remembers
        if change.redraws { redraw() }
        loginEnd.tell(warning, notifies: settings.codexAutoSwitch.notifies)
        guard change.announces, let warning else { return }
        let elsewhere = warning.strandedBy?.hatsOfAnotherOrganization ?? []
        guard elsewhere.isEmpty || codexSwitch.roomNotices.shouldTell(about: elsewhere, at: now) else { return }
        let text = warning.text(hat: rows.first(where: \.isWearing)?.title ?? "this hat", now: now)
        Notifier.post(title: text.0, body: text.1)
    }

    private func noteTheCodexAutoWear(
        _ worn: CodexWorn,
        renewed: [CodexRenewed],
        record: AutoSwitchRecord,
        line: [String: String]
    ) {
        do {
            try store.noteCodexWear(record.to, outcome: worn, renewed: renewed)
        } catch {
            Journal.log("codexAutoSwitch.wearNotRecorded", line.merging(["reason": error.localizedDescription]) { $1 })
        }
        codexSwitch.failures.succeeded()
        settings.codexAutoSwitchRecord = record
        saveSettings()
        Journal.log("codexAutoSwitch.done", line.merging(["limit": record.journalReason]) { $1 })
    }

    private func noteCodexNowhereToGo(_ deadEnd: AutoSwitchDeadEnd, wearing: String?) {
        let line = NowhereToGoLine.of(deadEnd)
        guard codexSwitch.lastNowhere.shouldWrite(line.key) else { return }
        Journal.log("codexAutoSwitch.nowhereToGo", [
            "limit": line.limit,
            "reason": line.reason,
            "wearing": wearing.map { String($0.prefix(8)) } ?? "-",
        ])
    }

    private func noteCodexHolding(_ reason: AutoSwitchHold?, call: AutoSwitchCall) {
        guard codexSwitch.lastHold != reason else { return }
        codexSwitch.lastHold = reason
        guard let reason, reason.isWorthAJournalLine else { return }
        Journal.log("codexAutoSwitch.holding", ["reason": reason.rawValue, "on": "\(call)"])
    }
}
