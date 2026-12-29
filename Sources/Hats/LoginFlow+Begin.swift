import Foundation

struct SignInStarting: LocalizedError {
    var errorDescription: String? { "another sign-in is starting. Nothing was changed. Try again in a moment." }
}

private struct SignInLook {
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
        then done: @escaping Started
    ) {
        guard !isStarting else { return done(.failure(SignInStarting())) }
        isStarting = true
        store.turns.take { [self] end in
            startAndWatch(id, expecting: expecting) { [self] result in
                isStarting = false
                end()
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
        }
    }

    private func startAndWatch(
        _ id: String,
        expecting: String?,
        then done: @escaping Started
    ) {
        store.turns.ask { [store] in
            Result { try Self.look(in: store) }
        } then: { [self] result in
            guard !isAbandoned else { return done(.failure(SignInNoLongerWanted())) }
            switch result {
            case .failure(let error):
                done(.failure(error))
            case .success(let look):
                store(
                    id,
                    knowing: look,
                    expecting: expecting,
                    then: done
                )
            }
        }
    }

    private static func look(in store: AccountStore) throws -> SignInLook {
        let configuration = try store.findConfiguration().get()
        let copy = try store.system.copyForSignIn([])
        let name = store.getStatedName(in: configuration)

        return SignInLook(
            configuration: configuration,
            copy: copy,
            name: name,
            copyToStart: Result { try store.system.currentCopy() ?? store.system.copyForSignIn([]) }
        )
    }

    private func store(
        _ id: String,
        knowing look: SignInLook,
        expecting: String?,
        then done: @escaping Started
    ) {
        let operation = LoginOperation()
        operation.take(.name(look.name))
        store.perform(operation) { [self] in
            guard !isAbandoned else { throw SignInNoLongerWanted() }
            let command = try store.beginLogin(
                id,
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
        then done: @escaping Started
    ) {
        openTheSignIn(
            command,
            after: skipped,
            expecting: expecting
        ) { [self] result in
            if case .success = result {
                awaitCompletion(
                    expecting: expecting,
                    identityBefore: look.name.identity,
                    credentialBefore: look.name.facts.live ?? .unreadable,
                    using: look.configuration
                )
            }
            done(result)
        }
    }

    func openTheSignIn(
        _ command: SignInCommand,
        after skipped: [SkippedCopy],
        expecting: String?,
        then done: @escaping Started
    ) {
        let model = SignInModel(title: HatsCopy.signingInAs(expecting))
        model.stop = { [weak self] in self?.cancelTheSignIn() }
        listenToTheWindow()
        start(SignInStart(
            command: command,
            tried: skipped,
            model: model,
            isWanted: { [weak self] in self.map { !$0.isAbandoned } ?? false },
            done: { [self] result in
                if case .success = result { setShown(model) }
                done(result)
            }
        ))
    }
}
