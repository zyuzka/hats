import Foundation

struct LoginEndFlow {
    typealias Check = (EndedLogin) -> Bool

    let seen: () -> LiveLoginSighting?
    let worn: () -> String?
    let active: () -> String?
    let hats: () -> [Account]
    let read: (CLIConfiguration) throws -> Data?
    let settings: () -> AppSettings
    let change: ((inout AppSettings) -> Void) -> Void
    let post: (String, String) -> Void
    let now: () -> Date

    private var sight: WornLoginSight {
        WornLoginSight(
            seen: seen(),
            worn: worn(),
            active: active(),
            remembered: settings().wornLogin
        )
    }

    func findEnded() -> EndedLogin? { EndedLogin.find(sight, among: hats(), at: now()) }

    func noteAPoll() {
        let remembered = sight.findWhatToRemember(at: now())
        let working = seen().flatMap { $0.state.isHolding ? $0.hat : nil }
        change {
            $0.wornLogin = remembered
            if let working { $0.toldLoginEnds?.noteTheLoginWorks(of: working) }
        }
        guard settings().autoSwitch.notifies else { return }
        let ends = LoginEnd.findSoon(sight, among: hats(), at: now())
        var told = settings().toldLoginEnds ?? ToldLoginEnds()
        let untold = told.takeUntold(ends, at: now())
        if !untold.isEmpty { change { $0.toldLoginEnds = told } }
        for end in untold {
            let text = HatsCopy.loginEndsSoon(end, now: now())
            post(text.0, text.1)
        }
    }

    func isStillGone(_ login: EndedLogin) -> Bool {
        guard let configuration = login.configuration else { return false }
        do {
            return LiveLoginState.of(try read(configuration)) == .emptied
        } catch {
            return false
        }
    }

    func tell(_ warning: AutoSwitchWarning?, notifies: Bool, isStillEnded: Check) {
        guard notifies, let warning, case .loginEnded(let login, _) = warning,
              settings().toldLoginEnds?.hasToldTheEnd(of: login.hat) != true,
              isStillEnded(login) else { return }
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
        tell(
            .loginEnded(login, .switchFailed(to: title(id), reason: error.localizedDescription)),
            notifies: outcome.notifies,
            isStillEnded: isStillGone
        )
    }

    func noteTheCodexLogins(_ book: CodexUsageBook) {
        let working = book.sightings.keys.filter { book.troubles[$0] == nil }
        change { settings in
            for id in working { settings.toldLoginEnds?.noteTheLoginWorks(of: id) }
        }
    }
}
