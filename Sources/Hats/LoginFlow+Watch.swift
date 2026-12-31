import Foundation

extension LoginFlow {
    func awaitCompletion(
        expecting: String?,
        hat: String,
        identityBefore: LiveIdentity,
        credentialBefore: LiveSlotNow,
        using configuration: CLIConfiguration
    ) {
        let run = LoginWatchRun(
            reader: reader,
            world: world,
            duty: WatchDutyControl(
                isOnDuty: { [weak self] in self?.generations.isOnDuty($0) ?? false },
                isTheCurrent: { [weak self] in self?.generations.isTheCurrent($0) ?? false },
                standDown: { [weak self] in self?.generations.standDown($0) },
                stopPolling: { [weak self] in self?.generations.stopPolling($0) }
            ),
            generation: generations.take(),
            watch: LoginWatch(expecting: expecting, identityBefore: identityBefore),
            deadline: Date().addingTimeInterval(15 * 60),
            expecting: expecting,
            hat: hat,
            using: configuration,
            credentialBefore: credentialBefore
        )
        run.syncWithWorld = { [weak self] reporting, claim, configuration, done in
            guard let self else { return done(nil) }
            syncWithWorld(
                reporting,
                claim,
                configuration,
                done
            )
        }
        run.configurationLeft = { [weak self] configuration, done in
            guard let self else { return done() }
            configurationLeft(configuration, done)
        }
        run.lastTrouble = { [weak self] in
            guard let self else { return nil }
            return lastTrouble()
        }
        run.closeTheLoginWindow = { [weak self] in self?.cancelTheSignIn() }
        run.signInSettled = { [weak self] in self?.signInSettled() }
        run.start()
    }
}
