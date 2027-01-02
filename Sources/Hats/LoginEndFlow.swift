import Foundation

struct LoginEndFlow {
    typealias Check = (EndedLogin) -> Bool

    let seen: () -> LiveLoginSighting?
    let worn: () -> String?
    let active: () -> String?
    let hats: () -> [Account]
    let withoutALogin: () -> Set<String>
    let read: (CLIConfiguration) throws -> Data?
    let settings: () -> AppSettings
    let change: ((inout AppSettings) -> Void) -> Void
    let post: (String, String) -> Void
    let journaling: (String, [String: String]) -> Void
    let now: () -> Date

    private var sight: WornLoginSight {
        WornLoginSight(
            seen: seen(),
            worn: worn(),
            active: active(),
            remembered: settings().wornLogin
        )
    }

    func findEnded() -> EndedLogin? { EndedLogin.find(sight, among: hats()) }

    func noteAPoll() {
        let before = settings().wornLogin
        let remembered = sight.findWhatToRemember()
        let working = seen().flatMap { $0.state.isHolding ? $0.hat : nil }
        change {
            $0.wornLogin = remembered
            if let working { $0.toldLoginEnds?.noteTheLoginWorks(of: working) }
        }
        if let remembered, remembered.hasLoggedOut, before != remembered {
            journaling("loginEnd.loggedOutBefore", [
                "hat": String(remembered.hat.prefix(8)),
                "endsAt": remembered.endsAt.map { ISO8601DateFormatter().string(from: $0) } ?? "-",
            ])
        }
        if settings().autoSwitch.notifies { tellWhatEndsSoon() }
    }

    private func tellWhatEndsSoon() {
        let gone = withoutALogin()
        let ends = LoginEnd.findSoon(sight, among: hats().filter { !gone.contains($0.id) }, at: now())
        var told = settings().toldLoginEnds ?? ToldLoginEnds()
        let untold = told.findUntold(ends).filter(isStillTheEnd)
        guard !untold.isEmpty else { return }
        told.noteTold(untold, at: now())
        change { $0.toldLoginEnds = told }
        for end in untold {
            let text = HatsCopy.loginEndsSoon(end, now: now())
            post(text.0, text.1)
        }
    }

    private func isStillTheEnd(_ end: LoginEnd) -> Bool {
        guard let login = settings().wornLogin, login.hat == end.hat,
              let configuration = seen()?.configuration, login.isIn(configuration) else { return true }
        guard let live = try? read(configuration), case .holding(let endsAt?) = LiveLoginState.of(live) else {
            return false
        }

        return ToldLoginEnds.isTheSameEnd(endsAt, end.endsAt)
    }

    func isStillGone(_ login: EndedLogin) -> Bool {
        guard let configuration = login.configuration else { return false }
        do {
            return LiveLoginState.of(try read(configuration)) == .emptied
        } catch {
            return false
        }
    }

    func confirm(_ warning: AutoSwitchWarning?, isStillEnded: Check) -> AutoSwitchWarning? {
        guard case .loginEnded(let login, _) = warning else { return warning }

        return isStillEnded(login) ? warning : nil
    }

    func tell(_ warning: AutoSwitchWarning?, notifies: Bool) {
        guard notifies, let warning, case .loginEnded(let login, _) = warning,
              settings().toldLoginEnds?.hasToldTheEnd(of: login.hat) != true else { return }
        change { settings in
            var told = settings.toldLoginEnds ?? ToldLoginEnds()
            told.noteTheToldEnd(of: login.hat)
            settings.toldLoginEnds = told
        }
        let text = warning.text(hat: login.title, now: now())
        post(text.0, text.1)
    }

    func tellTheFailure(of outcome: AutoSwitchOutcome, because error: Error, title: (String) -> String) {
        guard case .fireAfterTheEnd(let id, let login) = outcome.decision else { return }
        let failed = AfterTheEnd.switchFailed(to: title(id), reason: error.localizedDescription)
        tell(confirm(.loginEnded(login, failed), isStillEnded: isStillGone), notifies: outcome.notifies)
    }

    func noteTheCodexLogins(_ book: CodexUsageBook) {
        let working = book.sightings.keys.filter { book.troubles[$0] == nil }
        change { settings in
            for id in working { settings.toldLoginEnds?.noteTheLoginWorks(of: id) }
        }
    }
}
