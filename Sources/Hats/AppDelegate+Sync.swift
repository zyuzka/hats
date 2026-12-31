import AppKit

extension AppDelegate {
    var liveIdentity: LiveIdentity { shownLogin.shown.identity }

    func findLoginOfAnotherOwner(for hat: Account) -> LoginOfAnotherOwner? {
        store.anotherOwners.find(
            of: hat.id,
            knowing: usage.logins.getLogin(of: hat.id),
            readAt: usage.lastPoll?.at
        )
    }

    func attachTheShownLogin() {
        shownLogin.redraw = { [weak self] in self?.redraw() }
        shownLogin.present = { error in
            RunLoop.main.perform { HatDialogs.present(error, title: "Could not read the accounts") }
        }
        shownLogin.askAboutTheOwner = { found, answer in
            RunLoop.main.perform { answer(HatDialogs.hasConfirmedReplacing(found)) }
        }
        shownLogin.attach(to: login)
        shownLogin.attach(to: usage)
    }
}
