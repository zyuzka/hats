import Foundation

extension AccountStore {
    func hasPutOnTheStored(
        _ seen: LoginsBeforeTheSwitch,
        statedIn stateFile: CLIStateReading
    ) throws -> Bool {
        let target = seen.target
        guard let live = seen.live, target.identity != nil else { return false }
        let login = try getLoginToKeep(of: live, for: target)
        guard login.isStoredKept else { return false }
        let stateFileURL = try stateFile.require()
        try requireTheNameStillTrue(using: seen.configuration)
        try requireUnchanged(seen)
        try park(login, statedIn: stateFile)
        let putting = LoginsBeforeTheSwitch(
            configuration: seen.configuration,
            live: live,
            target: target,
            incoming: login.kept
        )
        try putLive(putting, statedIn: stateFileURL)
        try noteTheSwitchDone(
            target.id,
            target: target,
            liveAfter: login.kept,
            using: seen.configuration
        )

        return true
    }
}
