import Foundation

extension CodexDesk {
    func addHat(
        _ new: CodexNewHat,
        login data: Data,
        to store: AccountStore,
        then: @escaping (Result<CodexWorn?, Error>) -> Void
    ) throws {
        let hat = try store.addCodexHat(new, login: data, isLive: isOfTheAccountInTheFile(data))
        guard store.codexActiveID == hat.id else { return }
        noteWorn(hat.id)
        try signInAgain(hat.id, login: data, in: store, then: then)
    }

    func signInAgain(
        _ id: String,
        login data: Data,
        in store: AccountStore,
        then: @escaping (Result<CodexWorn?, Error>) -> Void
    ) throws {
        let ticket = try store.checkCodexRelogin(id, login: data)
        relogin(
            ticket,
            with: data,
            isWorn: store.codexActiveID == id,
            among: store.codexTickets
        ) { stored, result in
            store.noteCodexRelogin(id, login: data, stored: stored, outcome: try? result.get())
            then(result)
        }
    }

    private func isOfTheAccountInTheFile(_ data: Data) -> Bool {
        guard let owner = CodexAuth(data: data)?.owner else { return false }

        return world.home.readTheLoginInUse()?.owner == owner
    }
}

extension CodexHome {
    func readTheLoginInUse() -> CodexAuth? {
        guard (try? requireFileStore()) != nil else { return nil }

        return (try? readLiveChecked()).flatMap { $0 }.flatMap(CodexAuth.init(data:))
    }
}
