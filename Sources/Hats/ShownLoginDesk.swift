import Foundation

final class ShownLoginDesk {
    static let mostLooks = 3

    let store: AccountStore
    private(set) var duty: () -> LoginWatchDuty = { .none }
    var isTheSignInShown = false
    private var waitingSync: SyncToRun?
    var switches: [Bool] = []
    var shown: ShownLogin = .unknown
    private(set) var lastTrouble: String?

    var redraw: () -> Void = { Journal.log("shownLogin.redrawIgnored") }
    var present: (Error) -> Void = { _ in Journal.log("shownLogin.errorIgnored") }

    var isSwitching: Bool { !switches.isEmpty }
    var isSwitchingByHand: Bool { switches.contains(true) }

    init(store: AccountStore) { self.store = store }

    func attach(to login: LoginFlow) {
        duty = { [weak login] in login?.duty() ?? .none }
        login.lastTrouble = { [weak self] in self?.lastTrouble }
        login.syncWithWorld = { [weak self] reporting, claim, configuration, done in
            guard let self else { return done(nil) }
            syncASignIn(
                using: configuration,
                reportingErrors: reporting,
                claiming: claim,
                then: done
            )
        }
        login.configurationLeft = { [weak self] configuration, done in
            guard let self else { return done() }
            syncIfTheConfigurationChanged(since: configuration, then: done)
        }
    }

    func attach(to usage: AutoSwitchWatch) {
        usage.getStanding = { [weak self] in self?.shown.getStanding(of: $0, live: $1) ?? .same }
        usage.syncTheShownLogin = { [weak self] done in
            guard let self else { return done(false) }
            syncWithTheCurrentConfiguration(
                reportingErrors: false,
                within: SessionDiscovery.readerBudget,
                then: done
            )
        }
    }

    func syncWithTheCurrentConfiguration(
        reportingErrors: Bool,
        within budget: TimeInterval = ProcessTable.budget,
        then done: @escaping (_ hasFoundTheConfiguration: Bool) -> Void
    ) {
        if let waitingSync {
            waitingSync.reportsErrors = waitingSync.reportsErrors || reportingErrors
            waitingSync.done.append(done)
            return
        }
        let sync = SyncToRun(
            reportsErrors: reportingErrors,
            budget: budget,
            done: done
        )
        waitingSync = sync
        store.turns.take { [self] end in
            waitingSync = nil
            run(sync, then: end)
        }
    }

    func readAgain(then done: @escaping () -> Void) {
        store.turns.take { [self] end in
            look { [store] in store.look() } then: { [self] look in
                shown = store.getShownLogin(from: look, knowing: shown)
                if case .failure(let error) = look.found { note(error.localizedDescription, shownToTheUser: false) }
                redraw()
                done()
                end()
            }
        }
    }

    func look(
        with question: @escaping () -> ClaudeLook,
        looks: Int = 1,
        then use: @escaping (ClaudeLook) -> Void
    ) {
        store.turns.ask(question) { [self] look in
            guard let name = look.name, !store.isStillTrue(name) else { return use(look) }
            guard looks < Self.mostLooks else {
                return use(ClaudeLook(found: .failure(SwitchError.liveChangedDuringTheCheck), name: nil))
            }
            self.look(
                with: question,
                looks: looks + 1,
                then: use
            )
        }
    }

    private func run(_ sync: SyncToRun, then end: @escaping () -> Void) {
        look { [store] in store.look(within: sync.budget) } then: { [self] look in
            finish(
                look,
                reportingErrors: sync.reportsErrors,
                claiming: .forSync(duty: duty())
            )
            let isFound = (try? look.found.get()) != nil
            sync.done.forEach { $0(isFound) }
            end()
        }
    }

    func finish(
        _ look: ClaudeLook,
        reportingErrors: Bool,
        claiming claim: CredentialClaim
    ) {
        let sync = store.getSync(
            from: look,
            knowing: shown,
            claiming: claim,
            activating: true
        )
        shown = sync.shown
        _ = findReconciled(in: sync.outcome, reportingErrors: reportingErrors)
    }

    func findReconciled(
        in outcome: Result<ReconcileOutcome, Error>,
        reportingErrors: Bool
    ) -> String? {
        var reconciled: String?
        switch outcome {
        case .success(let outcome):
            store.pruneOrphanedCredentials()
            if case .reconciled(let account, _) = outcome { reconciled = account }
            note(outcome.unsettledReason, shownToTheUser: false)
        case .failure(let error):
            note(error.localizedDescription, shownToTheUser: reportingErrors)
            if reportingErrors { present(error) }
        }
        redraw()

        return reconciled
    }

    func note(_ reason: String?, shownToTheUser: Bool) {
        guard let reason else {
            lastTrouble = nil
            return
        }
        guard reason != lastTrouble else { return }
        store.journaling("sync.unsettled", ["reason": reason, "shownToTheUser": String(shownToTheUser)])
        lastTrouble = reason
    }
}

private final class SyncToRun {
    var reportsErrors: Bool
    let budget: TimeInterval
    var done: [(Bool) -> Void]

    init(
        reportsErrors: Bool,
        budget: TimeInterval,
        done: @escaping (Bool) -> Void
    ) {
        self.reportsErrors = reportsErrors
        self.budget = budget
        self.done = [done]
    }
}
