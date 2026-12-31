import Foundation

typealias OwnerQuestion = (_ found: LoginOfAnotherOwner, _ answer: @escaping (_ mayReplace: Bool) -> Void) -> Void

final class ShownLoginDesk {
    static let mostLooks = 3

    let store: AccountStore
    private(set) var duty: () -> LoginWatchDuty = { .none }
    var storedSignIn: StatedName?
    private var waitingSync: SyncToRun?
    var switches: [Bool] = []
    var shown: ShownLogin = .unknown
    private(set) var lastTrouble: String?

    var redraw: () -> Void = { Journal.log("shownLogin.redrawIgnored") }
    var present: (Error) -> Void = { _ in Journal.log("shownLogin.errorIgnored") }

    var askAboutTheOwner: OwnerQuestion = { _, answer in
        Journal.log("shownLogin.ownerQuestionIgnored")
        answer(false)
    }

    var isSwitching: Bool { !switches.isEmpty }
    var isSwitchingByHand: Bool { switches.contains(true) }

    init(store: AccountStore) { self.store = store }

    func attach(to login: LoginFlow) {
        duty = { [weak login] in login?.duty() ?? .none }
        login.lastTrouble = { [weak self] in self?.lastTrouble }
        login.askAboutTheOwner = { [weak self] found, answer in
            guard let self else { return answer(false) }
            askAboutTheOwner(found, answer)
        }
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
            waitingSync.budget = max(waitingSync.budget, budget)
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
        store.takeATurn { [self] operation, end in
            if waitingSync === sync { waitingSync = nil }
            run(sync, in: operation, then: end)
        }
    }

    func readAgain(then done: @escaping () -> Void) {
        store.takeATurn { [self] operation, end in
            look(in: operation, writes: false) { [store] in store.look() } then: { [self] look in
                shown = store.getShownLogin(from: look, knowing: shown)
                if case .failure(let error) = look.found { note(error.localizedDescription, shownToTheUser: false) }
                redraw()
                done()
                end()
            }
        }
    }

    private func run(
        _ sync: SyncToRun,
        in operation: LoginOperation,
        then end: @escaping () -> Void
    ) {
        look(in: operation) { [store] in store.look(within: sync.budget) } then: { [self] look in
            finish(
                look,
                reportingErrors: sync.reportsErrors,
                claiming: .forSync(duty: duty()),
                in: operation
            )
            let isFound = (try? look.found.get()) != nil
            sync.done.forEach { $0(isFound) }
            end()
        }
    }

    func finish(
        _ look: ClaudeLook,
        reportingErrors: Bool,
        claiming claim: CredentialClaim,
        in operation: LoginOperation
    ) {
        let sync = store.getSync(
            from: look,
            knowing: shown,
            claiming: claim,
            activating: true,
            in: operation
        )
        shown = sync.shown
        _ = findReconciled(in: sync.outcome, reportingErrors: reportingErrors)
    }

    func findReconciled(
        in outcome: Result<ReconcileOutcome, Error>,
        reportingErrors: Bool
    ) -> String? {
        var reconciled: String?
        store.pruneOrphanedCodexLogins()
        switch outcome {
        case .success(let outcome):
            store.pruneOrphanedCredentials()
            if case .reconciled(let account, _) = outcome { reconciled = account }
            note(outcome.unsettledReason, shownToTheUser: false)
        case .failure(let error):
            note(error.localizedDescription, shownToTheUser: reportingErrors)
            if reportingErrors, !error.isAboutAnotherOwner { present(error) }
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
    var budget: TimeInterval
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
