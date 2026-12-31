import Foundation

extension AccountStore {
    func requireNoRenewal(in configuration: CLIConfiguration) throws {
        switch ClaudeRefreshLock(of: configuration).getState() {
        case .free:
            return
        case .unreadable(let reason):
            journalOnce("activate.lockUnreadable", ["reason": reason])
        case .held:
            guard let left = operation?.findTimeToWait(within: renewalWaitLimit) else {
                throw SwitchError.claudeCodeIsRenewing
            }
            journaling("activate.waitsForRenewal", ["seconds": String(format: "%.1f", left)])
            throw ClaudeQuestion.renewal(configuration, within: left)
        }
    }
}
