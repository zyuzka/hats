import AppKit

extension AppDelegate {
    var liveIdentity: LiveIdentity { shownLogin.shown.identity }

    func attachTheShownLogin() {
        shownLogin.redraw = { [weak self] in self?.redraw() }
        shownLogin.present = { error in
            RunLoop.main.perform { HatDialogs.present(error, title: "Could not read the accounts") }
        }
        shownLogin.attach(to: login)
        shownLogin.attach(to: usage)
    }
}
