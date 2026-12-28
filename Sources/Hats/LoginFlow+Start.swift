import Foundation

extension LoginFlow {
    func start(
        _ command: SignInCommand,
        after tried: [SkippedCopy],
        showing model: SignInModel
    ) throws {
        do {
            try startRun(
                command,
                after: tried,
                showing: model
            )
        } catch {
            let failed = SkippedCopy(
                path: command.executable,
                reason: error.localizedDescription,
                couldNotStart: true
            )
            try startAgain(
                command,
                after: tried,
                failed: failed,
                showing: model
            )
        }
    }

    func startAgain(
        _ command: SignInCommand,
        after tried: [SkippedCopy],
        failed: SkippedCopy,
        showing model: SignInModel
    ) throws {
        var everyFailure = tried
        everyFailure.append(failed)
        let copy = try store.system.copyForSignIn(everyFailure)
        guard !everyFailure.contains(where: { $0.path == copy.path }) else {
            throw SwitchError.cliDoesNotStart(everyFailure)
        }
        journaling("signIn.startedAgain", [
            "after": failed.text,
            "path": copy.path,
        ])
        model.transcript = SignInTranscript()
        model.code = ""
        model.trouble = nil
        let next = command.createCopy(startedFrom: copy.path, own: store.system.ownEnvironment())
        try start(
            next,
            after: everyFailure + copy.skipped,
            showing: model
        )
    }

    private func startRun(
        _ command: SignInCommand,
        after tried: [SkippedCopy],
        showing model: SignInModel
    ) throws {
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
        try run.start(command)
        inFlight.begin(SignInAttempt(
            run: run,
            command: command,
            tried: tried
        ))
    }
}
