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

    private func takeATurn(toPutOn wanted: HatToPutOn) {
        store.turns.take { [self] end in
            let operation = store.createOperation(requiring: wanted.requireStillWanted)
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
            store.turns.ask { [store] in store.lookBeforeAWrite() } then: { [self] look in
                if let name = look.name { operation.take(.name(name)) }
                let found = look.found
                store.perform(operation) {
                    try wanted.switching(found.get())
                } then: { [self] result in
                    settle(
                        result,
                        of: wanted,
                        using: try? found.get(),
                        then: end
                    )
                }
            }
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
        if let configuration, isWorn(after: result),
           let email = store.claudeHats.first(where: { $0.id == wanted.hat })?.email {
            shown = .read(.account(email), using: configuration)
        }
        wanted.settling(result)
        switch result {
        case .success:
            redraw()
            syncWithTheCurrentConfiguration(reportingErrors: wanted.reportingErrors) { _ in wanted.done(result) }
        case .failure(SwitchError.liveMoved):
            redraw()
            syncWithTheCurrentConfiguration(reportingErrors: false) { _ in wanted.done(result) }
        case .failure(let error):
            wanted.refusing(error)
            wanted.done(result)
        }
    }

    private func isWorn(after result: Result<Bool, Error>) -> Bool {
        guard case .failure(let error) = result else { return true }

        return error is WornButNotSaved
    }
}
