import Foundation

struct SignInStarting: LocalizedError {
    var errorDescription: String? { "another sign-in is starting. Nothing was changed. Try again in a moment." }
}

private struct SignInLook {
    let hat: String
    let configuration: CLIConfiguration
    let copy: ClaudeCopy
    let name: StatedName
    let copyToStart: Result<ClaudeCopy, Error>
}

extension LoginFlow {
    typealias Started = (Result<Void, Error>) -> Void

    func begin(
        _ id: String,
        expecting: String?,
        agreeingTo consent: LoginConsent? = nil,
        then done: @escaping Started
    ) {
        guard !isStarting else { return done(.failure(SignInStarting())) }
        isStarting = true
        store.takeATurn(requiring: { [self] in
            guard !isAbandoned else { throw SignInNoLongerWanted() }
        }, { [self] operation, end in
            operation.consent = consent
            startAndWatch(
                id,
                in: operation,
                expecting: expecting
            ) { [self] result in
                guard case .failure(let error) = result, let found = error.loginOfAnotherOwner else {
                    isStarting = false
                    end()
                    return finishStarting(result, then: done)
                }
                end()
                askAboutTheOwner(found) { [self] mayReplace in
                    guard mayReplace else {
                        return finishStarting(.failure(SignInNoLongerWanted()), then: done)
                    }
                    isStarting = false
                    begin(
                        id,
                        expecting: expecting,
                        agreeingTo: found.consent,
                        then: done
                    )
                }
            }
        })
    }

    private func finishStarting(_ result: Result<Void, Error>, then done: Started) {
        isStarting = false
        switch result {
        case .success:
            done(result)
        case .failure(is SignInNoLongerWanted):
            Journal.log("signIn.abandonedBeforeItsStart")
        case .failure(let error):
            closeAfterNotStarting(error)
            done(result)
        }
        resumeAfterTheAbandoned()
    }

    private func startAndWatch(
        _ id: String,
        in operation: LoginOperation,
        expecting: String?,
        then done: @escaping Started
    ) {
        store.ask(in: operation) { [store] in
            Result { try Self.look(for: id, in: store) }
        } then: { [self] result in
            guard !isAbandoned else { return done(.failure(SignInNoLongerWanted())) }
            switch result {
            case .failure(let error):
                done(.failure(error))
            case .success(let look):
                store(
                    look,
                    in: operation,
                    expecting: expecting,
                    then: done
                )
            }
        }
    }

    private static func look(for id: String, in store: AccountStore) throws -> SignInLook {
        let configuration = try store.findConfiguration().get()
        let copy = try store.system.copyForSignIn([])
        let name = store.getStatedName(in: configuration)

        return SignInLook(
            hat: id,
            configuration: configuration,
            copy: copy,
            name: name,
            copyToStart: Result { try store.system.currentCopy() ?? store.system.copyForSignIn([]) }
        )
    }

    private func store(
        _ look: SignInLook,
        in operation: LoginOperation,
        expecting: String?,
        then done: @escaping Started
    ) {
        operation.take(.name(look.name))
        store.perform(operation) { [self] in
            let command = try store.beginLogin(
                look.hat,
                from: look.copy,
                using: look.configuration
            )

            return (command, try look.copyToStart.get())
        } then: { [self] result in
            switch result {
            case .failure(let error):
                done(.failure(error))
            case .success(let (command, copy)):
                open(
                    command.createCopy(startedFrom: copy.path, own: store.system.ownEnvironment()),
                    after: copy.skipped,
                    expecting: expecting,
                    knowing: look,
                    in: operation,
                    then: done
                )
            }
        }
    }

    private func open(
        _ command: SignInCommand,
        after skipped: [SkippedCopy],
        expecting: String?,
        knowing look: SignInLook,
        in operation: LoginOperation,
        then done: @escaping Started
    ) {
        let browser = store.claudeHats.first { $0.id == look.hat }?.browser
        let requireStillTrue = { [store] in
            guard let hat = store.claudeHats.first(where: { $0.id == look.hat }) else {
                throw SwitchError.unknownAccount(look.hat)
            }
            guard hat.browser == browser else {
                throw HatChangedMeanwhile(hat: hat.display, what: "got another browser")
            }
            try store.within(operation) { _ = try store.getComparedLogins(using: look.configuration) }
        }
        openTheSignIn(
            command,
            after: skipped,
            expecting: expecting,
            requiring: requireStillTrue
        ) { [self] result in
            if case .success = result {
                awaitCompletion(
                    expecting: expecting,
                    hat: look.hat,
                    identityBefore: look.name.identity,
                    credentialBefore: look.name.facts.live ?? .unreadable,
                    leaving: operation.hatLeft ?? findHatOfAnUnreadLogin(look.name),
                    using: look.configuration
                )
            }
            done(result)
        }
    }

    private func findHatOfAnUnreadLogin(_ name: StatedName) -> String? {
        guard !name.hasReadTheLogin else { return nil }

        return name.identity.email.flatMap(store.findClaudeHat)?.id
    }

    func openTheSignIn(
        _ command: SignInCommand,
        after skipped: [SkippedCopy],
        expecting: String?,
        requiring mustStillHold: @escaping () throws -> Void,
        then done: @escaping Started
    ) {
        let model = SignInModel(title: HatsCopy.signingInAs(expecting))
        model.stop = { [weak self] in self?.cancelTheSignIn() }
        listenToTheWindow()
        start(SignInStart(
            command: command,
            tried: skipped,
            model: model,
            mustStillHold: mustStillHold,
            isWanted: { [weak self] in self.map { !$0.isAbandoned } ?? false },
            done: { [self] result in
                if case .success = result { setShown(model) }
                done(result)
            }
        ))
    }
}
