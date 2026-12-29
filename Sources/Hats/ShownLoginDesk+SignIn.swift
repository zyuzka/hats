import Foundation

extension ShownLoginDesk {
    func syncASignIn(
        using configuration: CLIConfiguration,
        reportingErrors: Bool,
        claiming getClaimNow: @escaping () -> CredentialClaim?,
        then done: @escaping (String?) -> Void
    ) {
        let asked = getClaimNow() ?? .forSync(duty: duty())
        store.turns.take { [self] end in
            let operation = store.createOperation { return }
            let current = Kept<FoundConfiguration>()
            look { [store] in
                current.value = asked.isConfirmed ? store.findConfiguration() : Self.findRemembered(in: store)

                return store.look(at: .success(configuration))
            } then: { [self] look in
                isTheSignInShown = (try? current.value?.get())?.hasTheSettings(of: configuration) ?? false
                let sync = store.getSync(
                    from: look,
                    knowing: shown,
                    claiming: getClaim(asked: asked, now: getClaimNow()),
                    activating: false,
                    in: operation
                )
                if isTheSignInShown { shown = sync.shown }
                done(findReconciled(in: sync.outcome, reportingErrors: reportingErrors))
                end()
            }
        }
    }

    func syncIfTheConfigurationChanged(
        since used: CLIConfiguration,
        then done: @escaping () -> Void
    ) {
        let claim = CredentialClaim.forSync(duty: duty())
        store.turns.take { [self] end in
            let isShown = isTheSignInShown
            let operation = store.createOperation { return }
            look { [store] in
                let found = store.findConfiguration()
                guard isShown, case .success(let now) = found, now.hasTheSettings(of: used) else {
                    return store.look(at: found)
                }

                return ClaudeLook(found: found, name: nil)
            } then: { [self] look in
                if look.name == nil, case .success = look.found {
                    makeTheShownHatActive()
                } else {
                    finish(
                        look,
                        reportingErrors: false,
                        claiming: getClaim(asked: claim, now: nil),
                        in: operation
                    )
                }
                done()
                end()
            }
        }
    }

    private func makeTheShownHatActive() {
        guard let hat = store.claudeHats.first(where: { ClaudeDoors.isWorn($0, live: shown.identity.email) }),
              hat.id != store.activeID else { return }
        do {
            try store.setActive(hat.id, recording: "the account list")
        } catch {
            note(error.localizedDescription, shownToTheUser: false)
        }
    }

    private static func findRemembered(in store: AccountStore) -> FoundConfiguration {
        FoundConfiguration { try CLIState.configurationRemembered(world: store.system) }
    }
}

private final class Kept<Value> {
    var value: Value?
}
