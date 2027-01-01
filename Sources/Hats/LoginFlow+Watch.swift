import Foundation

extension LoginFlow {
    func awaitCompletion(
        expecting: String?,
        hat: String,
        identityBefore: LiveIdentity,
        credentialBefore: LiveSlotNow,
        leaving earlierHat: String?,
        using configuration: CLIConfiguration
    ) {
        let generation = generations.take()
        let run = LoginWatchRun(
            reader: reader,
            world: world,
            duty: WatchDutyControl(
                isOnDuty: { [weak self] in self?.generations.isOnDuty($0) ?? false },
                isTheCurrent: { [weak self] in self?.generations.isTheCurrent($0) ?? false },
                standDown: { [weak self] in self?.generations.standDown($0) },
                stopPolling: { [weak self] in self?.generations.stopPolling($0) }
            ),
            generation: generation,
            watch: LoginWatch(expecting: expecting, identityBefore: identityBefore),
            deadline: Date().addingTimeInterval(SignInProcess.longestWait),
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
        let earlier = findEarlierLogin(
            in: earlierHat,
            signingInTo: hat,
            using: configuration,
            during: generation
        )
        run.renewalSeen = { earlier?.see($0) }
        run.signInSettled = { [weak self] in self?.signInSettled() }
        run.start()
    }

    private func findEarlierLogin(
        in earlierHat: String?,
        signingInTo target: String,
        using configuration: CLIConfiguration,
        during generation: Int
    ) -> EarlierHatLogin? {
        guard let worn = store.claudeHats.first(where: { $0.id == earlierHat }), worn.id != target else { return nil }

        return EarlierHatLogin(of: worn, journaling: journaling) { [weak self] login, identity, done in
            guard let self else { return done(.failure(SignInNoLongerWanted())) }
            store.keepRenewedLogin(
                RenewalToKeep(
                    login: login,
                    hat: worn.id,
                    target: target,
                    identity: identity,
                    configuration: configuration
                ),
                requiring: { [weak self] in
                    guard self?.generations.isOnDuty(generation) == true else { throw SignInNoLongerWanted() }
                },
                then: done
            )
        }
    }
}
