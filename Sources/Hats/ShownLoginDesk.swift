import Foundation

typealias ClaudeSwitching = (CLIConfiguration) throws -> Bool

final class ShownLoginDesk {
    private let store: AccountStore
    private var duty: () -> LoginWatchDuty = { .none }
    private var isTheSignInShown = false
    private(set) var shown: ShownLogin = .unknown
    private(set) var lastTrouble: String?

    var redraw: () -> Void = { Journal.log("shownLogin.redrawIgnored") }
    var present: (Error) -> Void = { _ in Journal.log("shownLogin.errorIgnored") }

    init(store: AccountStore) { self.store = store }

    func attach(to login: LoginFlow) {
        duty = { [weak login] in login?.duty() ?? .none }
        login.lastTrouble = { [weak self] in self?.lastTrouble }
        login.syncWithWorld = { [weak self] reporting, claim, configuration in
            self?.syncASignIn(
                using: configuration,
                reportingErrors: reporting,
                claiming: claim
            )
        }
        login.configurationLeft = { [weak self] in self?.syncIfTheConfigurationChanged(since: $0) }
    }

    func attach(to usage: AutoSwitchWatch) {
        usage.getStanding = { [weak self] in self?.shown.getStanding(of: $0) ?? .same }
        usage.readTheName = { [weak self] in self?.sync(using: .success($0), reportingErrors: false) }
        usage.hasSyncedTheShownLogin = { [weak self] in self?.hasSyncedAfresh() ?? false }
    }

    func syncWithTheCurrentConfiguration(reportingErrors: Bool) {
        sync(using: store.findConfiguration(), reportingErrors: reportingErrors)
    }

    func sync(using found: FoundConfiguration, reportingErrors: Bool) {
        let sync = store.getSync(
            using: found,
            knowing: shown,
            claiming: .forSync(duty: duty()),
            activating: true
        )
        shown = sync.shown
        _ = findReconciled(in: sync.outcome, reportingErrors: reportingErrors)
    }

    func readAgain() {
        let found = store.findConfiguration()
        shown = store.getShownLogin(using: found, knowing: shown)
        if case .failure(let error) = found { note(error.localizedDescription, shownToTheUser: false) }
        redraw()
    }

    func getResultOfPuttingOn(
        _ hat: String,
        reportingErrors: Bool,
        switching: ClaudeSwitching,
        settling: (Result<Bool, Error>) -> Void,
        refusing: (Error) -> Void
    ) -> Result<Bool, Error> {
        let found = store.findConfiguration()
        let result = found.flatMap { configuration in Result { try switching(configuration) } }
        if case .success(let configuration) = found, isWorn(after: result),
           let email = store.claudeHats.first(where: { $0.id == hat })?.email {
            shown = .read(.account(email), using: configuration)
        }
        settling(result)
        switch result {
        case .success:
            syncWithTheCurrentConfiguration(reportingErrors: reportingErrors)
        case .failure(SwitchError.liveMoved):
            syncWithTheCurrentConfiguration(reportingErrors: false)
        case .failure(let error):
            refusing(error)
        }

        return result
    }

    private func isWorn(after result: Result<Bool, Error>) -> Bool {
        guard case .failure(let error) = result else { return true }

        return error is WornButNotSaved
    }

    private func syncASignIn(
        using configuration: CLIConfiguration,
        reportingErrors: Bool,
        claiming claim: CredentialClaim?
    ) -> String? {
        let current = claim?.isConfirmed == true ? store.findConfiguration() : findRemembered()
        isTheSignInShown = (try? current.get())?.hasTheSettings(of: configuration) ?? false
        let sync = store.getSync(
            using: .success(configuration),
            knowing: shown,
            claiming: claim ?? .forSync(duty: duty()),
            activating: false
        )
        if isTheSignInShown { shown = sync.shown }

        return findReconciled(in: sync.outcome, reportingErrors: reportingErrors)
    }

    private func syncIfTheConfigurationChanged(since used: CLIConfiguration) {
        let found = store.findConfiguration()
        if isTheSignInShown, case .success(let now) = found, now.hasTheSettings(of: used) {
            return makeTheShownHatActive()
        }
        sync(using: found, reportingErrors: false)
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

    private func hasSyncedAfresh() -> Bool {
        let found = store.findConfiguration(within: SessionDiscovery.readerBudget)
        sync(using: found, reportingErrors: false)
        guard case .success = found else { return false }

        return true
    }

    private func findRemembered() -> FoundConfiguration {
        FoundConfiguration { try CLIState.configurationRemembered(world: store.system) }
    }

    private func findReconciled(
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

    private func note(_ reason: String?, shownToTheUser: Bool) {
        guard let reason else {
            lastTrouble = nil
            return
        }
        guard reason != lastTrouble else { return }
        store.journaling("sync.unsettled", ["reason": reason, "shownToTheUser": String(shownToTheUser)])
        lastTrouble = reason
    }
}
