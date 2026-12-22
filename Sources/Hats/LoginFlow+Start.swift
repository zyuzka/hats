import Foundation

extension LoginFlow {
    func startAgain(
        _ command: SignInCommand,
        after reason: String,
        showing model: SignInModel
    ) throws {
        defer { inFlight.commandToStartAgain = nil }
        let copy = try store.system.copyForSignIn(command.executable)
        journaling("signIn.startedAgain", ["after": "\(command.executable): \(reason)", "path": copy.path])
        model.transcript = SignInTranscript()
        model.code = ""
        try start(command.createCopy(startedFrom: copy.path), showing: model)
    }

    func start(_ command: SignInCommand, showing model: SignInModel) throws {
        let run = SignInRun()
        model.submit = { [weak run, weak model] code in
            run?.send(code)
            model?.code = ""
        }
        run.changed = { [weak model] transcript in model?.transcript = transcript }
        run.ended = { [weak self] ending in self?.theSignInEnded(ending) }
        try run.start(command)
        inFlight.run = run
    }
}
