import Foundation

final class UpdateInstallGate {
    typealias DecideLater = (@escaping (GatewayStopDecision) -> Void) -> Void

    private let decideTheRestart: () -> GatewayStopDecision?
    private let decideAfterALook: DecideLater
    private let confirm: (String) -> Bool
    private let notify: (_ title: String, _ body: String) -> Void
    private let beforeAsking: (@escaping () -> Void) -> Void
    private let waitingChanged: () -> Void
    private var installWaitingForQuit: (() -> Void)?
    private var waitingVersion = ""
    private var announcedVersion: String?
    private var session = 0
    private var isLookingForTheWaiting = false

    init(
        decideTheRestart: @escaping () -> GatewayStopDecision?,
        decideAfterALook: @escaping DecideLater,
        confirm: @escaping (String) -> Bool,
        notify: @escaping (_ title: String, _ body: String) -> Void,
        beforeAsking: @escaping (@escaping () -> Void) -> Void,
        waitingChanged: @escaping () -> Void
    ) {
        self.decideTheRestart = decideTheRestart
        self.decideAfterALook = decideAfterALook
        self.confirm = confirm
        self.notify = notify
        self.beforeAsking = beforeAsking
        self.waitingChanged = waitingChanged
    }

    var hasAnInstallWaiting: Bool { installWaitingForQuit != nil }

    func shouldPostponeTheRestart(version: String, install: @escaping () -> Void) -> Bool {
        let asked = session
        guard let decision = decideTheRestart() else {
            decideAfterALook { [weak self] decision in
                guard let self, !hasTheSessionEnded(asked, version: version) else { return }
                guard hasPostponed(decision, version: version, install: install) else { return install() }
            }
            return true
        }

        return hasPostponed(decision, version: version, install: install)
    }

    private func hasPostponed(
        _ decision: GatewayStopDecision,
        version: String,
        install: @escaping () -> Void
    ) -> Bool {
        guard case .ask(let cost) = decision else {
            Journal.log("update.installing", [
                "version": version,
            ])
            return false
        }
        Journal.log("update.askingBeforeRestart", [
            "version": version,
        ])
        let asked = session
        beforeAsking { [weak self] in self?.ask(cost, version: version, install: install, in: asked) }

        return true
    }

    func askAboutTheWaitingInstall() {
        guard hasAnInstallWaiting, !isLookingForTheWaiting else { return }
        if let decision = decideTheRestart() { return askAboutTheWaitingInstall(knowing: decision) }
        isLookingForTheWaiting = true
        decideAfterALook { [weak self] decision in
            self?.isLookingForTheWaiting = false
            self?.askAboutTheWaitingInstall(knowing: decision)
        }
    }

    private func askAboutTheWaitingInstall(knowing decision: GatewayStopDecision) {
        guard let install = installWaitingForQuit else { return }
        var cost = HatsCopy.updateWaitsForQuit
        if case .ask(let named) = decision { cost = named }
        ask(cost, version: waitingVersion, install: install, in: session)
    }

    func forgetTheWaitingInstall() {
        session += 1
        let wasWaiting = hasAnInstallWaiting
        installWaitingForQuit = nil
        waitingVersion = ""
        if wasWaiting { waitingChanged() }
    }

    func announceOnce(version: String) {
        guard announcedVersion != version else { return }
        announcedVersion = version
        notify("Hats \(version) is out", "Install it from the update window.")
    }

    private func ask(_ cost: String, version: String, install: @escaping () -> Void, in asked: Int) {
        guard !hasTheSessionEnded(asked, version: version) else { return }
        let isConfirmed = confirm(cost)
        guard !hasTheSessionEnded(asked, version: version) else { return }
        guard isConfirmed else {
            installWaitingForQuit = install
            waitingVersion = version
            Journal.log("update.installOnQuit", [
                "version": version,
            ])
            waitingChanged()
            return
        }
        forgetTheWaitingInstall()
        Journal.log("update.installing", [
            "version": version,
        ])
        install()
    }

    private func hasTheSessionEnded(_ asked: Int, version: String) -> Bool {
        guard asked != session else { return false }
        Journal.log("update.sessionEnded", [
            "version": version,
        ])

        return true
    }
}
