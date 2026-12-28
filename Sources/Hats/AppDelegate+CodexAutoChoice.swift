import AppKit

struct CodexAutoChoice {
    let record: AutoSwitchRecord
    let outcome: AutoSwitchOutcome
    let pick: CodexAutoPick
    let titles: (String) -> String
}

extension AppDelegate {
    func findFreshCodexAutoChoice() -> CodexAutoChoice? {
        let rows = codexRows(chromeNames: [:])
        let outcome = CodexAutoSwitch.outcome(
            policy: settings.codexAutoSwitch,
            rows: rows,
            keychain: codex.usage.getKeychainStanding(of: rows.map(\.id)),
            at: Date()
        )
        if let record = outcome.record, !isTheCodexLoginStillEnded(record) { return nil }

        return createCodexAutoChoice(from: outcome, rows: rows, whenTheHatIsGone: nil)
    }

    func createCodexAutoChoice(
        from outcome: AutoSwitchOutcome,
        rows: [HatRowState],
        whenTheHatIsGone: ((AutoSwitchRecord) -> Void)?
    ) -> CodexAutoChoice? {
        switch outcome.decision {
        case .fire, .fireBlind, .fireAfterTheEnd: break
        case .hold, .nowhereToGo: return nil
        }
        guard let record = outcome.record,
              codexSwitch.failures.allows(from: record.from, to: record.to) else { return nil }
        guard let hat = store.codexHats.first(where: { $0.id == record.to }), hat.vacationSince == nil,
              let ticket = store.codexTicket(hat), !ticket.needsSignIn else {
            whenTheHatIsGone?(record)
            return nil
        }
        let titles = Dictionary(rows.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })

        return CodexAutoChoice(
            record: record,
            outcome: outcome,
            pick: CodexAutoPick(target: ticket, insteadOf: record.from, among: store.codexTickets),
            titles: { titles[$0] ?? $0 }
        )
    }
}
