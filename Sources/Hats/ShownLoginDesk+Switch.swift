import Foundation

typealias ClaudeSwitching = (CLIConfiguration) throws -> Bool

struct HatToPutOn {
    let hat: String
    let isByHand: Bool
    let reportingErrors: Bool
    let requireStillWanted: () throws -> Void
    let switching: ClaudeSwitching
    let settling: (Result<Bool, Error>) -> Void
    let refusing: (Error) -> Void
    let done: (Result<Bool, Error>) -> Void
}

extension ShownLoginDesk {
    func canStartASwitch(byHand isByHand: Bool) -> Bool { isByHand ? !isSwitchingByHand : !isSwitching }

    func hasStartedPuttingOn(_ wanted: HatToPutOn) -> Bool {
        guard canStartASwitch(byHand: wanted.isByHand) else { return false }
        switches.append(wanted.isByHand)
        takeATurn(toPutOn: wanted)

        return true
    }

    private func takeATurn(toPutOn wanted: HatToPutOn, agreeingTo consent: LoginConsent? = nil) {
        store.takeATurn(requiring: wanted.requireStillWanted) { [self] operation, end in
            operation.consent = consent
            do {
                try store.begin(operation, toPutOn: wanted.hat)
            } catch {
                store.end(operation)
                return settle(
                    .failure(error),
                    of: wanted,
                    using: nil,
                    then: end
                )
            }
            store.ask(in: operation) { [store] in store.lookBeforeAWrite() } then: { [self] look in
                if let name = look.name { operation.take(.name(name)) }
                let found = look.found
                store.perform(operation) {
                    try wanted.switching(found.get())
                } then: { [self] result in
                    askOrSettle(
                        result,
                        of: wanted,
                        using: try? found.get(),
                        then: end
                    )
                }
            }
        }
    }

    private func askOrSettle(
        _ result: Result<Bool, Error>,
        of wanted: HatToPutOn,
        using configuration: CLIConfiguration?,
        then end: @escaping () -> Void
    ) {
        guard wanted.isByHand, case .failure(let error) = result, let found = error.loginOfAnotherOwner else {
            return settle(
                result,
                of: wanted,
                using: configuration,
                then: end
            )
        }
        end()
        askAboutTheOwner(found) { [self] mayReplace in
            guard !mayReplace else { return takeATurn(toPutOn: wanted, agreeingTo: found.consent) }
            settle(
                result,
                of: wanted,
                using: configuration
            ) { return }
        }
    }

    private func settle(
        _ result: Result<Bool, Error>,
        of wanted: HatToPutOn,
        using configuration: CLIConfiguration?,
        then end: () -> Void
    ) {
        defer { end() }
        switches.removeFirst()
        if let configuration, HandWear.isWorn(after: result),
           let email = store.claudeHats.first(where: { $0.id == wanted.hat })?.email {
            shown = .read(.account(email), using: configuration)
        }
        noteTheFailure(of: wanted, in: result)
        wanted.settling(result)
        switch result {
        case .success:
            redraw()
            syncWithTheCurrentConfiguration(reportingErrors: wanted.reportingErrors) { _ in wanted.done(result) }
        case .failure(is WornButNotSaved), .failure(SwitchError.liveMoved):
            redraw()
            syncWithTheCurrentConfiguration(reportingErrors: false) { _ in wanted.done(result) }
        case .failure(let error):
            wanted.refusing(error)
            wanted.done(result)
        }
    }

    private func noteTheFailure(of wanted: HatToPutOn, in result: Result<Bool, Error>) {
        guard wanted.isByHand, case .failure(let error) = result,
              let line = HandWear.failedLine(wanted.hat, on: .claudeCode, because: error) else { return }
        store.journaling("wear.failed", line)
    }
}
