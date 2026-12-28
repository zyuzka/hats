import AppKit

extension AppDelegate {
    @discardableResult
    func syncWithWorld(
        using found: FoundConfiguration,
        reportingErrors: Bool = true,
        claiming claim: CredentialClaim? = nil
    ) -> String? {
        let sync = store.getSync(
            using: found,
            knowing: liveIdentity,
            claiming: claim ?? .forSync(duty: login.duty())
        )
        liveIdentity = sync.identity
        var reconciled: String?
        do {
            let outcome = try sync.outcome.get()
            store.pruneOrphanedCredentials()
            if case .reconciled(let account, _) = outcome { reconciled = account }
            noteSyncTrouble(outcome.unsettledReason, shownToTheUser: false)
        } catch {
            noteSyncTrouble(error.localizedDescription, shownToTheUser: reportingErrors)
            if reportingErrors { HatDialogs.present(error, title: "Could not read the accounts") }
        }
        redraw()
        return reconciled
    }

    func syncWithTheCurrentConfiguration(reportingErrors: Bool = true) {
        syncWithWorld(using: store.findConfiguration(), reportingErrors: reportingErrors)
    }

    func syncIfTheConfigurationChanged(since used: CLIConfiguration) {
        guard let found = store.findConfiguration(unlessStill: used) else { return }
        syncWithWorld(using: found, reportingErrors: false)
    }

    func redrawAfterTheLiveSlotMayHaveMoved() {
        let found = store.findConfiguration()
        liveIdentity = store.getLiveIdentity(using: found, knowing: liveIdentity)
        if case .failure(let error) = found {
            noteSyncTrouble(error.localizedDescription, shownToTheUser: false)
        }
        redraw()
    }

    private func noteSyncTrouble(_ reason: String?, shownToTheUser: Bool) {
        guard let reason else {
            lastSyncFailure = nil
            return
        }
        guard reason != lastSyncFailure else { return }
        Journal.log("sync.unsettled", ["reason": reason, "shownToTheUser": String(shownToTheUser)])
        lastSyncFailure = reason
    }
}
