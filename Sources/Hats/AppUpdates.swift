import Foundation

protocol AppUpdater: AnyObject {
    var canCheckNow: Bool { get }
    var checksAutomatically: Bool { get set }
    var hasAnUpdateWaiting: Bool { get }
    var whenCanCheckNowChanges: (() -> Void)? { get set }
    func start()
    func checkNow()
}

enum AppUpdates {
    static let feedKey = "SUFeedURL"
    static let publicKeyKey = "SUPublicEDKey"

    static func isTheBundleConfigured(_ info: [String: Any]?) -> Bool {
        let feed = (info?[feedKey] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let key = (info?[publicKeyKey] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        return !feed.isEmpty && !key.isEmpty
    }

    static func toggleAutomaticChecks(of updater: AppUpdater, log: (String, [String: String]) -> Void) {
        updater.checksAutomatically.toggle()
        log("update.automaticChecks", [
            "enabled": String(updater.checksAutomatically),
        ])
    }
}

extension GatewayStopDecision {
    static func getForAnUpdate(
        ports: [Int],
        sessions: @autoclosure () -> [Session]?,
        codexThreads: Int = 0
    ) -> GatewayStopDecision {
        let costs = [
            HatsCopy.getUpdateInstallCost(ports: ports, sessions: sessions()),
            HatsCopy.codexQuitCost(threads: codexThreads),
        ].compactMap { $0 }
        guard !costs.isEmpty else { return .proceed }

        return .ask(costs.joined(separator: " "))
    }
}
