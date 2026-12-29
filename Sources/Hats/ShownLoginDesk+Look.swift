import Foundation

extension ShownLoginDesk {
    func look(
        in operation: LoginOperation,
        writes: Bool = true,
        looks: Int = 1,
        with question: @escaping () -> ClaudeLook,
        then use: @escaping (ClaudeLook) -> Void
    ) {
        store.ask(in: operation) { [store] in
            let look = question()

            return (look, writes || Self.isStillTrue(look, in: store))
        } then: { [self] look, isStillTrue in
            guard !isStillTrue || (writes && !Self.isStillTrue(look, in: store)) else { return use(look) }
            guard looks < Self.mostLooks else {
                return use(ClaudeLook(found: .failure(SwitchError.liveChangedDuringTheCheck), name: nil))
            }
            self.look(
                in: operation,
                writes: writes,
                looks: looks + 1,
                with: question,
                then: use
            )
        }
    }

    private static func isStillTrue(_ look: ClaudeLook, in store: AccountStore) -> Bool {
        look.name.map {
            store.isStillTrue(
                $0,
                readingTheLogin: $0.hasReadTheLogin,
                needingTheName: true
            )
        } ?? true
    }

    func getClaim(asked: CredentialClaim, now: CredentialClaim?) -> CredentialClaim {
        let current = now ?? .forSync(duty: duty())

        return current == .noWatch ? asked : current
    }
}
