import Foundation

struct SignInNoLongerWanted: Error {}

struct SignInStart {
    let command: SignInCommand
    let tried: [SkippedCopy]
    let model: SignInModel
    let mustStillHold: () throws -> Void
    let isWanted: () -> Bool
    let done: LoginFlow.Started

    func createNext(on command: SignInCommand, after tried: [SkippedCopy]) -> SignInStart {
        SignInStart(
            command: command,
            tried: tried,
            model: model,
            mustStillHold: mustStillHold,
            isWanted: isWanted,
            done: done
        )
    }
}

extension LoginFlow {
    func start(_ start: SignInStart) {
        do {
            try startRun(start)
            start.done(.success(()))
        } catch {
            let failed = SkippedCopy(
                path: start.command.executable,
                reason: error.localizedDescription,
                couldNotStart: true
            )
            startAgain(start, failed: failed)
        }
    }

    func startAgain(_ start: SignInStart, failed: SkippedCopy) {
        let everyFailure = start.tried + [failed]
        store.turns.ask { [store] in
            Result { try store.system.copyForSignIn(everyFailure) }
        } then: { [self] found in
            guard start.isWanted() else { return start.done(.failure(SignInNoLongerWanted())) }
            do {
                let copy = try found.get()
                guard !everyFailure.contains(where: { $0.path == copy.path }) else {
                    throw SwitchError.cliDoesNotStart(everyFailure)
                }
                try start.mustStillHold()
                goOn(
                    with: start,
                    on: copy,
                    after: everyFailure
                )
            } catch {
                start.done(.failure(error))
            }
        }
    }

    private func goOn(
        with earlier: SignInStart,
        on copy: ClaudeCopy,
        after everyFailure: [SkippedCopy]
    ) {
        journaling("signIn.startedAgain", [
            "after": everyFailure.last?.text ?? "-",
            "path": copy.path,
        ])
        earlier.model.transcript = SignInTranscript()
        earlier.model.code = ""
        earlier.model.trouble = nil
        start(earlier.createNext(
            on: earlier.command.createCopy(startedFrom: copy.path, own: store.system.ownEnvironment()),
            after: everyFailure + copy.skipped
        ))
    }

    private func startRun(_ start: SignInStart) throws {
        let model = start.model
        let run = SignInRun()
        model.submit = { [weak run, weak model] code in
            guard let run, run.hasSent(code) else {
                model?.trouble = HatsCopy.signInCodeNotTaken
                return
            }
            model?.code = ""
            model?.trouble = nil
        }
        run.changed = { [weak model] transcript in model?.transcript = transcript }
        run.ended = { [weak self] ending in self?.theSignInEnded(ending) }
        try run.start(start.command)
        inFlight.begin(SignInAttempt(
            run: run,
            command: start.command,
            tried: start.tried,
            mustStillHold: start.mustStillHold
        ))
    }
}
