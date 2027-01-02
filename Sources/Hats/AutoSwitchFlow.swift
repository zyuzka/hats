import Foundation

struct AutoSwitchOvertaken: LocalizedError {
    var errorDescription: String? {
        "the reason for the change or the list of hats was no longer the same when Hats had checked the logins"
    }
}

final class AutoSwitchChange {
    private(set) var outcome: AutoSwitchOutcome
    private let decide: () -> AutoSwitchOutcome

    init(_ outcome: AutoSwitchOutcome, deciding decide: @escaping () -> AutoSwitchOutcome) {
        self.outcome = outcome
        self.decide = decide
    }

    func requireStillWanted() throws {
        let now = decide()
        guard let to = now.wearsHat, to == outcome.wearsHat, now.record?.from == outcome.record?.from else {
            throw AutoSwitchOvertaken()
        }
        outcome = now
    }
}

struct AutoSwitchFlow {
    let desk: ShownLoginDesk
    let decide: (AutoSwitchCall) -> AutoSwitchOutcome
    let switching: (AutoSwitchOutcome, CLIConfiguration) throws -> Bool
    let settled: (Result<Bool, Error>, AutoSwitchOutcome) -> Void
    let refused: (Error, String) -> Void
    let hasPutOn: () -> Void
    let decideAgain: () -> Void

    func start(_ decided: AutoSwitchOutcome, from call: AutoSwitchCall) {
        guard decided.record != nil, let hat = decided.wearsHat else { return }
        let change = AutoSwitchChange(decided) { decide(call) }
        _ = desk.hasStartedPuttingOn(HatToPutOn(
            hat: hat,
            isByHand: false,
            reportingErrors: false,
            requireStillWanted: change.requireStillWanted,
            switching: { configuration in
                do {
                    return try switching(change.outcome, configuration)
                } catch SwitchError.hatsChangedDuringTheCheck {
                    throw AutoSwitchOvertaken()
                }
            },
            settling: { settled($0, change.outcome) },
            refusing: { error in
                guard !(error is AutoSwitchOvertaken) else { return }
                refused(error, hat)
            },
            done: { result in
                if case .failure(is AutoSwitchOvertaken) = result { return decideAgain() }
                guard case .success(true) = change.outcome.getSwitch(from: result) else { return }
                hasPutOn()
            }
        ))
    }
}
