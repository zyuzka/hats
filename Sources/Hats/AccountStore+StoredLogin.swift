import Foundation

extension AccountStore {
    func hasPutOnTheStored(
        _ seen: LoginsBeforeTheSwitch,
        statedIn stateFile: CLIStateReading
    ) throws -> Bool {
        let target = seen.target
        guard let live = seen.live, target.identity != nil else { return false }
        let login = try getLoginToKeep(
            of: live,
            for: target,
            among: seen.logins
        )
        guard login.isStoredKept else { return false }
        try requireOwnLogin(seen.createCopy(putting: login.kept), ownedBy: nil)
        try requireRoom(for: login.kept, of: target, in: seen.liveSlot)
        let stateFileURL = try stateFile.require()
        try requireNothingHasMoved(from: seen)
        try park(login, statedIn: stateFile)
        try requireTheLiveLogin(live, in: seen.configuration)
        try putLive(seen.createCopy(putting: login.kept), statedIn: stateFileURL, keptWith: target)
        try noteTheSwitchDone(
            target.id,
            target: target,
            liveAfter: login.kept,
            using: seen.configuration
        )

        return true
    }
}
