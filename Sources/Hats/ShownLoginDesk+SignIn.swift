import Foundation

extension ShownLoginDesk {
    func syncASignIn(
        using configuration: CLIConfiguration,
        reportingErrors: Bool,
        claiming getClaimNow: @escaping () -> CredentialClaim?,
        agreeingTo agreed: LoginOfAnotherOwner? = nil,
        then done: @escaping (String?) -> Void
    ) {
        let asked = getClaimNow() ?? .forSync(duty: duty())
        store.takeATurn { [self] operation, end in
            operation.consent = agreed?.consent
            let current = Kept<FoundConfiguration>()
            look(in: operation) { [store] in
                current.value = asked.isConfirmed ? store.findConfiguration() : Self.findRemembered(in: store)

                return store.look(at: .success(configuration))
            } then: { [self] look in
                let isShown = (try? current.value?.get())?.hasTheSettings(of: configuration) ?? false
                let sync = store.getSync(
                    from: look,
                    knowing: shown,
                    claiming: getClaim(asked: asked, now: getClaimNow()),
                    activating: false,
                    in: operation
                )
                let found = asked.isConfirmed ? sync.loginOfAnotherOwner : nil
                storedSignIn = isShown && (sync.hasStoredTheLiveLogin || found != nil) ? look.name : nil
                if storedSignIn != nil { shown = sync.shown }
                if let found {
                    end()
                    redraw()
                    return askAboutTheOwner(found) { [self] mayReplace in
                        guard mayReplace else { return done(found.address) }
                        syncASignIn(
                            using: configuration,
                            reportingErrors: reportingErrors,
                            claiming: getClaimNow,
                            agreeingTo: found,
                            then: done
                        )
                    }
                }
                let stored = findReconciled(in: sync.outcome, reportingErrors: reportingErrors || agreed != nil)
                if agreed != nil, stored == nil, !sync.hasFailed { present(SwitchError.identityUnknown) }
                done(stored ?? agreed?.address)
                end()
            }
        }
    }

    func syncIfTheConfigurationChanged(
        since used: CLIConfiguration,
        then done: @escaping () -> Void
    ) {
        let claim = CredentialClaim.forSync(duty: duty())
        store.takeATurn { [self] operation, end in
            let stored = storedSignIn
            look(in: operation) { [store] in
                let found = store.findConfiguration()
                guard let stored, case .success(let now) = found, now.hasTheSettings(of: used),
                      store.isStillTrue(stored, readingTheLogin: true, needingTheName: true)
                else { return store.look(at: found) }

                return ClaudeLook(found: .success(stored.configuration), name: stored)
            } then: { [self] look in
                let sync = store.getSync(
                    from: look,
                    knowing: shown,
                    claiming: getClaim(asked: claim, now: nil),
                    activating: true,
                    in: operation
                )
                if !sync.isLeftUnclaimed { shown = sync.shown }
                _ = findReconciled(in: sync.outcome, reportingErrors: false)
                done()
                end()
            }
        }
    }

    private static func findRemembered(in store: AccountStore) -> FoundConfiguration {
        FoundConfiguration { try CLIState.configurationRemembered(world: store.system) }
    }
}

private final class Kept<Value> {
    var value: Value?
}
